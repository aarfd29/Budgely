import Foundation
import CoreContracts

/// Pure-`Foundation`, exact integer minor-unit currency formatter for Budgely.
///
/// Guarantees zero floating-point arithmetic, overflow-safe handling of `Int64.min` via
/// unsigned `UInt64` magnitude, locale-aware grouping (`id-ID` primary, `en-US` secondary),
/// privacy balance masking, and natural VoiceOver descriptions.
public enum BudgelyMoneyFormatter {
    private static let maskBulletsSix = "\u{2022}\u{2022}\u{2022}\u{2022}\u{2022}\u{2022}"
    private static let maskBulletsSeven = "\u{2022}\u{2022}\u{2022}\u{2022}\u{2022}\u{2022}\u{2022}"

    /// Formats a `Money` value using exact minor-unit integer digits.
    ///
    /// Examples:
    /// - `.idID`: `"Rp 2.450.000"`, `"-Rp 45.000"`, `"+Rp 12.500.000"`
    /// - `.enUS`: `"IDR 2,450,000"`, `"$12.50"`
    public static func format(
        _ money: Money,
        locale: BudgelyLocaleMode = .idID,
        showSign: Bool = false
    ) -> String {
        format(
            amountMinor: money.amountMinor,
            currency: money.currency,
            locale: locale,
            showSign: showSign
        )
    }

    /// Formats raw `(amountMinor, currency)` minor units using exact integer digits.
    ///
    /// Safely formats `Int64.min` without signed negation overflow.
    public static func format(
        amountMinor: Int64,
        currency: Currency,
        locale: BudgelyLocaleMode = .idID,
        showSign: Bool = false
    ) -> String {
        let isNegative = amountMinor < 0
        let magnitude = unsignedMagnitude(of: amountMinor)
        let (wholePart, fractionalPart) = splitUnits(magnitude: magnitude, exponent: currency.exponent)

        let groupingSeparator: Character = locale == .idID ? "." : ","
        let decimalSeparator = locale == .idID ? "," : "."

        let groupedWhole = groupDigits(String(wholePart), separator: groupingSeparator)
        let numberPart = formatNumberPart(
            groupedWhole: groupedWhole,
            fractionalPart: fractionalPart,
            exponent: currency.exponent,
            decimalSeparator: decimalSeparator
        )

        let signPrefix: String
        if isNegative {
            signPrefix = "-"
        } else if showSign && amountMinor > 0 {
            signPrefix = "+"
        } else {
            signPrefix = ""
        }

        let currencyPrefix = displayPrefix(for: currency, locale: locale)
        return "\(signPrefix)\(currencyPrefix)\(numberPart)"
    }

    /// Returns a privacy-masked balance string that hides both exact digits and balance length.
    ///
    /// Examples:
    /// - `(.idr, .idID)` -> `"Rp •••••••"`
    /// - `(.usd, .enUS)` -> `"USD ••••••"`
    public static func maskedAmount(
        for currency: Currency,
        locale: BudgelyLocaleMode = .idID
    ) -> String {
        switch locale {
        case .idID:
            if currency.code == "IDR" {
                return "\(currency.symbol) \(maskBulletsSeven)"
            }
            return "\(currency.symbol) \(maskBulletsSix)"
        case .enUS:
            return "\(currency.code) \(maskBulletsSix)"
        }
    }

    /// Formats a `Money` value with optional privacy masking applied.
    public static func displayString(
        for money: Money,
        locale: BudgelyLocaleMode = .idID,
        isHidden: Bool,
        showSign: Bool = false
    ) -> String {
        if isHidden {
            return maskedAmount(for: money.currency, locale: locale)
        }
        return format(money, locale: locale, showSign: showSign)
    }

    /// Builds a natural, locale-appropriate VoiceOver description for a monetary value.
    ///
    /// When `isHidden` is `true`, returns `"Saldo disembunyikan"` (`id-ID`) or
    /// `"Balance hidden"` (`en-US`) so sensitive balances are never read aloud.
    public static func voiceOverDescription(
        for money: Money,
        locale: BudgelyLocaleMode = .idID,
        isHidden: Bool = false,
        showSign: Bool = false
    ) -> String {
        voiceOverDescription(
            amountMinor: money.amountMinor,
            currency: money.currency,
            locale: locale,
            isHidden: isHidden,
            showSign: showSign
        )
    }

    /// Builds a natural, locale-appropriate VoiceOver description from raw minor units.
    public static func voiceOverDescription(
        amountMinor: Int64,
        currency: Currency,
        locale: BudgelyLocaleMode = .idID,
        isHidden: Bool = false,
        showSign: Bool = false
    ) -> String {
        if isHidden {
            return locale == .idID ? "Saldo disembunyikan" : "Balance hidden"
        }

        let isNegative = amountMinor < 0
        let magnitude = unsignedMagnitude(of: amountMinor)
        let (wholePart, fractionalPart) = splitUnits(magnitude: magnitude, exponent: currency.exponent)

        let groupingSeparator: Character = locale == .idID ? "." : ","
        let groupedWhole = groupDigits(String(wholePart), separator: groupingSeparator)

        let spokenNumber: String
        if currency.exponent > 0 && fractionalPart > 0 {
            let paddedFraction = padFraction(fractionalPart, exponent: currency.exponent)
            if locale == .idID {
                spokenNumber = "\(groupedWhole) koma \(paddedFraction)"
            } else {
                spokenNumber = "\(groupedWhole).\(paddedFraction)"
            }
        } else {
            spokenNumber = groupedWhole
        }

        let signWord: String
        if isNegative {
            signWord = "minus "
        } else if showSign && amountMinor > 0 {
            signWord = "plus "
        } else {
            signWord = ""
        }

        let isSingularUnit = wholePart == 1 && fractionalPart == 0
        let currencyName = spokenCurrencyName(
            for: currency,
            locale: locale,
            isSingular: isSingularUnit
        )

        return "\(signWord)\(spokenNumber) \(currencyName)"
    }

    /// Parses a user-entered monetary string into exact signed `Int64` minor units without floating-point math.
    ///
    /// - Exponent `0` (`IDR`, `JPY`): strips currency prefixes/grouping separators (`.`, `,`, spaces)
    ///   and strips trailing zero decimal suffixes (e.g., `"Rp 125.000"` → `125_000`, `"125.000,00"` → `125_000`).
    /// - Exponent `> 0` (`USD`, `SGD`, `EUR`, etc.): recognizes single decimal separator (`.` or `,` with
    ///   `1...currency.exponent` fractional digits), e.g., `"12.50"` / `"12,50"` → `1_250`,
    ///   `"$1,234.50"` → `123_450`, `"12.5"` → `1_250`, `"12"` → `1_200`.
    /// - Returns `nil` for empty, negative, malformed, or overflowing inputs.
    public static func parseMinorUnits(from input: String, currency: Currency) -> Int64? {
        var working = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !working.isEmpty, !working.hasPrefix("-") else {
            return nil
        }

        // Strip known currency codes/symbols from the start (longest first to handle "S$" before "$").
        let prefixes = [
            currency.code,
            currency.symbol,
            "IDR", "USD", "SGD", "EUR", "JPY", "MYR",
            "S$", "Rp", "RM", "$", "€", "¥",
        ]
        .sorted { $0.count > $1.count }

        var strippedPrefix = true
        while strippedPrefix {
            strippedPrefix = false
            let trimmed = working.trimmingCharacters(in: .whitespaces)
            for prefix in prefixes {
                if trimmed.count >= prefix.count,
                   trimmed.prefix(prefix.count).lowercased() == prefix.lowercased() {
                    working = String(trimmed.dropFirst(prefix.count))
                    strippedPrefix = true
                    break
                }
            }
        }

        // Remove spaces and underscores used as visual grouping.
        working = working.filter { !$0.isWhitespace && $0 != "_" }
        guard !working.isEmpty else {
            return nil
        }

        // Reject any non-ASCII-digit characters except '.' and ','.
        guard working.allSatisfy({ ($0 >= "0" && $0 <= "9") || $0 == "." || $0 == "," }) else {
            return nil
        }

        if currency.exponent == 0 {
            return parseZeroExponent(working)
        } else {
            return parsePositiveExponent(working, exponent: currency.exponent)
        }
    }

    // MARK: - Private Exact Integer Helpers

    private static func parseZeroExponent(_ value: String) -> Int64? {
        let lastDot = value.lastIndex(of: ".")
        let lastComma = value.lastIndex(of: ",")

        let wholeSection: Substring
        if let dot = lastDot, let comma = lastComma {
            let decimalIndex = max(dot, comma)
            let fractional = value[value.index(after: decimalIndex)...]
            guard fractional.allSatisfy({ $0 == "0" }) else {
                return nil
            }
            wholeSection = value[..<decimalIndex]
        } else if let sepIndex = lastDot ?? lastComma {
            let sepChar = value[sepIndex]
            let sepCount = value.filter { $0 == sepChar }.count
            if sepCount == 1 {
                let fractional = value[value.index(after: sepIndex)...]
                if (1...2).contains(fractional.count) && fractional.allSatisfy({ $0 == "0" }) {
                    wholeSection = value[..<sepIndex]
                } else {
                    wholeSection = value[...]
                }
            } else {
                wholeSection = value[...]
            }
        } else {
            wholeSection = value[...]
        }

        let digits = String(wholeSection.filter { $0 >= "0" && $0 <= "9" })
        guard !digits.isEmpty else {
            return nil
        }
        return Int64(digits)
    }

    private static func parsePositiveExponent(_ value: String, exponent: Int) -> Int64? {
        let lastDot = value.lastIndex(of: ".")
        let lastComma = value.lastIndex(of: ",")

        let wholeSection: Substring
        let fractionSection: Substring

        if let dot = lastDot, let comma = lastComma {
            let decimalIndex = max(dot, comma)
            wholeSection = value[..<decimalIndex]
            fractionSection = value[value.index(after: decimalIndex)...]
        } else if let sepIndex = lastDot ?? lastComma {
            let sepChar = value[sepIndex]
            let sepCount = value.filter { $0 == sepChar }.count
            if sepCount == 1 {
                let after = value[value.index(after: sepIndex)...]
                if (1...exponent).contains(after.count) {
                    wholeSection = value[..<sepIndex]
                    fractionSection = after
                } else if after.count == 3 {
                    wholeSection = value[...]
                    fractionSection = ""
                } else {
                    return nil
                }
            } else {
                wholeSection = value[...]
                fractionSection = ""
            }
        } else {
            wholeSection = value[...]
            fractionSection = ""
        }

        let wholeDigits = String(wholeSection.filter { $0 >= "0" && $0 <= "9" })
        let fracDigits = String(fractionSection)
        guard !wholeDigits.isEmpty,
              fracDigits.count <= exponent,
              fracDigits.allSatisfy({ $0 >= "0" && $0 <= "9" }) else {
            return nil
        }

        var scale: Int64 = 1
        for _ in 0..<exponent {
            let (next, overflow) = scale.multipliedReportingOverflow(by: 10)
            guard !overflow else { return nil }
            scale = next
        }

        guard let wholeInt = Int64(wholeDigits) else {
            return nil
        }

        let paddedFraction = fracDigits + String(repeating: "0", count: max(0, exponent - fracDigits.count))
        let fracInt: Int64
        if paddedFraction.isEmpty {
            fracInt = 0
        } else {
            guard let parsedFrac = Int64(paddedFraction) else {
                return nil
            }
            fracInt = parsedFrac
        }

        let (scaledWhole, mulOverflow) = wholeInt.multipliedReportingOverflow(by: scale)
        guard !mulOverflow else {
            return nil
        }
        let (totalMinor, addOverflow) = scaledWhole.addingReportingOverflow(fracInt)
        guard !addOverflow else {
            return nil
        }
        return totalMinor
    }

    private static func unsignedMagnitude(of value: Int64) -> UInt64 {
        if value < 0 {
            return 0 &- UInt64(bitPattern: value)
        }
        return UInt64(bitPattern: value)
    }

    private static func splitUnits(magnitude: UInt64, exponent: Int) -> (whole: UInt64, fraction: UInt64) {
        guard exponent > 0 else {
            return (magnitude, 0)
        }
        var divisor: UInt64 = 1
        for _ in 0..<exponent {
            let (next, overflow) = divisor.multipliedReportingOverflow(by: 10)
            guard !overflow else {
                return (0, magnitude)
            }
            divisor = next
        }
        return (magnitude / divisor, magnitude % divisor)
    }

    private static func padFraction(_ fractionalPart: UInt64, exponent: Int) -> String {
        let raw = String(fractionalPart)
        let paddingCount = max(0, exponent - raw.count)
        if paddingCount == 0 {
            return raw
        }
        return String(repeating: "0", count: paddingCount) + raw
    }

    private static func formatNumberPart(
        groupedWhole: String,
        fractionalPart: UInt64,
        exponent: Int,
        decimalSeparator: String
    ) -> String {
        guard exponent > 0 else {
            return groupedWhole
        }
        let paddedFraction = padFraction(fractionalPart, exponent: exponent)
        return "\(groupedWhole)\(decimalSeparator)\(paddedFraction)"
    }

    private static func displayPrefix(for currency: Currency, locale: BudgelyLocaleMode) -> String {
        switch locale {
        case .idID:
            return currency.code == "IDR" ? "\(currency.symbol) " : currency.symbol
        case .enUS:
            return currency.code == "IDR" ? "IDR " : currency.symbol
        }
    }

    private static func spokenCurrencyName(
        for currency: Currency,
        locale: BudgelyLocaleMode,
        isSingular: Bool
    ) -> String {
        switch locale {
        case .idID:
            switch currency.code {
            case "IDR": return "rupiah"
            case "USD": return "dolar AS"
            case "SGD": return "dolar Singapura"
            case "EUR": return "euro"
            case "JPY": return "yen Jepang"
            case "MYR": return "ringgit Malaysia"
            default: return currency.code
            }
        case .enUS:
            switch currency.code {
            case "IDR": return "rupiah"
            case "USD": return isSingular ? "US dollar" : "US dollars"
            case "SGD": return isSingular ? "Singapore dollar" : "Singapore dollars"
            case "EUR": return isSingular ? "euro" : "euros"
            case "JPY": return "Japanese yen"
            case "MYR": return "Malaysian ringgit"
            default: return currency.code
            }
        }
    }

    private static func groupDigits(_ digits: String, separator: Character) -> String {
        let chars = Array(digits)
        guard chars.count > 3 else {
            return digits
        }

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
