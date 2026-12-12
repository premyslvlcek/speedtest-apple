//
//  LopecastShortcuts.swift
//  Lopecast
//
//  Created by Premysl Vlcek on 12.12.2026.
//

import AppIntents
import LopecastFeature

/// Starts a run in the app, as Start does. Free.
struct RunSpeedTestIntent: AppIntent {
    static let title: LocalizedStringResource = "intent.runSpeedTest.title"
    static let description = IntentDescription("intent.runSpeedTest.description")
    /// The run goes on screen: it needs the app in the foreground, as a run started there does.
    static let openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult {
        await SpeedTestScene.runFromShortcut()
        return .result()
    }
}

/// The newest finished run, without opening the app. Free; the ping under load and UDP only with Pro.
struct GetLastResultIntent: AppIntent {
    static let title: LocalizedStringResource = "intent.getLastResult.title"
    static let description = IntentDescription("intent.getLastResult.description")

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<SpeedTestResultEntity> & ProvidesDialog {
        guard let run = try await SpeedTestScene.lastRun() else {
            throw NoRunYetError()
        }

        return .result(value: SpeedTestResultEntity(run), dialog: IntentDialog(run.summary()))
    }
}

/// A finished run, as Shortcuts passes it to the next action. Speeds in Mbps, times in milliseconds.
struct SpeedTestResultEntity: TransientAppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "entity.speedTestResult.type"

    @Property(title: "entity.speedTestResult.date")
    var date: Date
    @Property(title: "entity.speedTestResult.server")
    var server: String
    @Property(title: "entity.speedTestResult.download")
    var downloadMbps: Double
    @Property(title: "entity.speedTestResult.upload")
    var uploadMbps: Double?
    @Property(title: "entity.speedTestResult.ping")
    var pingMilliseconds: Double?
    @Property(title: "entity.speedTestResult.loadedPing")
    var loadedPingMilliseconds: Double?
    @Property(title: "entity.speedTestResult.udpLoss")
    var udpLossPercent: Double?
    @Property(title: "entity.speedTestResult.udpJitter")
    var udpJitterMilliseconds: Double?

    var summary: LocalizedStringResource = ""

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(server)", subtitle: summary)
    }

    init() {}

    init(_ run: LastRun) {
        date = run.date
        server = run.serverName
        downloadMbps = run.downloadMbps
        uploadMbps = run.uploadMbps
        pingMilliseconds = run.pingMilliseconds
        loadedPingMilliseconds = run.loadedPingMilliseconds
        udpLossPercent = run.udpLossPercent
        udpJitterMilliseconds = run.udpJitterMilliseconds
        summary = run.summary()
    }
}

/// No run has finished yet: Shortcuts shows the message and stops.
struct NoRunYetError: Error, CustomLocalizedStringResourceConvertible {
    var localizedStringResource: LocalizedStringResource {
        "intent.getLastResult.noRun"
    }
}

/// The phrases Siri and Spotlight know without any setup.
struct LopecastShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: RunSpeedTestIntent(),
            phrases: [
                "Run a speed test in \(.applicationName)",
                "Test my internet speed with \(.applicationName)"
            ],
            shortTitle: "intent.runSpeedTest.shortTitle",
            systemImageName: "speedometer"
        )
        AppShortcut(
            intent: GetLastResultIntent(),
            phrases: [
                "Get my last \(.applicationName) result",
                "What was my last speed in \(.applicationName)"
            ],
            shortTitle: "intent.getLastResult.shortTitle",
            systemImageName: "clock.arrow.circlepath"
        )
    }
}
