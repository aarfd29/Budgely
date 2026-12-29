import Foundation
import CoreContracts

/// Locked spring timing constants for Pillar 1 Number Ticker animations.
public enum NumberTickerSpring: Sendable {
    public static let response: Double = 0.45
    public static let dampingFraction: Double = 0.85
}

/// Roll direction for a Number Ticker transition between exact minor-unit values.
public enum NumberTickerDirection: String, Sendable, Equatable, Hashable, Codable, CaseIterable {
    case up
    case down
    case unchanged
}

/// Pure-`Foundation` transition model comparing exact `Int64` minor-unit values for rolling digits.
public struct NumberTickerModel: Sendable, Equatable {
    public let oldMinor: Int64
    public let newMinor: Int64
    public let direction: NumberTickerDirection
    public let countsDown: Bool

    public init(oldMinor: Int64, newMinor: Int64) {
        self.oldMinor = oldMinor
        self.newMinor = newMinor
        if newMinor < oldMinor {
            self.direction = .down
            self.countsDown = true
        } else if newMinor > oldMinor {
            self.direction = .up
            self.countsDown = false
        } else {
            self.direction = .unchanged
            self.countsDown = false
        }
    }

    /// Creates a transition model strictly between two `Money` values sharing the same currency.
    public static func transition(from oldMoney: Money, to newMoney: Money) throws -> NumberTickerModel {
        guard oldMoney.currency == newMoney.currency else {
            throw LedgerError.currencyMismatch(
                expected: oldMoney.currency.code,
                actual: newMoney.currency.code
            )
        }
        return NumberTickerModel(oldMinor: oldMoney.amountMinor, newMinor: newMoney.amountMinor)
    }

    /// Overflow-checked delta (`newMinor - oldMinor`), returning `nil` if `Int64` overflows.
    public func deltaMinorChecked() -> Int64? {
        let (diff, overflow) = newMinor.subtractingReportingOverflow(oldMinor)
        return overflow ? nil : diff
    }
}
