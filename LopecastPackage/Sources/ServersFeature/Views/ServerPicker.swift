//
//  ServerPicker.swift
//  ServersFeature
//
//  Created by Premysl Vlcek on 02.12.2026.
//

import ComposableArchitecture
import SwiftUI

/// The iPhone's server row: a menu with Automatic, the saved servers, and the way to manage them.
@ViewAction(for: ServerList.self)
public struct ServerPicker: View {
    @Bindable public var store: StoreOf<ServerList>
    let isLocked: Bool
    let manage: () -> Void

    public init(store: StoreOf<ServerList>, isLocked: Bool, manage: @escaping () -> Void) {
        self.store = store
        self.isLocked = isLocked
        self.manage = manage
    }

    public var body: some View {
        Menu {
            Picker(selection: choice) {
                Text(.serversAutomatic)
                    .tag(ServerChoice.automatic)
                ForEach(store.servers) { server in
                    Text(verbatim: server.name)
                        .tag(ServerChoice.saved(server.id))
                }
                // The menu's sections are the picker's own: nearby devices are a group under the saved servers.
                if !store.nearby.isEmpty {
                    Section {
                        ForEach(store.nearby) { server in
                            Label {
                                Text(verbatim: server.name)
                            } icon: {
                                Image(systemName: "antenna.radiowaves.left.and.right")
                            }
                            .tag(ServerChoice.nearby(server.name))
                        }
                    } header: {
                        Text(.serversNearbyHeader)
                    }
                }
            } label: {
                Text(.serversPicker)
            }
            .pickerStyle(.inline)
            Divider()
            if !store.findsNearby {
                Button {
                    send(.findNearbyTapped)
                } label: {
                    Text(.serversNearbyFind)
                }
            }
            Button(action: manage) {
                Text(.serversManage)
            }
        } label: {
            LabeledContent {
                HStack(spacing: 4) {
                    if let name = store.choiceName {
                        Text(verbatim: name)
                    } else {
                        Text(.serversAutomatic)
                    }
                    Image(systemName: "chevron.up.chevron.down")
                        .imageScale(.small)
                        .accessibilityHidden(true)
                }
                .foregroundStyle(.secondary)
            } label: {
                Text(.serversPicker)
                    .foregroundStyle(.primary)
            }
        }
        // A row, not a link: without this the menu tints its label with the accent color.
        .tint(.primary)
        .disabled(isLocked)
        .accessibilityIdentifier("serverPicker")
        .task { await send(.task).finish() }
    }

    private var choice: Binding<ServerChoice> {
        Binding {
            store.choice
        } set: {
            send(.chosen($0))
        }
    }
}
