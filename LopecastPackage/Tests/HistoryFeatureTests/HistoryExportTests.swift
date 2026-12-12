//
//  HistoryExportTests.swift
//  HistoryFeatureTests
//
//  Created by Premysl Vlcek on 08.12.2026.
//

import ComposableArchitecture
import DependenciesTestSupport
import Foundation
import LopecastKit
import Persistence
import ProFeature
import Testing
import TestSupport

@testable import HistoryFeature

/// The exported files, byte for byte: a spreadsheet or a script reads them, so their shape is the contract.
@MainActor
@Suite(.mainSerialExecutor, .dependency(\.defaultDatabase, AppDatabase.inMemory()))
struct HistoryExportTests {
    /// A full run, and one with every optional value missing and a name that needs quoting.
    static let runs = [
        HistoryEntry(
            id: UUID(2),
            recordedAt: Date(timeIntervalSince1970: 1_796_684_400),
            serverName: "Office \"NAS\", rack 2",
            serverHost: "nas.example.invalid",
            pingMilliseconds: 6.24,
            downloadMbps: 1234.5,
            uploadMbps: 92.126,
            ipAddress: "203.0.113.7",
            ipProvider: "Example Networks",
            downloadStreams: [StreamStat(mbps: 600.25, retransmits: 3), StreamStat(mbps: 634.25, retransmits: 0)],
            uploadStreams: [StreamStat(mbps: 92.126, retransmits: nil)],
            jitterMilliseconds: 1.24,
            downloadPingMilliseconds: 48.04,
            uploadPingMilliseconds: 95.5,
            udpMbps: 10,
            udpDownloadJitterMilliseconds: 0.416,
            udpDownloadLossPercent: 0.25,
            udpUploadJitterMilliseconds: 1.1,
            udpUploadLossPercent: 1.75
        ),
        HistoryEntry(
            id: UUID(1),
            recordedAt: Date(timeIntervalSince1970: 1_796_598_000),
            serverName: "Homelab",
            serverHost: "homelab.example.invalid",
            pingMilliseconds: nil,
            downloadMbps: 48,
            uploadMbps: nil,
            ipAddress: nil,
            ipProvider: nil
        )
    ]

    /// Numbers with a dot whatever the user's locale, no thousands separator, empty fields for what's missing.
    @Test func theCSVHasARowPerRun() {
        let export = HistoryExport(Self.runs, kind: .tests, format: .csv, exportedAt: .now)

        // Split only to fit the line length; the file has one line per run.
        #expect(export.csv() == """
        date,server_name,server_host,ping_ms,download_mbps,upload_mbps,ip_address,ip_provider,\
        jitter_ms,download_ping_ms,upload_ping_ms,udp_mbps,udp_download_jitter_ms,udp_download_loss_percent,\
        udp_upload_jitter_ms,udp_upload_loss_percent\r
        2026-12-07T23:00:00Z,"Office ""NAS"", rack 2",nas.example.invalid,6.2,1234.50,92.13,\
        203.0.113.7,Example Networks,1.2,48.0,95.5,10,0.42,0.25,1.10,1.75\r
        2026-12-06T23:00:00Z,Homelab,homelab.example.invalid,,48.00,,,,,,,,,,,\r

        """)
    }

    /// Every run with its streams; a retransmit count that's unknown is left out, not written as null.
    @Test func theJSONHasEveryRunWithItsStreams() throws {
        let export = HistoryExport(Self.runs, kind: .tests, format: .json, exportedAt: .now)

        let json = try #require(String(data: export.json(), encoding: .utf8))

        #expect(json == """
        {
          "runs" : [
            {
              "date" : "2026-12-07T23:00:00Z",
              "downloadMbps" : 1234.5,
              "downloadPingMilliseconds" : 48.04,
              "downloadStreams" : [
                {
                  "mbps" : 600.25,
                  "retransmits" : 3
                },
                {
                  "mbps" : 634.25,
                  "retransmits" : 0
                }
              ],
              "id" : "00000000-0000-0000-0000-000000000002",
              "ipAddress" : "203.0.113.7",
              "ipProvider" : "Example Networks",
              "jitterMilliseconds" : 1.24,
              "pingMilliseconds" : 6.24,
              "serverHost" : "nas.example.invalid",
              "serverName" : "Office \\"NAS\\", rack 2",
              "udpDownloadJitterMilliseconds" : 0.416,
              "udpDownloadLossPercent" : 0.25,
              "udpMbps" : 10,
              "udpUploadJitterMilliseconds" : 1.1,
              "udpUploadLossPercent" : 1.75,
              "uploadMbps" : 92.126,
              "uploadPingMilliseconds" : 95.5,
              "uploadStreams" : [
                {
                  "mbps" : 92.126
                }
              ]
            },
            {
              "date" : "2026-12-06T23:00:00Z",
              "downloadMbps" : 48,
              "downloadStreams" : [

              ],
              "id" : "00000000-0000-0000-0000-000000000001",
              "serverHost" : "homelab.example.invalid",
              "serverName" : "Homelab",
              "uploadStreams" : [

              ]
            }
          ],
          "version" : 1
        }
        """)
    }

    /// The day in the name is the user's: 23:00 UTC on the 7th is already the 8th in Prague.
    @Test func theFileIsNamedForTheLocalDay() throws {
        let prague = try #require(TimeZone(identifier: "Europe/Prague"))

        let date = Date(timeIntervalSince1970: 1_796_684_400)

        let tests = HistoryExport([], kind: .tests, format: .json, exportedAt: date)
        let served = HistoryExport([], kind: .served, format: .csv, exportedAt: date)

        #expect(tests.fileName(in: prague) == "Lopecast History 2026-12-08.json")
        #expect(served.fileName(in: prague) == "Lopecast Served Tests 2026-12-08.csv")
    }

    /// A bidirectional TCP test, and a UDP test where only the client sent.
    static let servedTests = [
        HistoryEntry(
            id: UUID(4),
            recordedAt: Date(timeIntervalSince1970: 1_796_684_400),
            served: ServedTestResult(
                info: ServedTestInfo(
                    peer: "192.0.2.30",
                    directions: [.received, .sent],
                    streams: 2,
                    duration: .seconds(10)
                ),
                receivedMbps: 941.256,
                sentMbps: 87.5,
                duration: .seconds(10)
            )
        ),
        HistoryEntry(
            id: UUID(3),
            recordedAt: Date(timeIntervalSince1970: 1_796_598_000),
            served: ServedTestResult(
                info: ServedTestInfo(
                    peer: "fd00::30",
                    directions: [.received],
                    streams: 1,
                    duration: .seconds(10)
                ),
                receivedMbps: 48,
                sentMbps: nil,
                duration: .seconds(10),
                udp: UDPResult(jitterMilliseconds: 0.42, lost: 4, packets: 512)
            )
        )
    ]

    /// The served tests' own columns: no server, ping or address, which they don't have.
    @Test func theServedCSVHasARowPerTest() {
        let export = HistoryExport(Self.servedTests, kind: .served, format: .csv, exportedAt: .now)

        #expect(export.csv() == """
        date,client,received_mbps,sent_mbps,udp_jitter_ms,udp_loss_percent\r
        2026-12-07T23:00:00Z,192.0.2.30,941.26,87.50,,\r
        2026-12-06T23:00:00Z,fd00::30,48.00,,0.42,0.78\r

        """)
    }

    @Test func theServedJSONHasEveryTest() throws {
        let export = HistoryExport(Self.servedTests, kind: .served, format: .json, exportedAt: .now)

        let json = try #require(String(data: export.json(), encoding: .utf8))

        #expect(json == """
        {
          "servedTests" : [
            {
              "client" : "192.0.2.30",
              "date" : "2026-12-07T23:00:00Z",
              "id" : "00000000-0000-0000-0000-000000000004",
              "receivedMbps" : 941.256,
              "sentMbps" : 87.5
            },
            {
              "client" : "fd00::30",
              "date" : "2026-12-06T23:00:00Z",
              "id" : "00000000-0000-0000-0000-000000000003",
              "receivedMbps" : 48,
              "udpJitterMilliseconds" : 0.42,
              "udpLossPercent" : 0.78125
            }
          ],
          "version" : 1
        }
        """)
    }

    /// Without Pro, Export opens the paywall; with it the view shares the file and the action changes nothing.
    @Test(arguments: [false, true])
    func exportNeedsPro(isPro: Bool) async {
        @Shared(.isPro) var pro
        $pro.withLock { $0 = isPro }
        let store = TestStore(initialState: History.State()) {
            History()
        }

        if isPro {
            await store.send(\.view.exportTapped)
        } else {
            await store.send(\.view.exportTapped) {
                $0.paywall = Paywall.State(reason: .historyExport)
            }
        }
    }
}
