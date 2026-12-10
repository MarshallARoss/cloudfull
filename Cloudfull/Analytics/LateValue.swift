//
//  Cloudfull
//
//  Copyright (C) 2026 Marshall Ross.
//  SPDX-License-Identifier: GPL-3.0-or-later
//

import Foundation

/// Waits for a value that a first read did not give. Two sources: a timed read after each
/// delay of a schedule, and a value offered from other code. The timed reads run in their own
/// task, one after the other, so the waiter never sits inside a read and an offer ends the wait
/// at once. After the schedule is used up it waits for an offer with no time limit. The sleep is
/// injected so a test runs without waiting.
@MainActor
final class LateValue<Value> {
    private let sleep: (Duration) async -> Void
    /// The latest known value of this process, from an offer or from a timed read.
    private(set) var latest: Value?
    private var wake: AsyncStream<Void>.Continuation?

    init(sleep: @escaping (Duration) async -> Void = { try? await Task.sleep(for: $0) }) {
        self.sleep = sleep
    }

    /// Keeps the value and wakes a running wait at once.
    func offer(_ value: Value) {
        latest = value
        wake?.yield()
    }

    /// The first value from: a value already known, a read after each delay (the next delay starts
    /// after the previous read returned), or a later offer. nil only when the task is cancelled.
    /// One wait at a time.
    func wait(schedule: [Duration], read: @escaping () async -> Value?) async -> Value? {
        if let latest { return latest }
        let (ticks, continuation) = AsyncStream<Void>.makeStream()
        wake = continuation
        let timer = Task { @MainActor [weak self] in
            for delay in schedule {
                await self?.sleep(delay)
                if Task.isCancelled { return }
                let value = await read()
                if Task.isCancelled { return }
                guard let self else { return }
                if let value {
                    if self.latest == nil { self.latest = value }
                    continuation.yield()
                    return
                }
            }
        }
        defer {
            timer.cancel()
            continuation.finish()
            wake = nil
        }
        for await _ in ticks {
            if let latest { return latest }
        }
        return nil
    }
}
