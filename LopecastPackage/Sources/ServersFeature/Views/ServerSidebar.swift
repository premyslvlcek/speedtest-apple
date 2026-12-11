//
//  ServerSidebar.swift
//  ServersFeature
//
//  Created by Premysl Vlcek on 02.12.2026.
//

import ComposableArchitecture
import Persistence
import ProFeature
import SwiftUI

/// The sidebar on iPad and Mac: Automatic and the saved servers; the selected row is what the next run measures.
@ViewAction(for: ServerList.self)
public struct ServerSidebar: View {
    @Bindable public var store: StoreOf<ServerList>
    /// While a test runs the choice stays put; the run already has its server.
    let isLocked: Bool

    public init(store: StoreOf<ServerList>, isLocked: Bool) {
        self.store = store
        self.isLocked = isLocked
    }

    public var body: some View {
        List(selection: selection) {
            AutomaticRow()
                .tag(ServerChoice.automatic)
            Section {
                ForEach(store.servers) { server in
                    ServerRow(server: server)
                        .tag(ServerChoice.saved(server.id))
                        .contextMenu {
                            Button {
                                send(.editTapped(server))
                            } label: {
                                Label {
                                    Text(.serversEdit)
                                } icon: {
                                    Image(systemName: "pencil")
                                }
                            }
                            Button(role: .destructive) {
                                send(.deleteTapped(server.id))
                            } label: {
                                Label {
                                    Text(.serversDelete)
                                } icon: {
                                    Image(systemName: "trash")
                                }
                            }
                        }
                }
                .onDelete { offsets in
                    for offset in offsets {
                        send(.deleteTapped(store.servers[offset].id))
                    }
                }
            } header: {
                Text(.serversSavedHeader)
            } footer: {
                if store.servers.isEmpty {
                    Text(.serversEmptyMessage)
                }
            }
            nearbySection
        }
        .task { await send(.task).finish() }
        .disabled(isLocked)
        .accessibilityIdentifier("serverSidebar")
        .toolbar {
            ToolbarItem {
                Button {
                    send(.addTapped)
                } label: {
                    Label {
                        Text(.serversAdd)
                    } icon: {
                        Image(systemName: "plus")
                    }
                }
            }
        }
        .sheet(item: $store.scope(\.form, action: \.form)) { formStore in
            ServerFormView(store: formStore)
        }
        .sheet(item: $store.scope(\.paywall, action: \.paywall)) { paywallStore in
            PaywallView(store: paywallStore)
        }
    }

    /// The devices found with Lopecast in Serve mode, or the button that starts looking for them.
    private var nearbySection: some View {
        Section {
            if store.findsNearby {
                ForEach(store.nearby) { server in
                    NearbyRow(server: server)
                        .tag(ServerChoice.nearby(server.name))
                }
            } else {
                Button {
                    send(.findNearbyTapped)
                } label: {
                    Text(.serversNearbyFind)
                }
                .accessibilityIdentifier("findNearbyButton")
            }
        } header: {
            Text(.serversNearbyHeader)
        } footer: {
            NearbyFooter(store: store)
        }
    }

    /// Choosing a row; a list can't choose nothing, so the binding is never set to `nil`.
    private var selection: Binding<ServerChoice?> {
        Binding {
            store.choice
        } set: { choice in
            if let choice {
                send(.chosen(choice))
            }
        }
    }
}

/// Under the nearby devices: what finding them means before it's on, what appears once it is, or why nothing can.
struct NearbyFooter: View {
    let store: StoreOf<ServerList>

    var body: some View {
        if !store.findsNearby {
            Text(.serversNearbyExplain)
        } else if store.nearbyStatus == .denied {
            Text(.serversNearbyDenied)
        } else if store.nearby.isEmpty {
            Text(.serversNearbyEmpty)
        }
    }
}
