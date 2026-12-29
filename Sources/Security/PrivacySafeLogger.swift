import Foundation

/// Pure-`Foundation` redactor stripping secrets, bearer tokens, JWTs, account numbers,
/// and currency amounts from diagnostic log messages before emission.
public enum PrivacyRedactor: Sendable {
    private static let bearerRegex = try? NSRegularExpression(
        pattern: #"(?i)\bBearer\s+[A-Za-z0-9\-._~+/]+=*"#
    )
    private static let jwtRegex = try? NSRegularExpression(
        pattern: #"\beyJ[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+\.[A-Za-z0-9_-]*"#
    )
    private static let amountRegex = try? NSRegularExpression(
        pattern: #"(?i)(?:Rp\.?\s*|IDR\s*|USD\s*|SGD\s*|EUR\s*|MYR\s*|GBP\s*|S\$|RM\s*|\$|€|¥|£)\d[\d.,]*(?:\s*(?:rb|ribu|jt|juta|k|m))?"#
    )
    private static let kvSecretRegex = try? NSRegularExpression(
        pattern: #"(?i)\b(apikey|refresh_token|access_token)\s*([:=])\s*[^\s&;,\"']+"#
    )
    private static let digitSequenceRegex = try? NSRegularExpression(
        pattern: #"\b(?:\d[ -]?){8,19}\b"#
    )

    /// Returns a redacted copy of `input` safe for diagnostic logging.
    public static func redact(_ input: String) -> String {
        var result = input

        if let bearerRegex {
            let range = NSRange(result.startIndex..., in: result)
            result = bearerRegex.stringByReplacingMatches(
                in: result,
                options: [],
                range: range,
                withTemplate: "Bearer [REDACTED]"
            )
        }

        if let kvSecretRegex {
            let range = NSRange(result.startIndex..., in: result)
            result = kvSecretRegex.stringByReplacingMatches(
                in: result,
                options: [],
                range: range,
                withTemplate: "$1$2[REDACTED]"
            )
        }

        if let jwtRegex {
            let range = NSRange(result.startIndex..., in: result)
            result = jwtRegex.stringByReplacingMatches(
                in: result,
                options: [],
                range: range,
                withTemplate: "[REDACTED_JWT]"
            )
        }

        if let amountRegex {
            let range = NSRange(result.startIndex..., in: result)
            result = amountRegex.stringByReplacingMatches(
                in: result,
                options: [],
                range: range,
                withTemplate: "[REDACTED_AMOUNT]"
            )
        }

        if let digitSequenceRegex {
            let nsString = result as NSString
            let fullRange = NSRange(location: 0, length: nsString.length)
            let matches = digitSequenceRegex.matches(in: result, options: [], range: fullRange)
            for match in matches.reversed() {
                let raw = nsString.substring(with: match.range)
                let digits = raw.filter(\.isNumber)
                guard digits.count >= 8 else { continue }
                let lastFour = String(digits.suffix(4))
                let replacement = "****\(lastFour)"
                if let swiftRange = Range(match.range, in: result) {
                    result.replaceSubrange(swiftRange, with: replacement)
                }
            }
        }

        return result
    }
}

#if canImport(OSLog)
import OSLog
#endif

/// Privacy-safe structured logger marking all sensitive detail payloads as `privacy: .private`
/// via `OSLog` on Apple platforms and avoiding plaintext stdout printing on Linux.
public struct PrivacySafeLogger: Sendable {
    public let subsystem: String
    public let category: String

    #if canImport(OSLog)
    private var osLogger: Logger {
        Logger(subsystem: subsystem, category: category)
    }
    #endif

    public init(subsystem: String = "com.budgely.app", category: String) {
        self.subsystem = subsystem
        self.category = category
    }

    public func info(event: String, detail: String = "") {
        let safeDetail = PrivacyRedactor.redact(detail)
        #if canImport(OSLog)
        if safeDetail.isEmpty {
            osLogger.info("\(event, privacy: .public)")
        } else {
            osLogger.info("\(event, privacy: .public): \(safeDetail, privacy: .private)")
        }
        #else
        _ = (event, safeDetail)
        #endif
    }

    public func error(event: String, detail: String = "") {
        let safeDetail = PrivacyRedactor.redact(detail)
        #if canImport(OSLog)
        if safeDetail.isEmpty {
            osLogger.error("\(event, privacy: .public)")
        } else {
            osLogger.error("\(event, privacy: .public): \(safeDetail, privacy: .private)")
        }
        #else
        _ = (event, safeDetail)
        #endif
    }
}
