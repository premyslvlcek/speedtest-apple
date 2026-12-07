//
//  TestOptionsView.swift
//  SpeedTestFeature
//
//  Created by Premysl Vlcek on 07.12.2026.
//

import ComposableArchitecture
import ProFeature
import SpeedTestKit
import SwiftUI

/// Streams and lengths as steppers; locked, with Unlock, in the free version.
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
