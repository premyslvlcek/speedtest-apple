//
//  Stopwatch.swift
//  IPerf3
//
//  Created by Premysl Vlcek on 12.12.2026.
//

/// The time since it was made on any `Clock<Duration>`, whose `Instant` an existential can't name.
struct Stopwatch: Sendable {
    private let read: @Sendable () -> Duration

    init(clock: any Clock<Duration>) {
        read = Self.reader(for: clock)
    }

    func elapsed() -> Duration {
        read()
    }

    private static func reader<C: Clock>(for clock: C) -> @Sendable () -> Duration where C.Duration == Duration {
        let origin = clock.now
        return { origin.duration(to: clock.now) }
    }
}
