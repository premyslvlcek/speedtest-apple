//
//  SpeedTestScene.swift
//  SpeedTestFeature
//
//  Created by Premysl Vlcek on 01.10.2026.
//

import ComposableArchitecture
import HistoryFeature
import OSLog
import Persistence
import SpeedTestKit
import SQLiteData
import SwiftUI

/// The app's only scene. It owns the root store, so the app target needs nothing but this module.
/// One window on the Mac and no multiple scenes on iPad: a second window would share the store.
public struct SpeedTestScene: Scene {
    /// The root store, created once, on first use.
    @MainActor private static let store = makeStore()

    public init() {}

    /// Prepares the app's dependencies, then creates the store. Both happen here, once: dependencies are prepared
    /// once per launch and before anything reads them, and nothing reads them before the store exists.
    @MainActor private static func makeStore() -> StoreOf<SpeedTest> {
        prepareDependencies {
            if LaunchOptions.isScriptedRun {
                // A run of a few seconds with no network or ICMP, and a history and servers that aren't saved.
                $0.defaultDatabase = AppDatabase.inMemory()
                $0.serverCatalog = .scripted
                $0.clientIPLookup = .scripted
                $0.pingService = .scripted
                $0.transferMeter = .scripted
                $0.purchaseClient = .preview
                $0.cloudSync = .disabled
            } else {
                $0.defaultDatabase = Self.openDatabase()
                do {
                    $0.defaultSyncEngine = try AppDatabase.syncEngine(for: $0.defaultDatabase)
                } catch {
                    // The app works without sync; only this device keeps its data.
                    Logger(subsystem: Bundle.main.bundleIdentifier ?? "SpeedTest", category: "Sync")
                        .error("Creating the sync engine failed: \(error.localizedDescription, privacy: .public)")
                    $0.cloudSync = .disabled
                }
                if LaunchOptions.isProOwned {
                    $0.purchaseClient = .owned
                }
                if let host = LaunchOptions.iperf3Server {
                    // One iperf3 server typed at launch instead of the catalog's.
                    let server = Server(name: host, host: host, ports: 5201 ... 5201, source: .saved)
                    $0.serverCatalog = ServerCatalog(servers: { [server] })
                }
            }
        }
        if LaunchOptions.isServing {
            serveForDebugging()
        }
        return Store(initialState: SpeedTest.State()) {
            SpeedTest()
        }
    }

    /// `-serve`: serves on port 5201 for the app's lifetime and logs what happens.
    @MainActor private static func serveForDebugging() {
        @Dependency(\.serveService) var serveService
        let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "SpeedTest", category: "Serve")
        logger.notice("Addresses: \(serveService.localAddresses().joined(separator: ", "), privacy: .public)")
        Task {
            do {
                for try await event in serveService.serve(5201) {
                    logger.notice("\(String(describing: event), privacy: .public)")
                }
            } catch {
                logger.error("Serving stopped: \(String(describing: error), privacy: .public)")
            }
        }
    }

    /// The database on disk, with the history from before it imported once; one in memory if the file can't be
    /// opened, so the app still runs and only what it saves is lost when it quits.
    private static func openDatabase() -> any DatabaseWriter {
        do {
            return try AppDatabase.make(
                importingHistoryFrom: .applicationSupportDirectory.appending(component: "history.json")
            )
        } catch {
            Logger(subsystem: Bundle.main.bundleIdentifier ?? "SpeedTest", category: "Database")
                .error("Opening the database failed: \(error.localizedDescription, privacy: .public)")
            return AppDatabase.inMemory()
        }
    }

    public var body: some Scene {
        #if os(macOS)
            Window(Text(.appTitle), id: "speed-test") {
                SpeedTestView(store: Self.store)
                    .frame(minWidth: 880, idealWidth: 1060, minHeight: 560, idealHeight: 680)
            }
            .windowResizability(.contentSize)
            .commands {
                SpeedTestCommands(store: Self.store)
            }
        #else
            WindowGroup {
                SpeedTestView(store: Self.store)
            }
        #endif
    }
}
