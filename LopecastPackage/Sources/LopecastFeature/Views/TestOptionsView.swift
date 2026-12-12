//
//  TestOptionsView.swift
//  LopecastFeature
//
//  Created by Premysl Vlcek on 07.12.2026.
//

import ComposableArchitecture
import LopecastKit
import ProFeature
import SwiftUI

/// Streams and lengths as steppers, and the iCloud switch; locked, with Unlock, in the free version.
@ViewAction(for: TestOptionsForm.self)
struct TestOptionsView: View {
    @Bindable var store: StoreOf<TestOptionsForm>

    var body: some View {
        NavigationStack {
            Form {
                if !store.isPro {
                    Section {
                        Button {
                            send(.unlockTapped)
                        } label: {
                            Label {
                                Text(.optionsUnlock)
                            } icon: {
                                Image(systemName: "lock")
                            }
                        }
                        .accessibilityIdentifier("unlockOptionsButton")
                    } footer: {
                        Text(
                            .optionsLockedFooter(
                                TestOptions.standard.streams,
                                TestOptions.standard.downloadSeconds,
                                TestOptions.standard.uploadSeconds
                            )
                        )
                    }
                }

                Section {
                    stepper(
                        .optionsStreams,
                        value: store.current.streams,
                        in: TestOptions.streamRange,
                        valueText: Text(store.current.streams, format: .number)
                    ) { send(.streamsChanged($0)) }
                    stepper(
                        .optionsDownload,
                        value: store.current.downloadSeconds,
                        in: TestOptions.secondsRange,
                        valueText: Text(.optionsSeconds(store.current.downloadSeconds))
                    ) { send(.downloadSecondsChanged($0)) }
                    stepper(
                        .optionsUpload,
                        value: store.current.uploadSeconds,
                        in: TestOptions.secondsRange,
                        valueText: Text(.optionsSeconds(store.current.uploadSeconds))
                    ) { send(.uploadSecondsChanged($0)) }
                } footer: {
                    Text(.optionsFooter)
                }

                Section {
                    Picker(selection: Binding(
                        get: { store.current.udpMbps },
                        set: { send(.udpMbpsChanged($0)) }
                    )) {
                        ForEach(TestOptions.udpRates, id: \.self) { mbps in
                            Text(.optionsUdpRateValue(mbps)).tag(mbps)
                        }
                    } label: {
                        Text(.optionsUdpRate)
                    }
                    .disabled(!store.isPro)
                    .accessibilityIdentifier("udpRatePicker")
                } footer: {
                    Text(.optionsUdpRateFooter)
                }

                Section {
                    syncRow
                } footer: {
                    Text(.optionsSyncFooter)
                }

                if store.isPro {
                    Section {
                        Button {
                            send(.resetTapped)
                        } label: {
                            Text(.optionsReset)
                        }
                        .disabled(store.current == .standard)
                    }
                }
            }
            .formStyle(.grouped)
            .navigationTitle(Text(.optionsTitle))
            #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
            #endif
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button {
                            send(.doneTapped)
                        } label: {
                            Text(.optionsDone)
                        }
                    }
                }
                .sheet(item: $store.scope(\.paywall, action: \.paywall)) { paywallStore in
                    PaywallView(store: paywallStore)
                }
        }
        #if os(macOS)
        .frame(minWidth: 380, minHeight: 360)
        #endif
    }

    /// A switch with Pro; the free version shows the value alone, as it does the steppers.
    @ViewBuilder
    private var syncRow: some View {
        if store.isPro {
            Toggle(isOn: Binding(get: { store.syncsWithICloud }, set: { send(.syncToggled($0)) })) {
                Text(.optionsSync)
            }
            .accessibilityIdentifier("syncToggle")
        } else {
            LabeledContent {
                Text(.optionsSyncOff)
            } label: {
                Text(.optionsSync)
            }
        }
    }

    private func stepper(
        _ title: LocalizedStringResource,
        value: Int,
        in range: ClosedRange<Int>,
        valueText: Text,
        onChange: @escaping (Int) -> Void
    ) -> some View {
        let row = LabeledContent {
            valueText
                .monospacedDigit()
        } label: {
            Text(title)
        }
        // The free version shows the values alone: a disabled stepper is drawn just like an enabled one.
        return Group {
            if store.isPro {
                // Increment and decrement, not a `Binding`: its setter must be `@Sendable` in the newest SDK. At an end
                // of the range a tap changes nothing.
                Stepper {
                    row
                } onIncrement: {
                    onChange(min(value + 1, range.upperBound))
                } onDecrement: {
                    onChange(max(value - 1, range.lowerBound))
                }
            } else {
                row
            }
        }
    }
}
