//
//  SpeedTestScene.swift
//  LopecastFeature
//
//  Created by Premysl Vlcek on 01.10.2026.
//

import ComposableArchitecture
import HistoryFeature
import LopecastKit
import OSLog
import Persistence
import ProFeature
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
                $0.udpMeter = .scripted
                // `-proOwned` works here too, so the Pro screens can be seen on the scripted run.
                $0.purchaseClient = LaunchOptions.isProOwned ? .owned : .preview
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
        var state = SpeedTest.State()
        if LaunchOptions.isServing {
            state.mode = .serve
        }
        return Store(initialState: state) {
            SpeedTest()
        }
    }

    /// Shortcuts' "Run Speed Test", once the app is open: starts a run as Start does, on the Test screen. Nothing
    /// while a run or a client's test goes on. Pro is known first: on a launch by the shortcut, the run could start
    /// before the screen has asked StoreKit, and a Pro run would leave out its Pro parts.
    @MainActor public static func runFromShortcut() async {
        await store.send(.entitlementChanged(ownsPro()))
        store.send(.runRequested)
    }

    /// Shortcuts' "Get Last Result", which may run without the app on screen: the newest finished run, or `nil` before
    /// the first. Pro is asked of StoreKit: the app's own flag is set only once its screen has appeared.
    @MainActor public static func lastRun() async throws -> LastRun? {
        // The store's creation prepares the dependencies: the database is the app's.
        _ = store
        @Dependency(\.defaultDatabase) var database
        let entry = try await database.read { db in
            try HistoryEntry
                .where { $0.receivedMbps.is(nil) && $0.sentMbps.is(nil) }
                .order { $0.date.desc() }
                .fetchOne(db)
        }
        guard let entry else {
            return nil
        }

        return await LastRun(entry, isPro: ownsPro())
    }

    /// StoreKit's current answer: the entitlement's first value.
    @MainActor private static func ownsPro() async -> Bool {
        _ = store
        @Dependency(\.purchaseClient) var purchaseClient
        for await owned in purchaseClient.entitlement() {
            return owned
        }
        return false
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
