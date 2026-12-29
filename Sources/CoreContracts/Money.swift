import Foundation

/// Exact fixed-point monetary value stored as signed `Int64` minor units paired with a `Currency`.
///
/// Cross-currency arithmetic (`adding`, `subtracting`) and relational checks (`isLessThan`)
/// throw `LedgerError.currencyMismatch`. Conformance to `Comparable` orders deterministically
/// by `(currency.code, amountMinor)` so sorting heterogeneous lists never traps at runtime.
public struct Money: Sendable, Equatable, Hashable, Codable, Comparable {
    /// Signed integer quantity in the currency's smallest unit (e.g., `35000` for `Rp 35.000`, `1250` for `$12.50`).
    public let amountMinor: Int64
    /// Currency defining precision and display symbol.
    public let currency: Currency

    /// Creates a monetary value directly from minor units.
    public init(amountMinor: Int64, currency: Currency) {
        self.amountMinor = amountMinor
        self.currency = currency
    }

    /// Creates a monetary value from a `Decimal` major-unit amount without floating-point bridging.
    ///
    /// Scales by `10^currency.exponent`, rounds using `roundingMode`, verifies `Int64` bounds,
    /// and parses the exact integer representation into minor units.
    public init(
        decimal: Decimal,
        currency: Currency,
        roundingMode: NSDecimalNumber.RoundingMode = .plain
    ) throws {
        guard !decimal.isNaN else {
            throw LedgerError.invalidDecimalConversion
        }

        var input = decimal
        var scaled = Decimal()
        if currency.exponent == 0 {
            scaled = input
        } else {
            let calcError = NSDecimalMultiplyByPowerOf10(
                &scaled,
                &input,
                Int16(currency.exponent),
                roundingMode
            )
            switch calcError {
            case .noError, .lossOfPrecision, .underflow:
                break
            case .overflow:
                throw LedgerError.arithmeticOverflow
            case .divideByZero:
                throw LedgerError.invalidDecimalConversion
            @unknown default:
                throw LedgerError.invalidDecimalConversion
            }
        }

        guard !scaled.isNaN else {
            throw LedgerError.invalidDecimalConversion
        }

        var rounded = Decimal()
        NSDecimalRound(&rounded, &scaled, 0, roundingMode)

        guard !rounded.isNaN else {
            throw LedgerError.invalidDecimalConversion
        }

        let minInt64 = Decimal(Int64.min)
        let maxInt64 = Decimal(Int64.max)
        guard rounded >= minInt64 && rounded <= maxInt64 else {
            throw LedgerError.arithmeticOverflow
        }

        let rawString = NSDecimalString(&rounded, nil)
        let integerString: String
        if let dotIndex = rawString.firstIndex(of: ".") {
            let fractional = rawString[rawString.index(after: dotIndex)...]
            guard fractional.allSatisfy({ $0 == "0" }) else {
                throw LedgerError.invalidDecimalConversion
            }
            integerString = String(rawString[..<dotIndex])
        } else {
            integerString = rawString
        }

        guard let minor = Int64(integerString) else {
            throw LedgerError.arithmeticOverflow
        }

        self.amountMinor = minor
        self.currency = currency
    }

    /// Returns a zero-value `Money` instance for the given currency.
    public static func zero(_ currency: Currency) -> Money {
        Money(amountMinor: 0, currency: currency)
    }

    /// Exact major-unit `Decimal` representation computed by scaling minor units by `10^(-currency.exponent)`.
    public var decimalValue: Decimal {
        var base = Decimal(amountMinor)
        if currency.exponent == 0 {
            return base
        }
        var result = Decimal()
        _ = NSDecimalMultiplyByPowerOf10(&result, &base, Int16(-currency.exponent), .plain)
        return result
    }

    /// Adds two monetary values of the same currency with overflow checking.
    public func adding(_ other: Money) throws -> Money {
        try requireSameCurrency(as: other)
        let (sum, overflow) = amountMinor.addingReportingOverflow(other.amountMinor)
        guard !overflow else {
            throw LedgerError.arithmeticOverflow
        }
        return Money(amountMinor: sum, currency: currency)
    }

    /// Subtracts `other` from `self` within the same currency with overflow checking.
    public func subtracting(_ other: Money) throws -> Money {
        try requireSameCurrency(as: other)
        let (difference, overflow) = amountMinor.subtractingReportingOverflow(other.amountMinor)
        guard !overflow else {
            throw LedgerError.arithmeticOverflow
        }
        return Money(amountMinor: difference, currency: currency)
    }

    /// Returns the arithmetic negation of this amount, throwing on `Int64.min` overflow.
    public func negated() throws -> Money {
        guard amountMinor != Int64.min else {
            throw LedgerError.arithmeticOverflow
        }
        return Money(amountMinor: -amountMinor, currency: currency)
    }

    /// Returns the non-negative magnitude of this amount, throwing on `Int64.min` overflow.
    public func abs() throws -> Money {
        if amountMinor >= 0 {
            return self
        }
        guard amountMinor != Int64.min else {
            throw LedgerError.arithmeticOverflow
        }
        return Money(amountMinor: -amountMinor, currency: currency)
    }

    /// Splits this amount into `count` shares using exact integer division and deterministic
    /// remainder distribution across the leading shares so the sum always equals `amountMinor`.
    ///
    /// For negative values, the leading shares absorb `-1` minor unit each so conservation holds.
    public func splitEqually(into count: Int) throws -> [Money] {
        guard let divisor = Int64(exactly: count), divisor > 0 else {
            throw LedgerError.invalidSplitCount(count)
        }

        let (base, remainder) = amountMinor.quotientAndRemainder(dividingBy: divisor)
        let step: Int64 = remainder < 0 ? -1 : 1
        let extraCount = Int(remainder < 0 ? -remainder : remainder)

        var shares: [Money] = []
        shares.reserveCapacity(count)
        for index in 0..<count {
            let shareMinor = index < extraCount ? base + step : base
            shares.append(Money(amountMinor: shareMinor, currency: currency))
        }
        return shares
    }

    /// Compares two monetary values strictly within the same currency.
    public func isLessThan(_ other: Money) throws -> Bool {
        try requireSameCurrency(as: other)
        return amountMinor < other.amountMinor
    }

    /// Deterministic ordering by `(currency.code, amountMinor)`.
    /// Prefer `isLessThan(_:)` for domain assertions requiring identical currencies.
    public static func < (lhs: Money, rhs: Money) -> Bool {
        if lhs.currency.code != rhs.currency.code {
            return lhs.currency.code < rhs.currency.code
        }
        return lhs.amountMinor < rhs.amountMinor
    }

    /// Locale-independent, pure-`Foundation` formatted string (e.g., `"Rp 35.000"`, `"$12.50"`).
    ///
    /// Uses `"."` grouping (and `","` decimal) for `IDR`; `","` grouping (and `"."` decimal)
    /// for all other currencies.
    public var formattedPlain: String {
        let isNegative = amountMinor < 0
        let magnitude: UInt64 = isNegative
            ? (0 &- UInt64(bitPattern: amountMinor))
            : UInt64(bitPattern: amountMinor)

        var divisor: UInt64 = 1
        for _ in 0..<currency.exponent {
            divisor *= 10
        }

        let wholePart = magnitude / divisor
        let fractionalPart = magnitude % divisor

        let isIDR = currency.code == "IDR"
        let groupingSeparator: Character = isIDR ? "." : ","
        let decimalSeparator = isIDR ? "," : "."

        let groupedWhole = Self.groupDigits(String(wholePart), separator: groupingSeparator)
        let numberString: String
        if currency.exponent > 0 {
            let rawFraction = String(fractionalPart)
            let paddingCount = max(0, currency.exponent - rawFraction.count)
            let paddedFraction = String(repeating: "0", count: paddingCount) + rawFraction
            numberString = "\(groupedWhole)\(decimalSeparator)\(paddedFraction)"
        } else {
            numberString = groupedWhole
        }

        let signPrefix = isNegative ? "-" : ""
        let symbolPrefix = isIDR ? "\(currency.symbol) " : currency.symbol
        return "\(signPrefix)\(symbolPrefix)\(numberString)"
    }

    private func requireSameCurrency(as other: Money) throws {
        guard currency == other.currency else {
            throw LedgerError.currencyMismatch(
                expected: currency.code,
                actual: other.currency.code
            )
        }
    }

    private static func groupDigits(_ digits: String, separator: Character) -> String {
        let chars = Array(digits)
        guard chars.count > 3 else { return digits }

        var result: [Character] = []
        result.reserveCapacity(chars.count + (chars.count - 1) / 3)
        for (offset, char) in chars.enumerated() {
            let remaining = chars.count - offset
            if offset > 0 && remaining % 3 == 0 {
                result.append(separator)
            }
            result.append(char)
        }
        return String(result)
    }
}
