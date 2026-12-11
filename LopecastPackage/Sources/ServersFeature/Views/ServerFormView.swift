//
//  ServerFormView.swift
//  ServersFeature
//
//  Created by Premysl Vlcek on 02.12.2026.
//

import ComposableArchitecture
import SwiftUI

/// The add and edit sheet: name, host and port.
@ViewAction(for: ServerForm.self)
struct ServerFormView: View {
    @Bindable var store: StoreOf<ServerForm>

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField(text: $store.fields.name, prompt: Text(.formNamePrompt)) {
                        Text(.formName)
                    }
                    TextField(text: $store.fields.host, prompt: Text(.formHostPrompt)) {
                        Text(.formHost)
                    }
                    .autocorrectionDisabled()
                    #if os(iOS)
                        .textInputAutocapitalization(.never)
                        .keyboardType(.URL)
                    #endif
                    TextField(text: $store.fields.port) {
                        Text(.formPort)
                    }
                    #if os(iOS)
                    .keyboardType(.numberPad)
                    #endif
                } footer: {
                    footer
                }
            }
            .formStyle(.grouped)
            .navigationTitle(Text(store.isNew ? .formNewTitle : .formEditTitle))
            #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
            #endif
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button {
                            send(.cancelTapped)
                        } label: {
                            Text(.formCancel)
                        }
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button {
                            send(.saveTapped)
                        } label: {
                            Text(.formSave)
                        }
                        .disabled(!store.canSave)
                    }
                }
        }
        #if os(macOS)
        .frame(minWidth: 380, minHeight: 280)
        #endif
    }

    @ViewBuilder
    private var footer: some View {
        switch store.problem {
        case .hostInvalid:
            Text(.formHostInvalid)
                .foregroundStyle(.red)

        case .portInvalid:
            Text(.formPortInvalid)
                .foregroundStyle(.red)

        case .hostMissing, .none:
            Text(.formFooter)
        }
    }
}
