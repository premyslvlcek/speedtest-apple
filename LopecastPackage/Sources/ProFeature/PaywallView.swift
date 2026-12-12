//
//  PaywallView.swift
//  ProFeature
//
//  Created by Premysl Vlcek on 02.12.2026.
//

import ComposableArchitecture
import DesignSystem
import SwiftUI

/// What Pro adds, then Buy and Restore.
@ViewAction(for: Paywall.self)
public struct PaywallView: View {
    @Bindable public var store: StoreOf<Paywall>

    public init(store: StoreOf<Paywall>) {
        self.store = store
    }

    public var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    Text(.paywallTitle)
                        .font(.largeTitle.bold())
                    Text(.paywallSubtitle)
                        .foregroundStyle(.secondary)
                    if let reason = store.reason {
                        reasonText(reason)
                            .font(.callout.weight(.medium))
                            .padding(12)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Palette.download.opacity(0.12), in: .rect(cornerRadius: 12))
                    }
                    VStack(alignment: .leading, spacing: 14) {
                        feature(.paywallFeatureServers, systemImage: "server.rack")
                        feature(.paywallFeatureTuning, systemImage: "slider.horizontal.3")
                        feature(.paywallFeatureHistory, systemImage: "clock.arrow.circlepath")
                        feature(.paywallFeatureDetails, systemImage: "chart.bar.xaxis")
                        feature(.paywallFeaturePingGraph, systemImage: "waveform.path.ecg")
                        feature(.paywallFeatureUdp, systemImage: "dot.radiowaves.up.forward")
                        feature(.paywallFeatureServing, systemImage: "antenna.radiowaves.left.and.right")
                        feature(.paywallFeatureSync, systemImage: "icloud")
                    }
                    .padding(.vertical, 8)
                }
                .padding(24)
                .frame(maxWidth: 520, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
            .safeAreaInset(edge: .bottom) {
                buttons
                    .padding(.horizontal, 24)
                    .padding(.vertical, 12)
                    .frame(maxWidth: 520)
                    .frame(maxWidth: .infinity)
                    .background(.bar)
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button {
                        send(.closeTapped)
                    } label: {
                        Text(.paywallClose)
                    }
                }
            }
            .task {
                await send(.task).finish()
            }
        }
        #if os(macOS)
        .frame(minWidth: 420, minHeight: 520)
        #endif
    }

    private var buttons: some View {
        VStack(spacing: 10) {
            Button {
                send(.buyTapped)
            } label: {
                Group {
                    if let product = store.product {
                        Text(.paywallBuy(product.displayPrice))
                    } else if store.isLoadingProduct {
                        ProgressView()
                    } else {
                        Text(.paywallUnavailable)
                    }
                }
                .frame(maxWidth: .infinity)
            }
            .startStopButtonStyle(.start)
            .disabled(store.product == nil || store.isBusy)
            .accessibilityIdentifier("buyProButton")

            Button {
                send(.restoreTapped)
            } label: {
                Text(.paywallRestore)
            }
            .disabled(store.isBusy)

            Group {
                switch store.message {
                case .pending:
                    Text(.paywallPending)

                case .nothingToRestore:
                    Text(.paywallNothingToRestore)

                case .failed:
                    Text(.paywallFailed)

                case .none:
                    Text(.paywallFootnote)
                }
            }
            .font(.footnote)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
        }
    }

    private func reasonText(_ reason: Paywall.Reason) -> Text {
        switch reason {
        case .savedServers:
            Text(.paywallReasonSavedServers(ProLimits.freeSavedServers))

        case .history:
            Text(.paywallReasonHistory(ProLimits.freeHistoryRuns))

        case .testOptions:
            Text(.paywallReasonTestOptions)

        case .streamDetails:
            Text(.paywallReasonStreamDetails)

        case .historyExport:
            Text(.paywallReasonHistoryExport)

        case .serving:
            Text(.paywallReasonServing)

        case .pingGraph:
            Text(.paywallReasonPingGraph)

        case .udp:
            Text(.paywallReasonUdp)
        }
    }

    private func feature(_ title: LocalizedStringResource, systemImage: String) -> some View {
        Label {
            Text(title)
        } icon: {
            Image(systemName: systemImage)
                .foregroundStyle(Palette.download)
        }
    }
}
