//
//  ServerRow.swift
//  ServersFeature
//
//  Created by Premysl Vlcek on 02.12.2026.
//

import Persistence
import SpeedTestKit
import SwiftUI

/// A saved server: its name, and its address under it.
struct ServerRow: View {
    let server: SavedServer

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: server.name)
            if let address = Server(saved: server)?.address {
                Text(verbatim: address)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// Automatic, with what it means under it.
struct AutomaticRow: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(.serversAutomatic)
            Text(.serversAutomaticDetail)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }
}

/// A nearby device: its name, and its local host and port under it.
struct NearbyRow: View {
    let server: NearbyServer

    var body: some View {
        Label {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: server.name)
                Text(verbatim: Server(nearby: server).address)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        } icon: {
            Image(systemName: "antenna.radiowaves.left.and.right")
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("nearbyRow")
    }
}
