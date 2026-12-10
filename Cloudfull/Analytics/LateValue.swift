//
//  Cloudfull
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import Foundation

/// Waits for a value that a first read did not give. Two sources: a timed read after each
/// delay of a schedule, and a value offered from other code. After the schedule is used up it
/// waits for an offer with no time limit. The sleep is injected so a test runs without waiting.
@MainActor
final class LateValue<Value> {
    private let sleep: (Duration) async -> Void
    /// The latest offered value of this process.
    private(set) var offered: Value?
    private var wake: AsyncStream<Void>.Continuation?

    init(sleep: @escaping (Duration) async -> Void = { try? await Task.sleep(for: $0) }) {
        self.sleep = sleep
    }

    /// Keeps the value and wakes a running wait at once.
    func offer(_ value: Value) {
        offered = value
        wake?.yield()
    }

    /// The first value from: a value already offered, a read after each delay, or a later offer.
    /// nil only when the task is cancelled. One wait at a time.
    func wait(schedule: [Duration], read: () async -> Value?) async -> Value? {
        if let offered { return offered }
        let (ticks, continuation) = AsyncStream<Void>.makeStream()
        wake = continuation
        let timer = Task { @MainActor [weak self] in
            for delay in schedule {
                await self?.sleep(delay)
                if Task.isCancelled { return }
                continuation.yield()
            }
        }
        defer {
            timer.cancel()
            continuation.finish()
            wake = nil
        }
        for await _ in ticks {
            if let offered { return offered }
            if let value = await read() { return value }
        }
        return nil
    }
}
