//
//  PingChart.swift
//  DesignSystem
//
//  Created by Premysl Vlcek on 12.12.2026.
//

import Charts
import SwiftUI

public struct PingPoint: Sendable, Equatable {
    public var seconds: Double
    public var milliseconds: Double

    public init(seconds: Double, milliseconds: Double) {
        self.seconds = seconds
        self.milliseconds = milliseconds
    }
}

/// A finished run's ping under load: every reply as a dot, the download's then the upload's one after the other,
/// in their colors, over a dashed line at the idle ping. Lost pings leave a gap. Decorative for VoiceOver: the Ping
/// and Ping under load rows carry the same information.
public struct PingChart: View {
    private let download: [PingPoint]
    private let upload: [PingPoint]
    private let idle: Double?
    private let duration: Double

    /// `upload` counts from the end of the download, `duration` is both transfers together.
    public init(download: [PingPoint], upload: [PingPoint], idle: Double?, duration: Double) {
        self.download = download
        self.upload = upload
        self.idle = idle
        self.duration = duration
    }

    public var body: some View {
        Chart {
            ForEach(Array(download.enumerated()), id: \.offset) { _, point in
                dot(point, tint: Palette.download)
            }
            ForEach(Array(upload.enumerated()), id: \.offset) { _, point in
                dot(point, tint: Palette.upload)
            }
            // A ForEach over zero or one value instead of `if let`, as in SpeedChart.
            ForEach(idle.map { [$0] } ?? [], id: \.self) { value in
                RuleMark(y: .value(Text(.chartIdlePing), value))
                    .foregroundStyle(Palette.secondaryText)
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
                    // The dashed line says what it is; the dots need no label, their colors are the transfers'.
                    .annotation(position: .top, alignment: .leading, spacing: 2) {
                        Text(.chartIdlePing)
                            .font(.caption2)
                            .foregroundStyle(Palette.secondaryText)
                    }
            }
        }
        .chartXScale(domain: 0 ... max(duration, 0.1))
        .chartYScale(domain: 0 ... SpeedChart.upperBound(points: chartPoints, average: idle))
        .chartPlotStyle { $0.clipped() }
        .chartXAxis(.hidden)
        .chartYAxis {
            AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) { value in
                AxisGridLine()
                AxisValueLabel {
                    // The baseline reads 0, not the "<1 ms" a measured ping that small reads.
                    if let milliseconds = value.as(Double.self) {
                        Text(verbatim: milliseconds == 0 ? "0" : SpeedFormat.ping(milliseconds: milliseconds))
                    }
                }
            }
        }
        .frame(height: SpeedChart.height)
        .accessibilityHidden(true)
    }

    private func dot(_ point: PingPoint, tint: Color) -> some ChartContent {
        PointMark(
            x: .value(Text(.chartTime), point.seconds),
            y: .value(Text(.chartPing), point.milliseconds)
        )
        .symbolSize(16)
        .foregroundStyle(tint)
    }

    /// The replies in the speed graph's terms, for its round-number scale.
    private var chartPoints: [ChartPoint] {
        (download + upload).map { ChartPoint(seconds: $0.seconds, mbps: $0.milliseconds) }
    }
}
