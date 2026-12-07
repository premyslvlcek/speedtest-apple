//
//  StreamDetails.swift
//  HistoryFeature
//
//  Created by Premysl Vlcek on 07.12.2026.
//

import ComposableArchitecture
import Foundation
import Persistence
import SpeedTestKit

/// One run's streams, as the server measured them: each connection's speed and, for download, its retransmits.
/// Opened from a finished run and from a History row; Pro only, which the opener checks.
@Reducer
public struct StreamDetails: Sendable {
    @ObservableState
    public struct State: Equatable {
        var serverName: String
        var date: Date
        var download: [StreamStat]
        var upload: [StreamStat]

        public init(serverName: String, date: Date, download: [StreamStat], upload: [StreamStat]) {
            self.serverName = serverName
            self.date = date
            self.download = download
            self.upload = upload
        }

        public init(entry: HistoryEntry) {
            self.init(
                serverName: entry.serverName,
                date: entry.date,
                download: entry.downloadStreams,
                upload: entry.uploadStreams
            )
        }

        /// The fastest stream of either direction: the bars are drawn against it.
        var fastestMbps: Double {
            (download + upload).map(\.mbps).max() ?? 0
        }

        /// The download's retransmits in all, when the server counted them.
        var downloadRetransmits: Int? {
            let counts = download.compactMap(\.retransmits)
            return counts.isEmpty ? nil : counts.reduce(0, +)
        }
    }

    public enum Action: ViewAction {
        case view(View)

        @CasePathable
        public enum View: Sendable {
            case doneTapped
        }
    }

    @Dependency(\.dismiss) var dismiss

    public init() {}

    public var body: some Reducer<State, Action> {
        Reduce { _, action in
            switch action {
            case .view(.doneTapped):
                .run { _ in
                    await dismiss()
                }
            }
        }
    }
}

public extension HistoryEntry {
    /// Whether the run has anything for the details sheet: runs from before they were recorded don't.
    var hasStreamDetails: Bool {
        !downloadStreams.isEmpty || !uploadStreams.isEmpty
    }
}
