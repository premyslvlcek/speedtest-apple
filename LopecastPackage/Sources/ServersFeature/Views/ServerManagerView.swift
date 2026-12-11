//
//  ServerManagerView.swift
//  ServersFeature
//
//  Created by Premysl Vlcek on 02.12.2026.
//

import ComposableArchitecture
import Persistence
import ProFeature
import SwiftUI

/// The iPhone's sheet for the saved servers: tap to edit, swipe to delete, + to add.
@ViewAction(for: ServerList.self)
public struct ServerManagerView: View {
    @Bindable public var store: StoreOf<ServerList>
    @Environment(\.dismiss) private var dismiss

    public init(store: StoreOf<ServerList>) {
        self.store = store
    }

    public var body: some View {
        NavigationStack {
            List {
                ForEach(store.servers) { server in
                    Button {
                        send(.editTapped(server))
                    } label: {
                        ServerRow(server: server)
                    }
                    .tint(.primary)
                }
                .onDelete { offsets in
                    for offset in offsets {
                        send(.deleteTapped(store.servers[offset].id))
                    }
                }
            }
            .overlay {
                if store.servers.isEmpty {
                    ContentUnavailableView {
                        Label {
                            Text(.serversEmptyTitle)
                        } icon: {
                            Image(systemName: "server.rack")
                        }
                    } description: {
                        Text(.serversEmptyMessage)
                    }
                }
            }
            .navigationTitle(Text(.serversSavedHeader))
            #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
            #endif
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button {
                            dismiss()
                        } label: {
                            Text(.serversDone)
                        }
                    }
                    ToolbarItem(placement: .primaryAction) {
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
    }
}
