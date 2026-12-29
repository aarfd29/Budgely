import Foundation
import CoreContracts

/// Supported display locales for shareable Split Bill summaries and repayment reminders.
public enum ShareLocale: String, Sendable, Equatable, Hashable, Codable, CaseIterable {
    case idID = "id-ID"
    case enUS = "en-US"
}

/// Pure-integer formatter producing clean, shareable WhatsApp / iOS Share Sheet summaries
/// and gentle Utang-Piutang repayment reminders with zero `Double`/`Float` arithmetic.
///
/// All user-supplied text fields are sanitized to prevent leaking card PAN, CVV, OTP, or
/// sensitive bank account numbers.
public enum SplitBillShareFormatter: Sendable {
    // MARK: - Money Formatting (Pure Integer, `Int64.min`-Safe)

    /// Formats `Money` cleanly in `id-ID` (`"Rp 33.334"`) or `en-US` (`"IDR 33,334"` / `"$12.50"`).
    public static func formatMoney(_ money: Money, locale: ShareLocale = .idID) -> String {
        formatMoney(amountMinor: money.amountMinor, currency: money.currency, locale: locale)
    }

    /// Formats an `Int64` minor-unit amount safely (including `Int64.min`) without floating-point math.
    public static func formatMoney(
        amountMinor: Int64,
        currency: Currency,
        locale: ShareLocale = .idID
    ) -> String {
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

        let groupingSeparator: Character
        let decimalSeparator: String
        let prefix: String

        switch locale {
        case .idID:
            groupingSeparator = "."
            decimalSeparator = ","
            prefix = currency.code == "IDR" ? "Rp " : "\(currency.symbol) "
        case .enUS:
            groupingSeparator = ","
            decimalSeparator = "."
            switch currency.code {
            case "IDR":
                prefix = "IDR "
            case "USD", "SGD", "EUR", "JPY":
                prefix = currency.symbol
            default:
                prefix = "\(currency.code) "
            }
        }

        let groupedWhole = groupDigits(String(wholePart), separator: groupingSeparator)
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
        return "\(signPrefix)\(prefix)\(numberString)"
    }

    // MARK: - Split Bill Summaries

    /// Formats a shareable WhatsApp / iOS Share Sheet summary for a `SplitBillGroupDTO`.
    public static func formatGroupSummary(
        _ group: SplitBillGroupDTO,
        locale: ShareLocale = .idID,
        includeSettled: Bool = true
    ) -> String {
        let safeTitle = sanitize(group.title, locale: locale)
        let safePayer = sanitize(group.payerDisplayName, locale: locale)
        let totalText = formatMoney(amountMinor: group.totalMinor, currency: group.currency, locale: locale)
        let outstandingText = formatMoney(amountMinor: group.outstandingMinor, currency: group.currency, locale: locale)

        var lines: [String] = []
        switch locale {
        case .idID:
            lines.append("Split Bill: \(safeTitle)")
            lines.append("Total: \(totalText) (dibayar \(safePayer))")
            if let dueDate = group.dueDate {
                lines.append("Jatuh tempo: \(formatDate(dueDate, locale: locale))")
            }
            lines.append("")
            lines.append("Rincian:")
        case .enUS:
            lines.append("Split Bill: \(safeTitle)")
            lines.append("Total: \(totalText) (paid by \(safePayer))")
            if let dueDate = group.dueDate {
                lines.append("Due date: \(formatDate(dueDate, locale: locale))")
            }
            lines.append("")
            lines.append("Breakdown:")
        }

        for participant in group.participants {
            if !includeSettled && participant.isSettled && !participant.isCurrentUser {
                continue
            }
            let safeName = sanitize(participant.displayName, locale: locale)
            let owedText = formatMoney(amountMinor: participant.owedMinor, currency: group.currency, locale: locale)

            switch locale {
            case .idID:
                if participant.isCurrentUser {
                    lines.append("- \(safeName) (Saya): \(owedText)")
                } else if participant.isSettled {
                    lines.append("- \(safeName): \(owedText) [Lunas]")
                } else {
                    let remText = formatMoney(
                        amountMinor: participant.remainingMinor,
                        currency: group.currency,
                        locale: locale
                    )
                    if participant.settledMinor > 0 {
                        lines.append("- \(safeName): \(owedText) (sisa \(remText))")
                    } else {
                        lines.append("- \(safeName): \(remText)")
                    }
                }
            case .enUS:
                if participant.isCurrentUser {
                    lines.append("- \(safeName) (Me): \(owedText)")
                } else if participant.isSettled {
                    lines.append("- \(safeName): \(owedText) [Settled]")
                } else {
                    let remText = formatMoney(
                        amountMinor: participant.remainingMinor,
                        currency: group.currency,
                        locale: locale
                    )
                    if participant.settledMinor > 0 {
                        lines.append("- \(safeName): \(owedText) (remaining \(remText))")
                    } else {
                        lines.append("- \(safeName): \(remText)")
                    }
                }
            }
        }

        lines.append("")
        switch locale {
        case .idID:
            if group.isSettled {
                lines.append("Status: Semua lunas!")
            } else {
                lines.append("Sisa belum lunas: \(outstandingText)")
            }
        case .enUS:
            if group.isSettled {
                lines.append("Status: All settled!")
            } else {
                lines.append("Remaining balance: \(outstandingText)")
            }
        }

        return lines.joined(separator: "\n")
    }

    // MARK: - Gentle Repayment Reminders

    /// Formats a polite reminder message for a single participant's remaining share in a split group.
    public static func formatPaymentReminder(
        for participant: SplitParticipantDTO,
        in group: SplitBillGroupDTO,
        locale: ShareLocale = .idID
    ) -> String {
        let safeName = sanitize(participant.displayName, locale: locale)
        let safeTitle = sanitize(group.title, locale: locale)
        let remainingText = formatMoney(
            amountMinor: participant.remainingMinor,
            currency: group.currency,
            locale: locale
        )

        if participant.isSettled {
            switch locale {
            case .idID:
                return "Halo \(safeName), terima kasih! Bagianmu untuk \"\(safeTitle)\" sudah lunas."
            case .enUS:
                return "Hi \(safeName), thank you! Your share for \"\(safeTitle)\" is fully settled."
            }
        }

        switch locale {
        case .idID:
            var message = group.paidByCurrentUser
                ? "Halo \(safeName), pengingat ramah untuk patungan \"\(safeTitle)\" sebesar \(remainingText)."
                : "Halo \(safeName), pengingat untuk pelunasan bagianku di \"\(safeTitle)\" sebesar \(remainingText)."
            if let dueDate = group.dueDate {
                message += " Jatuh tempo: \(formatDate(dueDate, locale: locale))."
            }
            message += " Terima kasih ya!"
            return message
        case .enUS:
            var message = group.paidByCurrentUser
                ? "Hi \(safeName), friendly reminder for your share of \"\(safeTitle)\": \(remainingText)."
                : "Hi \(safeName), quick note regarding my repayment for \"\(safeTitle)\": \(remainingText)."
            if let dueDate = group.dueDate {
                message += " Due by \(formatDate(dueDate, locale: locale))."
            }
            message += " Thanks!"
            return message
        }
    }

    /// Formats a gentle reminder for an aggregated `ContactDebtSummary`.
    public static func formatDebtReminder(
        summary: ContactDebtSummary,
        locale: ShareLocale = .idID
    ) -> String {
        let safeName = sanitize(summary.displayName, locale: locale)
        let amountText = formatMoney(
            amountMinor: summary.balanceMinor,
            currency: summary.currency,
            locale: locale
        )

        switch locale {
        case .idID:
            var message: String
            switch summary.direction {
            case .receivable:
                message = "Halo \(safeName), pengingat ramah untuk sisa piutang sebesar \(amountText) (\(summary.openGroupCount) tagihan aktif)."
            case .payable:
                message = "Pengingat pembayaran utang ke \(safeName) sebesar \(amountText) (\(summary.openGroupCount) tagihan aktif)."
            }
            if let dueDate = summary.earliestDueDate {
                message += " Jatuh tempo terdekat: \(formatDate(dueDate, locale: locale))."
            }
            return message
        case .enUS:
            var message: String
            switch summary.direction {
            case .receivable:
                message = "Hi \(safeName), friendly reminder for an open balance of \(amountText) (\(summary.openGroupCount) open split(s))."
            case .payable:
                message = "Reminder to settle balance owed to \(safeName): \(amountText) (\(summary.openGroupCount) open split(s))."
            }
            if let dueDate = summary.earliestDueDate {
                message += " Earliest due date: \(formatDate(dueDate, locale: locale))."
            }
            return message
        }
    }

    // MARK: - Private Helpers (Formatting & Sensitive-Data Redaction)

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

    private static func formatDate(_ date: Date, locale: ShareLocale) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Jakarta") ?? .gmt
        let components = calendar.dateComponents([.year, .month, .day], from: date)
        let year = components.year ?? 1970
        let month = components.month ?? 1
        let day = components.day ?? 1

        switch locale {
        case .idID:
            return String(format: "%02d/%02d/%04d", day, month, year)
        case .enUS:
            return String(format: "%04d-%02d-%02d", year, month, day)
        }
    }

    /// Redacts card PAN, CVV/CVC/CID/security code, OTP/passcode/PIN (including reverse phrasing),
    /// and >8-digit bank/virtual account numbers before sharing.
    private static func sanitize(_ text: String, locale: ShareLocale) -> String {
        let cardPlaceholder = locale == .idID ? "[kartu disensor]" : "[card redacted]"
        let accountPlaceholder = locale == .idID ? "[rekening disensor]" : "[account redacted]"

        var sanitized = text
        // 1. Secret verification tokens (forward phrasing)
        sanitized = replacingRegex(
            in: sanitized,
            pattern: #"(?i)\b((?:kode\s+)?(?:cvv2?|cvc2?|cid|kode\s+keamanan|security\s+code))(?:\s*[:=\-]?\s*(?:is|adalah|anda|kamu)?\s*[:=\-]?\s*)\d{3,6}\b"#,
            with: "$1 •••"
        )
        sanitized = replacingRegex(
            in: sanitized,
            pattern: #"(?i)\b((?:kode\s+)?(?:otp|verifikasi|verification\s+code|passcode|token\s+otp))(?:\s*(?:anda|kamu|is|adalah)?\s*[:=\-]?\s*)\d{4,10}\b"#,
            with: "$1 •••"
        )
        sanitized = replacingRegex(
            in: sanitized,
            pattern: #"(?i)\b((?:kode\s+)?pin(?:\s+atm|\s+transaksi|\s+kartu)?)(?:\s*(?:anda|kamu|is|adalah)?\s*[:=\-]?\s*)\d{4,8}\b"#,
            with: "$1 •••"
        )
        // 2. Reverse phrasing: "123456 adalah kode OTP anda", "123456 is your OTP"
        sanitized = replacingRegex(
            in: sanitized,
            pattern: #"(?i)\b\d{4,8}(\s+(?:adalah|is)\s+(?:kode\s+|your\s+)?(?:otp|pin|verifikasi|verification\s+code|cvv|cvc)\b)"#,
            with: "•••$1"
        )
        // 3. Labeled bank account numbers
        sanitized = replacingRegex(
            in: sanitized,
            pattern: #"(?i)\b(rek(?:ening)?|acct?|account|no\.?\s*rek)\s*[:\-#]?\s*\d{6,16}\b"#,
            with: "$1 \(accountPlaceholder)"
        )
        // 4. Card PAN sequences (13-19 digits, contiguous/spaced/hyphenated), skipping date-like timestamps
        if let panRegex = try? NSRegularExpression(pattern: #"(?<![\d.\-,])(?:\d[ \-]?){12,18}\d(?![\d.])"#) {
            let fullRange = NSRange(sanitized.startIndex..<sanitized.endIndex, in: sanitized)
            for match in panRegex.matches(in: sanitized, range: fullRange).reversed() {
                guard let range = Range(match.range(at: 0), in: sanitized) else { continue }
                let candidate = String(sanitized[range])
                let digits = candidate.filter { $0.isASCII && $0.isNumber }
                guard (13...19).contains(digits.count) else { continue }
                if isLikelyFormattedTimestamp(candidate) { continue }
                sanitized.replaceSubrange(range, with: cardPlaceholder)
            }
        }
        // 5. Remaining bare >8-digit bank/virtual-account numbers
        sanitized = replacingRegex(
            in: sanitized,
            pattern: #"(?<!\d)\d{9,}(?!\d)"#,
            with: accountPlaceholder
        )
        return sanitized.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func isLikelyFormattedTimestamp(_ candidate: String) -> Bool {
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

    private static func replacingRegex(in text: String, pattern: String, with template: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern) else {
            return text
        }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return regex.stringByReplacingMatches(in: text, range: range, withTemplate: template)
    }
}
