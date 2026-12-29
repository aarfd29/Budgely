import Foundation

/// Bounded exponential backoff policy for retrying transient outbox synchronization failures.
public struct OutboxBackoffPolicy: Sendable, Equatable {
    public let baseDelaySeconds: Int
    public let maxDelaySeconds: Int
    public let maxAttempts: Int

    public init(
        baseDelaySeconds: Int = 2,
        maxDelaySeconds: Int = 300,
        maxAttempts: Int = 8
    ) {
        self.baseDelaySeconds = max(0, baseDelaySeconds)
        self.maxDelaySeconds = max(self.baseDelaySeconds, maxDelaySeconds)
        self.maxAttempts = max(1, maxAttempts)
    }

    /// Computes overflow-safe exponential backoff delay (`base * 2^(attempt-1)`), capped at `maxDelaySeconds`.
    /// With default settings: `2s, 4s, 8s, 16s, 32s, 64s, 128s, 256s, 300s...`.
    public func delaySeconds(forAttempt attempt: Int) -> Int {
        guard baseDelaySeconds > 0, maxDelaySeconds > 0 else {
            return 0
        }
        if attempt <= 1 {
            return min(baseDelaySeconds, maxDelaySeconds)
        }

        let shift = attempt - 1
        var delay = baseDelaySeconds
        for _ in 0..<shift {
            if delay >= maxDelaySeconds {
                return maxDelaySeconds
            }
            let (doubled, overflow) = delay.multipliedReportingOverflow(by: 2)
            if overflow || doubled >= maxDelaySeconds {
                return maxDelaySeconds
            }
            delay = doubled
        }
        return min(delay, maxDelaySeconds)
    }

    /// Returns the earliest timestamp when the next retry should be attempted.
    public func nextRetryDate(attempt: Int, from now: Date) -> Date {
        now.addingTimeInterval(TimeInterval(delaySeconds(forAttempt: attempt)))
    }

    /// Indicates whether an item that has reached `attempt` failures should be moved to dead-letter.
    public func shouldDeadLetter(attempt: Int) -> Bool {
        attempt >= maxAttempts
    }
}
