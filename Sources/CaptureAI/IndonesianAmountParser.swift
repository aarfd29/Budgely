import Foundation
import CoreContracts

/// Exact monetary extraction result returned by `IndonesianAmountParser`.
public struct ParsedAmount: Sendable, Equatable, Hashable {
    public let amountMinor: Int64
    public let currency: Currency
    public let matchedText: String
    public let isNegative: Bool

    public init(amountMinor: Int64, currency: Currency, matchedText: String, isNegative: Bool = false) {
        self.amountMinor = amountMinor
        self.currency = currency
        self.matchedText = matchedText
        self.isNegative = isNegative
    }

    /// Converts this parsed amount into `Money` (signed when negative).
    public func toMoney() throws -> Money {
        if isNegative {
            guard amountMinor != Int64.min else {
                throw CaptureError.arithmeticOverflow
            }
            return Money(amountMinor: -amountMinor, currency: currency)
        }
        return Money(amountMinor: amountMinor, currency: currency)
    }
}

/// Exact fixed-point parser for Indonesian & international monetary expressions.
///
/// Uses strictly `Int64` and `Decimal` arithmetic — **never `Double` or `Float`**.
/// Handles:
/// - Indonesian shorthand: `35rb`, `35k`, `250 ribu`, `1,5jt`, `1.5 juta`, `8jt`, `2 miliar`
/// - Formatted IDR: `Rp 125.000,00`, `Rp125.000`, `IDR 2.450.000` (exponent `0`)
/// - Foreign currency: `USD 12.50`, `$12.50`, `SGD 25.00`, `S$25.00`, `EUR 19.90`, `MYR 45.00`, `JPY 1500`
public enum IndonesianAmountParser: Sendable {
    private static let amountCandidateRegex = SendableRegex(
        #"(?i)(?:([(\-+])\s*)?(?:(Rp\.?|IDR|US\$|USD|S\$|SGD|EUR|€|JPY|¥|MYR|RM|\$)\s*)?(\d{1,3}(?:[.,]\d{3})+|\d+(?:[.,]\d{1,4})?)(\s*(?:rb|ribu|jt|juta|miliar|milyar|k)\b)?(?:\s*\))?"#
    )

    private static let currencyPrefixedSingleMRegex = SendableRegex(
        #"(?i)(?:([(\-+])\s*)?(Rp\.?|IDR|US\$|USD|S\$|SGD|EUR|€|JPY|¥|MYR|RM|\$)\s*(\d+(?:[.,]\d{1,4})?)\s*(m|b|bn)\b"#
    )

    /// Parses a standalone monetary string (e.g., `"Rp 125.000,00"`, `"1,5jt"`, `"$12.50"`).
    public static func parse(
        _ input: String,
        defaultCurrency: Currency = .idr,
        allowNegative: Bool = false
    ) throws -> ParsedAmount {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw CaptureError.emptyInput
        }
        let parsed = try extractFirstAmount(
            from: trimmed,
            defaultCurrency: defaultCurrency,
            allowNegative: allowNegative
        )
        // Guard against stray unmatched numeric/sign gibberish when parsing standalone strings
        if parsed.amountMinor == 0 && !allowNegative {
            throw CaptureError.invalidAmount
        }
        return parsed
    }

    /// Extracts the first valid monetary expression from a sentence or alert line.
    public static func extractFirstAmount(
        from input: String,
        defaultCurrency: Currency = .idr,
        allowNegative: Bool = false
    ) throws -> ParsedAmount {
        let matches = extractAllAmounts(from: input, defaultCurrency: defaultCurrency, allowNegative: allowNegative)
        if let first = matches.first {
            return first
        }
        // Surface overflow explicitly when a numeric token overflows Int64.
        if let overflowError = detectOverflowCandidate(in: input, defaultCurrency: defaultCurrency) {
            throw overflowError
        }
        throw CaptureError.unparseableAmount
    }

    /// Extracts all valid monetary expressions from text, preferring explicit currency/suffix matches.
    public static func extractAllAmounts(
        from input: String,
        defaultCurrency: Currency = .idr,
        allowNegative: Bool = false
    ) -> [ParsedAmount] {
        var results: [ParsedAmount] = []

        if let mRegex = currencyPrefixedSingleMRegex {
            for match in mRegex.matches(in: input) {
                if let parsed = try? parseSingleMMatch(match, in: input, allowNegative: allowNegative) {
                    results.append(parsed)
                }
            }
        }
        if !results.isEmpty {
            return results
        }

        guard let regex = amountCandidateRegex else { return [] }
        for match in regex.matches(in: input) {
            guard let fullRange = Range(match.range(at: 0), in: input),
                  let numberRange = Range(match.range(at: 3), in: input) else {
                continue
            }
            let matchedText = String(input[fullRange]).trimmingCharacters(in: .whitespaces)
            let numberText = String(input[numberRange])

            let currencyToken = Range(match.range(at: 2), in: input).map { String(input[$0]) }
            let suffixToken = Range(match.range(at: 4), in: input).map { String(input[$0]).trimmingCharacters(in: .whitespaces).lowercased() }
            let signToken = Range(match.range(at: 1), in: input).map { String(input[$0]) }

            // Skip bare trailing percent values like "11%"
            if fullRange.upperBound < input.endIndex && input[fullRange.upperBound] == "%" {
                continue
            }

            // Ensure suffix is not glued to a longer alphanumeric word (already checked by \b)
            let currency = resolveCurrency(token: currencyToken, fallback: defaultCurrency)
            let suffixPower = resolveSuffixPower(suffixToken)

            let isNegative = (signToken == "-") || (signToken == "(" && matchedText.hasSuffix(")"))
            if isNegative && !allowNegative {
                continue
            }

            guard let minor = try? convertToMinorUnits(
                numberText: numberText,
                currency: currency,
                suffixPower: suffixPower
            ) else {
                continue
            }

            if minor == 0 && !allowNegative {
                continue
            }

            results.append(
                ParsedAmount(
                    amountMinor: minor,
                    currency: currency,
                    matchedText: matchedText,
                    isNegative: isNegative
                )
            )
        }

        return results
    }

    /// Parses a numeric string with explicit decimal & grouping separators (used by CSV statements).
    public static func parseFormattedNumber(
        _ raw: String,
        currency: Currency,
        decimalSeparator: String,
        groupingSeparator: String
    ) throws -> (amountMinor: Int64, isNegative: Bool) {
        var cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else {
            throw CaptureError.emptyInput
        }

        var isNegative = false
        if cleaned.hasPrefix("(") && cleaned.hasSuffix(")") {
            isNegative = true
            cleaned.removeFirst()
            cleaned.removeLast()
        }
        cleaned = cleaned.trimmingCharacters(in: .whitespaces)

        if cleaned.hasPrefix("-") {
            isNegative = true
            cleaned.removeFirst()
        } else if cleaned.hasPrefix("+") {
            cleaned.removeFirst()
        }

        // Strip common currency prefixes and DB/CR markers
        let upper = cleaned.uppercased()
        for prefix in ["RP.", "RP", "IDR", "US$", "USD", "S$", "SGD", "EUR", "€", "JPY", "¥", "MYR", "RM", "$"] {
            if upper.hasPrefix(prefix) {
                cleaned = String(cleaned.dropFirst(prefix.count))
                break
            }
        }
        cleaned = cleaned.trimmingCharacters(in: .whitespaces)

        if cleaned.uppercased().hasSuffix("DB") || cleaned.uppercased().hasSuffix("DR") {
            isNegative = true
            cleaned = String(cleaned.dropLast(2))
        } else if cleaned.uppercased().hasSuffix("CR") {
            cleaned = String(cleaned.dropLast(2))
        }
        cleaned = cleaned.trimmingCharacters(in: .whitespaces)

        if !groupingSeparator.isEmpty {
            cleaned = cleaned.replacingOccurrences(of: groupingSeparator, with: "")
        }
        let intPart: String
        let fracPart: String
        if !decimalSeparator.isEmpty, let sepRange = cleaned.range(of: decimalSeparator) {
            intPart = String(cleaned[..<sepRange.lowerBound])
            fracPart = String(cleaned[sepRange.upperBound...])
        } else {
            intPart = cleaned
            fracPart = ""
        }

        let digitsInt = intPart.filter { $0.isASCII && $0.isNumber }
        let digitsFrac = fracPart.filter { $0.isASCII && $0.isNumber }
        guard !digitsInt.isEmpty || !digitsFrac.isEmpty else {
            throw CaptureError.unparseableAmount
        }

        let minor = try scaleToMinorUnits(
            integerDigits: digitsInt.isEmpty ? "0" : digitsInt,
            fractionalDigits: digitsFrac,
            targetScale: currency.exponent
        )
        return (minor, isNegative)
    }

    // MARK: - Overflow-Safe Arithmetic Helpers

    public static func checkedMultiply(_ lhs: Int64, _ rhs: Int64) throws -> Int64 {
        let (product, overflow) = lhs.multipliedReportingOverflow(by: rhs)
        guard !overflow else {
            throw CaptureError.arithmeticOverflow
        }
        return product
    }

    public static func checkedAdd(_ lhs: Int64, _ rhs: Int64) throws -> Int64 {
        let (sum, overflow) = lhs.addingReportingOverflow(rhs)
        guard !overflow else {
            throw CaptureError.arithmeticOverflow
        }
        return sum
    }

    public static func powerOfTen(_ exponent: Int) throws -> Int64 {
        guard exponent >= 0 else {
            throw CaptureError.invalidAmount
        }
        var result: Int64 = 1
        for _ in 0..<exponent {
            result = try checkedMultiply(result, 10)
        }
        return result
    }

    // MARK: - Internal Helpers

    private static func parseSingleMMatch(
        _ match: NSTextCheckingResult,
        in input: String,
        allowNegative: Bool
    ) throws -> ParsedAmount {
        guard let fullRange = Range(match.range(at: 0), in: input),
              let currencyRange = Range(match.range(at: 2), in: input),
              let numberRange = Range(match.range(at: 3), in: input),
              let suffixRange = Range(match.range(at: 4), in: input) else {
            throw CaptureError.unparseableAmount
        }
        let signToken = Range(match.range(at: 1), in: input).map { String(input[$0]) }
        let isNegative = signToken == "-"
        if isNegative && !allowNegative {
            throw CaptureError.invalidAmount
        }
        let currency = resolveCurrency(token: String(input[currencyRange]), fallback: .idr)
        let suffix = String(input[suffixRange]).lowercased()
        let suffixPower = (suffix == "b" || suffix == "bn") ? 9 : 6
        let minor = try convertToMinorUnits(
            numberText: String(input[numberRange]),
            currency: currency,
            suffixPower: suffixPower
        )
        return ParsedAmount(
            amountMinor: minor,
            currency: currency,
            matchedText: String(input[fullRange]).trimmingCharacters(in: .whitespaces),
            isNegative: isNegative
        )
    }

    private static func detectOverflowCandidate(in input: String, defaultCurrency: Currency) -> CaptureError? {
        guard let regex = SendableRegex(#"(?i)(?:Rp\.?|IDR|\$|USD)?\s*(\d+(?:[.,]\d+)?)\s*(rb|ribu|jt|juta|miliar|milyar|k)?\b"#) else {
            return nil
        }
        for match in regex.matches(in: input) {
            guard let numRange = Range(match.range(at: 1), in: input) else { continue }
            let numText = String(input[numRange])
            let suffix = Range(match.range(at: 2), in: input).map { String(input[$0]).lowercased() }
            do {
                _ = try convertToMinorUnits(
                    numberText: numText,
                    currency: defaultCurrency,
                    suffixPower: resolveSuffixPower(suffix)
                )
            } catch CaptureError.arithmeticOverflow {
                return .arithmeticOverflow
            } catch {
                continue
            }
        }
        return nil
    }

    private static func resolveCurrency(token: String?, fallback: Currency) -> Currency {
        guard let token else { return fallback }
        let normalized = token.trimmingCharacters(in: .whitespaces).uppercased()
        switch normalized {
        case "RP", "RP.", "IDR":
            return .idr
        case "USD", "US$", "$":
            return .usd
        case "SGD", "S$":
            return .sgd
        case "EUR", "€":
            return .eur
        case "JPY", "¥":
            return .jpy
        case "MYR", "RM":
            return .myr
        default:
            return fallback
        }
    }

    private static func resolveSuffixPower(_ suffix: String?) -> Int {
        guard let suffix else { return 0 }
        switch suffix.lowercased() {
        case "rb", "ribu", "k":
            return 3
        case "jt", "juta":
            return 6
        case "miliar", "milyar":
            return 9
        default:
            return 0
        }
    }

    private static func convertToMinorUnits(
        numberText: String,
        currency: Currency,
        suffixPower: Int
    ) throws -> Int64 {
        let (intDigits, fracDigits) = splitIntegerAndFraction(
            numberText: numberText,
            currency: currency,
            hasSuffix: suffixPower > 0
        )
        let (totalScale, scaleOverflow) = suffixPower.addingReportingOverflow(currency.exponent)
        guard !scaleOverflow else {
            throw CaptureError.arithmeticOverflow
        }
        return try scaleToMinorUnits(
            integerDigits: intDigits,
            fractionalDigits: fracDigits,
            targetScale: totalScale
        )
    }

    private static func splitIntegerAndFraction(
        numberText: String,
        currency: Currency,
        hasSuffix: Bool
    ) -> (integerDigits: String, fractionalDigits: String) {
        let lastDot = numberText.lastIndex(of: ".")
        let lastComma = numberText.lastIndex(of: ",")

        if let dot = lastDot, let comma = lastComma {
            // Last separator is the decimal separator; the other is grouping.
            let decSep: Character = dot > comma ? "." : ","
            let grpSep: Character = dot > comma ? "," : "."
            let stripped = numberText.filter { $0 != grpSep }
            if let sepIdx = stripped.lastIndex(of: decSep) {
                let intPart = stripped[..<sepIdx].filter { $0.isASCII && $0.isNumber }
                let fracPart = stripped[stripped.index(after: sepIdx)...].filter { $0.isASCII && $0.isNumber }
                return (intPart.isEmpty ? "0" : intPart, fracPart)
            }
            return (stripped.filter { $0.isASCII && $0.isNumber }, "")
        }

        if lastComma != nil {
            let parts = numberText.split(separator: ",", omittingEmptySubsequences: false)
            if parts.count > 2 {
                // Multiple commas -> grouping separators (e.g., "1,250,000")
                return (parts.joined(), "")
            }
            let rhs = String(parts[1])
            if hasSuffix {
                // "1,5jt", "2,25rb" -> comma is decimal separator
                return (String(parts[0]), rhs)
            }
            if rhs.count == 3 && (parts[0].count <= 3) {
                // "125,000" -> thousands grouping
                return (parts.joined(), "")
            }
            // "125000,00" or "12,50" -> decimal separator
            return (String(parts[0]), rhs)
        }

        if lastDot != nil {
            let parts = numberText.split(separator: ".", omittingEmptySubsequences: false)
            if parts.count > 2 {
                // Multiple dots -> grouping separators (e.g., "2.450.000")
                return (parts.joined(), "")
            }
            let rhs = String(parts[1])
            if hasSuffix {
                // "1.5jt" / "1.5 juta" -> decimal; "1.500rb" -> grouping
                if rhs.count == 3 && parts[0].count <= 3 {
                    return (parts.joined(), "")
                }
                return (String(parts[0]), rhs)
            }
            if currency.exponent == 0 && rhs.count == 3 && parts[0].count <= 3 {
                // "Rp 125.000" -> thousands grouping
                return (parts.joined(), "")
            }
            if currency.exponent > 0 && rhs.count <= 2 {
                // "$12.50" or "USD 12.5" -> decimal
                return (String(parts[0]), rhs)
            }
            if rhs.count == 3 && parts[0].count <= 3 {
                return (parts.joined(), "")
            }
            return (String(parts[0]), rhs)
        }

        return (numberText.filter { $0.isASCII && $0.isNumber }, "")
    }

    private static func scaleToMinorUnits(
        integerDigits: String,
        fractionalDigits: String,
        targetScale: Int
    ) throws -> Int64 {
        let trimmedInt = integerDigits.drop(while: { $0 == "0" })
        let safeIntString = trimmedInt.isEmpty ? "0" : String(trimmedInt)

        guard let intValue = Int64(safeIntString) else {
            throw CaptureError.arithmeticOverflow
        }

        if targetScale == 0 {
            if let firstFrac = fractionalDigits.first, let d = firstFrac.wholeNumberValue, d >= 5 {
                return try checkedAdd(intValue, 1)
            }
            return intValue
        }

        let multiplier = try powerOfTen(targetScale)
        let scaledInt = try checkedMultiply(intValue, multiplier)

        // Take up to `targetScale` fractional digits, right-padded with zeros.
        let fracChars = Array(fractionalDigits)
        var fracValue: Int64 = 0
        for idx in 0..<targetScale {
            let digit: Int64 = idx < fracChars.count ? Int64(fracChars[idx].wholeNumberValue ?? 0) : 0
            fracValue = try checkedMultiply(fracValue, 10)
            fracValue = try checkedAdd(fracValue, digit)
        }

        var result = try checkedAdd(scaledInt, fracValue)

        // Half-away-from-zero rounding if extra fractional digits exceed targetScale.
        if fracChars.count > targetScale, let nextDigit = fracChars[targetScale].wholeNumberValue, nextDigit >= 5 {
            result = try checkedAdd(result, 1)
        }

        return result
    }
}
