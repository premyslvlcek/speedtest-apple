//
//  UDPLossChart.swift
//  DesignSystem
//
//  Created by Premysl Vlcek on 12.12.2026.
//

import Charts
import SwiftUI

public struct LossBar: Sendable, Equatable {
    /// Seconds on the graph's axis.
    public var start: Double
    public var end: Double
    public var percent: Double

    public init(start: Double, end: Double, percent: Double) {
        self.start = start
        self.end = end
        self.percent = percent
    }
}

/// A run's UDP loss: a bar per stretch, the download's then the upload's, in their colors. A stretch without loss
/// is a thin line at 0, so the graph shows it was measured. Decorative for VoiceOver: the UDP loss row carries the
/// same information.
public struct UDPLossChart: View {
    private let download: [LossBar]
    private let upload: [LossBar]
    private let duration: Double

    public init(download: [LossBar], upload: [LossBar], duration: Double) {
        self.download = download
        self.upload = upload
        self.duration = duration
    }

    public var body: some View {
        let upperBound = Self.upperBound(for: download + upload)
        Chart {
            ForEach(Array(download.enumerated()), id: \.offset) { _, bar in
                mark(bar, tint: Palette.download, upperBound: upperBound)
            }
            ForEach(Array(upload.enumerated()), id: \.offset) { _, bar in
                mark(bar, tint: Palette.upload, upperBound: upperBound)
            }
        }
        .chartXScale(domain: 0 ... max(duration, 0.1))
        .chartYScale(domain: 0 ... upperBound)
        .chartXAxis(.hidden)
        .chartYAxis {
            AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) { value in
                AxisGridLine()
                AxisValueLabel {
                    if let percent = value.as(Double.self) {
                        Text(verbatim: SpeedFormat.axisPercent(percent))
                    }
                }
            }
        }
        .frame(height: SpeedChart.height)
        .accessibilityHidden(true)
    }

    private func mark(_ bar: LossBar, tint: Color, upperBound: Double) -> some ChartContent {
        RectangleMark(
            xStart: .value(Text(.chartTime), bar.start),
            xEnd: .value(Text(.chartTime), bar.end),
            yStart: .value(Text(.chartLoss), 0),
            // A stretch without loss is a faint sliver, so the graph shows it was measured.
            yEnd: .value(Text(.chartLoss), max(bar.percent, upperBound / 40))
        )
        .foregroundStyle(tint.gradient)
        .cornerRadius(2)
        .opacity(bar.percent > 0 ? 1 : 0.35)
    }

    /// At least 5 %, so a little loss doesn't fill the graph; otherwise the highest bar rounded up to 5 %.
    nonisolated static func upperBound(for bars: [LossBar]) -> Double {
        let highest = bars.map(\.percent).max() ?? 0
        return max(5, (highest / 5).rounded(.up) * 5)
    }
}
