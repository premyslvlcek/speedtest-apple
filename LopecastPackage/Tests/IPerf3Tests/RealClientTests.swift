//
//  RealClientTests.swift
//  IPerf3Tests
//
//  Created by Premysl Vlcek on 11.12.2026.
//

#if os(macOS)
    import Foundation
    import IPerf3
    import Testing

    /// The iperf3 binary `IPERF3_CLIENT` names, if any.
    private let realClientPath = ProcessInfo.processInfo.environment["IPERF3_CLIENT"]

    /// Whole tests by iperf3's own client against `IPerf3Listener` on 127.0.0.1, which checks that the server says
    /// everything the client expects. Off unless `IPERF3_CLIENT` names an iperf3 binary (3.22.1 was used):
    ///
    ///     TEST_RUNNER_IPERF3_CLIENT=/opt/homebrew/bin/iperf3 xcodebuild test … \
    ///       -only-testing:IPerf3Tests/RealClientTests
    ///
    /// One at a time: whole tests at once compete for the machine, and a stream of one can count nothing.
    @Suite(
        .enabled(if: realClientPath != nil, "Set IPERF3_CLIENT to run iperf3's own client against the server"),
        .timeLimit(.minutes(1)),
        .serialized
    )
    struct RealClientTests {
        @Test(arguments: [
            ([String](), ClientRequest.Direction.clientSends),
            (["-R"], .serverSends),
            (["--bidir"], .both)
        ])
        func iperf3sOwnClientRunsAWholeTest(options: [String], direction: ClientRequest.Direction) async throws {
            let listener = try IPerf3Listener(port: 0, loopbackOnly: true)
            let port = try await listener.start()
            defer { listener.stop() }

            async let served = serveOneTest(on: listener)
            let report = try await runClient(["-c", "127.0.0.1", "-p", "\(port)", "-J", "-t", "2", "-P", "3"] + options)
            let test = try await served

            #expect(report["error"] == nil)
            let end = try #require(report["end"] as? [String: Any])
            let received = try #require(end["sum_received"] as? [String: Any])
            #expect(try #require(received["bytes"] as? Int64) > 0)
            // The app can't read retransmits: the client must not add up unknown counts into a negative number.
            let sent = try #require(end["sum_sent"] as? [String: Any])
            #expect((sent["retransmits"] as? Int ?? 0) >= 0)
            #expect(test.request.direction == direction)
            #expect(test.request.parallelStreams == 3)
            let receivesFromClient = direction != .serverSends
            let sendsToClient = direction != .clientSends
            #expect(test.receivedBytes.count == (receivesFromClient ? 3 : 0))
            #expect(test.sentBytes.count == (sendsToClient ? 3 : 0))
            #expect((test.receivedBytes + test.sentBytes).allSatisfy { $0 > 0 })
        }

        /// UDP both ways at 10 Mbit/s in 1400-byte datagrams (iperf3's own default over loopback, 16 KB, is more than
        /// the server takes), with the server's report: the client reads the server's counts and its text, and the
        /// session keeps what the receiving side counted.
        @Test(arguments: [([String](), ClientRequest.Direction.clientSends), (["-R"], .serverSends)])
        func iperf3sOwnClientRunsAUDPTest(options: [String], direction: ClientRequest.Direction) async throws {
            let listener = try IPerf3Listener(port: 0, loopbackOnly: true)
            let port = try await listener.start()
            defer { listener.stop() }

            async let served = serveOneTest(on: listener)
            let report = try await runClient(
                ["-c", "127.0.0.1", "-p", "\(port)", "-J", "-u", "-b", "10M", "-t", "2", "-l", "1400"]
                    + ["--get-server-output"] + options
            )
            let test = try await served

            #expect(report["error"] == nil)
            #expect(test.request.isUDP)
            #expect(test.request.direction == direction)
            let udp = try #require(test.udp)
            // 10 Mbit/s of 1400-byte datagrams for 2 s is about 1,800; loopback loses next to none.
            #expect(udp.packets > 1000)
            #expect(udp.lost < udp.packets / 10)
            let end = try #require(report["end"] as? [String: Any])
            let sum = try #require(end["sum"] as? [String: Any])
            #expect(try #require(sum["packets"] as? Int) > 1000)
            let text = try #require(report["server_output_text"] as? String)
            if direction == .clientSends {
                #expect(UDPInterval.intervals(fromServerOutput: text).count >= 2)
            } else {
                #expect(text.contains("sender"))
            }
        }

        /// What the server doesn't run with UDP, refused with iperf3's own message for the number.
        @Test(arguments: [
            (["-u", "--bidir"], "not implemented"),
            (["-u", "-R", "-b", "2G"], "larger than server limit"),
            (["-u", "-l", "16000"], "block size invalid")
        ])
        func aUDPTestItDoesNotRunIsRefused(options: [String], message: String) async throws {
            let listener = try IPerf3Listener(port: 0, loopbackOnly: true)
            let port = try await listener.start()
            defer { listener.stop() }

            async let served = serveOneTest(on: listener)
            let report = try await runClient(["-c", "127.0.0.1", "-p", "\(port)", "-J", "-t", "1"] + options)

            let outcome: Result<ServedTest, any Error>
            do {
                outcome = try await .success(served)
            } catch {
                outcome = .failure(error)
            }
            #expect(throws: IPerf3Error.self) { _ = try outcome.get() }
            let error = try #require(report["error"] as? String)
            #expect(error.contains(message), "\(error)")
        }

        @Test func aTestTooLongIsRefusedWithIPerf3sOwnMessage() async throws {
            let listener = try IPerf3Listener(port: 0, loopbackOnly: true)
            let port = try await listener.start()
            defer { listener.stop() }

            async let served = serveOneTest(on: listener)
            let report = try await runClient(["-c", "127.0.0.1", "-p", "\(port)", "-J", "-t", "81"])

            do {
                _ = try await served
                Issue.record("The server ran a test longer than its maximum")
            } catch {
                #expect(error as? IPerf3Error == .requestRefused(code: ErrorNumber.durationExceeded))
            }
            let error = try #require(report["error"] as? String)
            #expect(error.contains("maximum permitted"))
        }
    }

    private func serveOneTest(on listener: IPerf3Listener) async throws -> ServedTest {
        for await event in listener.events {
            if case let .test(session) = event {
                return try await session.run()
            }
        }
        throw CancellationError()
    }

    /// Runs iperf3's client to its end and returns its JSON report (`-J`).
    private func runClient(_ arguments: [String]) async throws -> [String: Any] {
        let output = FileManager.default.temporaryDirectory.appending(path: "iperf3-\(UUID().uuidString).json")
        FileManager.default.createFile(atPath: output.path, contents: nil)
        defer { try? FileManager.default.removeItem(at: output) }
        let handle = try FileHandle(forWritingTo: output)
        defer { try? handle.close() }

        let process = Process()
        process.executableURL = try URL(filePath: #require(realClientPath))
        process.arguments = arguments
        process.standardOutput = handle
        try await withCheckedThrowingContinuation { (finished: CheckedContinuation<Void, any Error>) in
            process.terminationHandler = { _ in finished.resume() }
            do {
                try process.run()
            } catch {
                finished.resume(throwing: error)
            }
        }
        let report = try JSONSerialization.jsonObject(with: Data(contentsOf: output))
        return try #require(report as? [String: Any])
    }
#endif
