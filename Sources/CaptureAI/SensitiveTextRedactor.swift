import Foundation

/// Immutable `Sendable` wrapper around `NSRegularExpression` for Swift 6 strict concurrency.
/// `NSRegularExpression` is documented as thread-safe for concurrent matching operations.
internal final class SendableRegex: @unchecked Sendable {
    let regex: NSRegularExpression

    init?(_ pattern: String, options: NSRegularExpression.Options = []) {
        guard let compiled = try? NSRegularExpression(pattern: pattern, options: options) else {
            return nil
        }
        self.regex = compiled
    }

    func matches(in string: String) -> [NSTextCheckingResult] {
        let range = NSRange(string.startIndex..<string.endIndex, in: string)
        return regex.matches(in: string, options: [], range: range)
    }

    func firstMatch(in string: String) -> NSTextCheckingResult? {
        let range = NSRange(string.startIndex..<string.endIndex, in: string)
        return regex.firstMatch(in: string, options: [], range: range)
    }
}

/// Redacts payment credentials and sensitive identifiers before persistence or logging.
///
/// Always run `SensitiveTextRedactor.redact(_:)` on raw OCR text, SMS/email alerts,
/// voice transcripts, chat messages, and imported statement memos before populating
/// `CapturedTransactionDraft.redactedSnippet` or emitting diagnostic logs.
public enum SensitiveTextRedactor: Sendable {
    /// Masks CVV/CVC/OTP/PIN/security verification tokens with `[REDACTED]`.
    private static let secretTokenRegexes: [SendableRegex] = [
        // e.g., "CVV 123", "CVC: 456", "kode CVV = 7890", "CVV2-123"
        SendableRegex(
            #"(?i)\b((?:kode\s+)?(?:cvv2?|cvc2?|cid|kode\s+keamanan|security\s+code))(\s*[:=\-]?\s*(?:is|adalah|anda|kamu)?\s*[:=\-]?\s*)(\d{3,6})\b"#
        ),
        // e.g., "OTP 123456", "kode OTP 654321", "kode verifikasi: 123456", "verification code 482910"
        SendableRegex(
            #"(?i)\b((?:kode\s+)?(?:otp|verifikasi|verification\s+code|passcode|token\s+otp))(\s*(?:anda|kamu|is|adalah)?\s*[:=\-]?\s*)(\d{4,10})\b"#
        ),
        // e.g., "PIN 1234", "PIN: 123456", "kode PIN 1234"
        SendableRegex(
            #"(?i)\b((?:kode\s+)?pin(?:\s+atm|\s+transaksi|\s+kartu)?)(\s*(?:anda|kamu|is|adalah)?\s*[:=\-]?\s*)(\d{4,8})\b"#
        ),
        // Reverse order: "123456 adalah kode OTP anda", "123456 is your OTP"
        SendableRegex(
            #"(?i)\b(\d{4,8})(\s+(?:adalah|is)\s+(?:kode\s+|your\s+)?(?:otp|pin|verifikasi|verification\s+code|cvv|cvc)\b)"#
        ),
    ].compactMap { $0 }

    /// Matches 13–19 digit card/PAN sequences (contiguous, space-separated, or hyphen-separated).
    private static let panCandidateRegex = SendableRegex(
        #"(?<![\d.\-,])(?:\d[ \-]?){12,18}\d(?![\d.])"#
    )

    /// Matches remaining contiguous digit runs of 9 or more digits (bank accounts / virtual accounts).
    private static let longAccountNumberRegex = SendableRegex(
        #"(?<!\d)\d{9,}(?!\d)"#
    )

    /// Redacts card PANs, >8-digit account/VA numbers, and CVV/CVC/OTP/PIN tokens.
    public static func redact(_ input: String) -> String {
        guard !input.isEmpty else { return input }

        var output = input

        // 1. Strip secret verification tokens first so OTP/PIN/CVV digits never leak last-4.
        for (index, regex) in secretTokenRegexes.enumerated() {
            let matches = regex.matches(in: output)
            for match in matches.reversed() {
                guard let fullRange = Range(match.range(at: 0), in: output) else { continue }
                if index == 3 {
                    // Reverse phrasing: "<digits> adalah kode OTP" -> "[REDACTED] adalah kode OTP"
                    guard let suffixRange = Range(match.range(at: 2), in: output) else { continue }
                    output.replaceSubrange(fullRange, with: "[REDACTED]\(output[suffixRange])")
                } else {
                    guard let labelRange = Range(match.range(at: 1), in: output) else { continue }
                    let label = String(output[labelRange])
                    output.replaceSubrange(fullRange, with: "\(label) [REDACTED]")
                }
            }
        }

        // 2. Mask 13–19 digit card/PAN sequences (contiguous, spaced, or hyphenated) to ****1234.
        if let regex = panCandidateRegex {
            let matches = regex.matches(in: output)
            for match in matches.reversed() {
                guard let range = Range(match.range(at: 0), in: output) else { continue }
                let candidate = String(output[range])
                // Exclude date-like strings such as "2026-12-29 10-30-00"
                let digits = candidate.filter { $0.isASCII && $0.isNumber }
                guard (13...19).contains(digits.count) else { continue }
                if isLikelyFormattedTimestamp(candidate) { continue }
                let last4 = String(digits.suffix(4))
                output.replaceSubrange(range, with: "****\(last4)")
            }
        }

        // 3. Mask remaining contiguous >8-digit account/virtual-account numbers to ****1234.
        if let regex = longAccountNumberRegex {
            let matches = regex.matches(in: output)
            for match in matches.reversed() {
                guard let range = Range(match.range(at: 0), in: output) else { continue }
                let digits = String(output[range])
                guard digits.count > 8 else { continue }
                let last4 = String(digits.suffix(4))
                output.replaceSubrange(range, with: "****\(last4)")
            }
        }

        return output
    }

    /// Masks a standalone account or card identifier to preserve at most the final 4 digits.
    public static func maskAccountIdentifier(_ identifier: String) -> String {
        let trimmed = identifier.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }

        let digits = trimmed.filter { $0.isASCII && $0.isNumber }
        guard digits.count > 4 else {
            return trimmed
        }
        let last4 = String(digits.suffix(4))
        return "****\(last4)"
    }

    private static func isLikelyFormattedTimestamp(_ candidate: String) -> Bool {
        // Patterns like "2026-12-29 10-30-00" have 4-2-2 hyphen/space grouping starting with 19/20.
        let parts = candidate.split(whereSeparator: { $0 == "-" || $0 == " " })
        guard parts.count >= 4,
              parts[0].count == 4,
              parts[1].count == 2,
              parts[2].count == 2,
              let year = Int(parts[0]),
              (1970...2100).contains(year),
              let month = Int(parts[1]),
              (1...12).contains(month),
              let day = Int(parts[2]),
              (1...31).contains(day) else {
            return false
        }
        return true
    }
}
