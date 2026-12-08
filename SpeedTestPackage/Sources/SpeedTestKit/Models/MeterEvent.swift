//
//  MeterEvent.swift
//  SpeedTestKit
//
//  Created by Premysl Vlcek on 07.12.2026.
//

/// What a measurement reports: its samples, then, once the transfer has ended as its protocol does, the server's
/// view of each stream.
public enum MeterEvent: Sendable, Equatable {
    case sample(ThroughputSample)
    /// After the last sample. Empty when the server didn't answer in time or reported nothing.
    case streams([StreamStat])
}
