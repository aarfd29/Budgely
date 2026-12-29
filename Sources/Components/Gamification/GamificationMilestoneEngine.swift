import Foundation
import CoreContracts

/// Pure-`Foundation` evaluator for Budgely's gamification streaks, emergency fund milestones,
/// and goal completion celebrations with bounded confetti duration (`2.2s`).
public enum GamificationMilestoneEngine: Sendable {
    /// Maximum auto-stopping confetti burst duration in seconds (`2.2`).
    public static let maxConfettiDurationSeconds = Decimal(sign: .plus, exponent: -1, significand: 22)

    private static let streakThresholds: [(days: Int, kind: MilestoneKind, title: String)] = [
        (7, .streak7d, "7-Day Budget Streak"),
        (30, .streak30d, "30-Day Budget Streak"),
        (90, .streak90d, "90-Day Budget Streak"),
    ]

    private static let emergencyThresholds: [(ratio: Decimal, kind: MilestoneKind, title: String)] = [
        (Decimal(sign: .plus, exponent: -2, significand: 25), .emergency25, "25% Emergency Fund"),
        (Decimal(sign: .plus, exponent: -2, significand: 50), .emergency50, "50% Emergency Fund"),
        (Decimal(1), .emergency100, "100% Emergency Fund"),
    ]

    /// Evaluates all achieved milestone events from exact integer streak days,
    /// fixed-point `Decimal` emergency fund ratio, and goal completion status.
    public static func evaluate(
        streakDays: Int,
        emergencyFundRatio: Decimal,
        goalCompleted: Bool,
        achievedAt: Date = Date()
    ) -> [MilestoneEvent] {
        var events: [MilestoneEvent] = []

        for threshold in streakThresholds where streakDays >= threshold.days {
            events.append(
                MilestoneEvent(
                    id: UUIDv7.generate(),
                    kind: threshold.kind,
                    title: threshold.title,
                    achievedAt: achievedAt,
                    confettiDurationSeconds: maxConfettiDurationSeconds
                )
            )
        }

        if !emergencyFundRatio.isNaN {
            for threshold in emergencyThresholds where emergencyFundRatio >= threshold.ratio {
                events.append(
                    MilestoneEvent(
                        id: UUIDv7.generate(),
                        kind: threshold.kind,
                        title: threshold.title,
                        achievedAt: achievedAt,
                        confettiDurationSeconds: maxConfettiDurationSeconds
                    )
                )
            }
        }

        if goalCompleted {
            events.append(
                MilestoneEvent(
                    id: UUIDv7.generate(),
                    kind: .goalCompleted,
                    title: "Savings Goal Completed",
                    achievedAt: achievedAt,
                    confettiDurationSeconds: maxConfettiDurationSeconds
                )
            )
        }

        return events
    }

    /// Gates confetti playback strictly on accessibility Reduce Motion and Low Power Mode.
    public static func shouldPlayConfetti(reduceMotion: Bool, isLowPowerMode: Bool) -> Bool {
        !reduceMotion && !isLowPowerMode
    }
}
