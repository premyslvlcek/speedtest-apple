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
            } label: {
                Text(.serversPicker)
            }
            .pickerStyle(.inline)
            Divider()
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
    }

    private var choice: Binding<ServerChoice> {
        Binding {
            store.choice
        } set: {
            send(.chosen($0))
        }
    }
}
