//
//  ProtocolState.swift
//  IPerf3
//
//  Created by Premysl Vlcek on 28.11.2026.
//

/// A state byte on the iperf3 control connection (`iperf_api.h` in esnet/iperf).
///
/// Each step of a test is announced by one byte, a signed char on the wire: the two error states are negative
/// (`0xFF`, `0xFE`). A TCP test, as captured from iperf 3.22.1:
///
///     client → server   cookie (37 bytes)
///     server → client   parameterExchange
///     client → server   parameters (JSON frame)
///     server → client   createStreams                 the client opens its data connections, each sends the cookie
///     server → client   testStart, testRunning        data flows
///     client → server   testEnd
///     server → client   exchangeResults
///     client → server   its results (JSON frame)
///     server → client   its results (JSON frame), then displayResults
///     client → server   done
///
/// States iperf3 only uses inside one process (stream begin/end, result request, iperf start) aren't listed.
public enum ProtocolState: Int8, Sendable, Equatable, CaseIterable {
    case testStart = 1
    case testRunning = 2
    case testEnd = 4
    case parameterExchange = 9
    case createStreams = 10
    case serverTerminate = 11
    case clientTerminate = 12
    case exchangeResults = 13
    case displayResults = 14
    /// `IPERF_DONE`: the client's last byte.
    case done = 16
    /// The server is running another test. It closes the connection after this byte.
    case accessDenied = -1
    /// Followed by two big-endian 32-bit numbers, see `IPerf3Error.init(serverErrorPayload:)`.
    case serverError = -2

    /// The state a byte read from the control connection stands for, or nil for a byte iperf3 never sends.
    public init?(byte: UInt8) {
        self.init(rawValue: Int8(bitPattern: byte))
    }

    /// The byte to write on the control connection.
    public var byte: UInt8 {
        UInt8(bitPattern: rawValue)
    }
}
