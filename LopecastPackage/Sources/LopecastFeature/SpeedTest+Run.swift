//
//  SpeedTest+Run.swift
//  LopecastFeature
//
//  Created by Premysl Vlcek on 01.10.2026.
//

import ComposableArchitecture
import HistoryFeature
import ICMP
import LopecastKit
import SwiftUI

/// The steps of a run. Each handler updates the state and starts the next step's effect.
extension SpeedTest {
    /// Start and Retry: a clean screen, then the picked saved server straight away; for Automatic, the hosted
    /// servers.
    func start(state: inout State) -> Effect<Action> {
        state.reset()
        state.runOptions = state.nextRunOptions
        state.runsUDP = state.isPro && state.measuresUDP
        let lookUpIP = Effect<Action>.run { send in
            await send(.clientIPResponse(Result { try await clientIPLookup.lookUp() }))
        }
        .cancellable(id: ClientIPId(), cancelInFlight: true)
        if let server = state.servers.chosenServer {
            return .merge(serversFound([server], state: &state), lookUpIP)
        }

        return .merge(loadServers(state: &state), lookUpIP)
    }

    func loadServers(state: inout State) -> Effect<Action> {
        state.phase = .fetchingServers

        return .run { send in
            await send(.serversLoaded(serverCatalog.servers()))
        }
        .cancellable(id: SpeedTestId(), cancelInFlight: true)
    }

    /// Picks the candidates and pings every distinct host once, all at the same time.
    func serversFound(_ servers: [Server], state: inout State) -> Effect<Action> {
        let candidates = ServerSelector.candidates(from: servers, maximum: Self.configuration.maximumCandidates)
        guard !candidates.isEmpty else {
            state.phase = .failed(.noServers)

            return .none
        }

        state.candidates = IdentifiedArray(uniqueElements: candidates)
        state.phase = .pinging
        var seen = Set<String>()
        let hosts = candidates.map(\.server.host).filter { seen.insert($0).inserted }
        let configuration = Self.configuration.ping

        return .run { send in
            await withTaskGroup(of: (host: String, result: PingResult).self) { group in
                for host in hosts {
                    group.addTask {
                        await (host, pingService.ping(host, configuration))
                    }
                }
                for await (host, result) in group {
                    await send(.pinged(host: host, result))
                }
            }
        }
        .cancellable(id: SpeedTestId())
    }

    /// Shows the result on every entry of the host. Once every host has answered, chooses the server and starts the
    /// download on the first port of its range.
    func pinged(_ host: String, _ result: PingResult, state: inout State) -> Effect<Action> {
        for candidate in state.candidates where candidate.server.host == host {
            state.candidates[id: candidate.id]?.ping = .finished(result)
        }
        guard !state.candidates.contains(where: { $0.ping == .pending }) else {
            return .none
        }

        state.order = ServerSelector.order(
            state.candidates.elements,
            minimumReplies: Self.configuration.minimumReplies
        )
        let fastest = state.order[0]
        state.select(
            fastest,
            port: fastest.server.ports.lowerBound,
            reason: fastest.pingResult?.isReachable == true ? .lowestPing : .icmpBlocked
        )
        state.phase = .connecting(.download)

        return measureDownload(state: &state)
    }

    func measureDownload(state: inout State) -> Effect<Action> {
        guard let selection = state.selection else {
            // Can't happen: a server is chosen before this. Fail rather than wait forever.
            state.phase = .failed(.transferFailed)

            return .none
        }

        return measure(.download, on: selection.server.host, port: selection.port, options: state.runOptions)
    }

    /// The download finished: the upload follows on the same server and port.
    func downloadFinished(state: inout State) -> Effect<Action> {
        guard let last = state.downloadSamples.last, let selection = state.selection else {
            state.phase = .failed(.transferFailed)

            return .none
        }

        state.download = TransferResult(lastSample: last, wasPartial: false)
        guard state.measuresUpload else {
            state.phase = .finished

            return transfersFinished(state: &state)
        }

        state.phase = .connecting(.upload)

        return measure(.upload, on: selection.server.host, port: selection.port, options: state.runOptions)
    }

    /// A download that never started moves on: a busy port to the next port of the same server, anything else to
    /// another host, once per run (`ServerSelector.failover`). An offline device, an interruption, or nowhere left to
    /// go ends the run with the last error.
    func downloadFailed(_ error: any Error, state: inout State) -> Effect<Action> {
        guard let error = SpeedTestError.mapping(error) else {
            return .none
        }
        guard error == .transferFailed || error == .serverBusy, let selection = state.selection,
              let failed = state.order.first(where: { $0.server == selection.server }),
              let target = ServerSelector.failover(
                  after: failed,
                  port: selection.port,
                  wasBusy: error == .serverBusy,
                  in: state.order,
                  hasChangedHost: state.hasChangedHost
              )
        else {
            state.end(with: error)

            return .none
        }

        state.select(target.candidate, port: target.port, reason: target.changesHost ? .failover : selection.reason)
        state.hasChangedHost = state.hasChangedHost || target.changesHost

        return measureDownload(state: &state)
    }

    /// The transfers have ended: a run with UDP measures it next, from the download; any other run is finished. A run
    /// that ended otherwise (Stop, a failure) stays where it is.
    func transfersFinished(state: inout State) -> Effect<Action> {
        guard state.phase == .finished, state.runsUDP, let selection = state.selection else {
            return saveIfFinished(state: &state)
        }

        state.phase = .measuringUDP(.download)

        return measureUDP(.download, on: selection.server.host, port: selection.port, mbps: state.runOptions.udpMbps)
    }

    /// A UDP direction has ended, measured or not: the upload follows the download when upload is measured, then
    /// the run is finished.
    func udpFinished(_ direction: TransferDirection, state: inout State) -> Effect<Action> {
        guard direction == .download, state.measuresUpload, let selection = state.selection else {
            state.phase = .finished

            return saveIfFinished(state: &state)
        }

        state.phase = .measuringUDP(.upload)

        return measureUDP(.upload, on: selection.server.host, port: selection.port, mbps: state.runOptions.udpMbps)
    }

    /// One UDP direction: an `udpMeasured` action per event, then `udpResponse` when the stream ends.
    private func measureUDP(_ direction: TransferDirection, on host: String, port: UInt16, mbps: Int) -> Effect<Action> {
        .run { send in
            for try await event in udpMeter.measure(host, port, direction, mbps) {
                await send(.udpMeasured(direction, event))
            }
            await send(.udpResponse(direction, .success(())))
        } catch: { error, send in
            await send(.udpResponse(direction, .failure(error)))
        }
        .cancellable(id: SpeedTestId())
    }

    /// A finished run goes into the history, and its time onto the share card. A stopped, interrupted or failed one
    /// doesn't.
    func saveIfFinished(state: inout State) -> Effect<Action> {
        guard state.phase == .finished, let entry = state.historyEntry(id: uuid(), date: now) else {
            return .none
        }

        state.finishedAt = entry.date
        return .run { _ in
            historyClient.save(entry)
        }
    }

    /// From the transfer's first byte until it ends, the server is pinged once per sample interval. Not when it didn't
    /// answer the idle ping: its ICMP is blocked, and every loaded ping would be lost.
    func pingUnderLoad(_ direction: TransferDirection, state: State) -> Effect<Action> {
        guard let selection = state.selection, selection.ping?.isReachable == true else {
            return .none
        }

        let host = selection.server.host
        return .run { send in
            let pings = pingService.loadedPings(
                host,
                Self.configuration.loadedPingInterval,
                Self.configuration.loadedPingTimeout
            )
            for await sample in pings {
                await send(.loadedPinged(direction, sample))
            }
        }
        .cancellable(id: LoadedPingId(direction: direction), cancelInFlight: true)
        .cancellable(id: SpeedTestId())
    }

    /// One measurement: a `sampled` action per sample, `streamsMeasured` once the transfer has ended, then
    /// `transferResponse` when the stream ends.
    private func measure(
        _ direction: TransferDirection,
        on host: String,
        port: UInt16,
        options: TestOptions
    ) -> Effect<Action> {
        .run { send in
            for try await event in transferMeter.measure(host, port, direction, options) {
                switch event {
                case let .sample(sample):
                    await send(.sampled(direction, sample))

                case let .streams(streams):
                    await send(.streamsMeasured(direction, streams))
                }
            }
            await send(.transferResponse(direction, .success(())))
        } catch: { error, send in
            await send(.transferResponse(direction, .failure(error)))
        }
        .cancellable(id: SpeedTestId())
    }

    /// Stop, and the background on iOS, end a run: interrupted during the transfers, finished and saved during UDP,
    /// whose transfers have ended. A UDP direction that hadn't ended stays unmeasured.
    func stop(_ reason: Interruption, state: inout State) -> Effect<Action> {
        guard case .measuringUDP = state.phase else {
            state.interrupt(reason)

            return .cancel(id: SpeedTestId())
        }

        state.phase = .finished
        return .merge(.cancel(id: SpeedTestId()), saveIfFinished(state: &state))
    }

    /// Going to the background stops a run on iOS only. `.inactive` never does: Control Center and the system's
    /// permission prompts make the scene inactive.
    func scenePhaseChanged(_ scenePhase: ScenePhase, state: inout State) -> Effect<Action> {
        #if os(iOS)
            guard scenePhase == .background, state.isRunning else {
                return .none
            }

            return stop(.background, state: &state)
        #else
            return .none
        #endif
    }
}
