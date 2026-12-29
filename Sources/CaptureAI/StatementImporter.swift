import Foundation
import CoreContracts
#if canImport(PDFKit)
import PDFKit
#endif

/// Imports bank and e-wallet statements from **CSV (RFC-4180)**, **OFX (`<STMTTRN>`)**,
/// and **text-layer PDF** statements into normalized, redacted, fingerprinted `CapturedTransactionDraft` arrays.
///
/// Zero `Double`/`Float` arithmetic is used for monetary amounts.
public struct StatementImporter: Sendable {
    public init() {}

    // MARK: - CSV (RFC-4180)

    /// Parses an RFC-4180 CSV statement using the provided `StatementColumnMapping`.
    /// Handles quoted fields, escaped quotes (`""`), embedded commas, CRLF/LF, UTF-8 BOM,
    /// blank rows, and Indonesian timezones (`Asia/Jakarta` / `WIB`, `WITA`, `WIT`).
    public func importCSV(
        _ csvText: String,
        mapping: StatementColumnMapping,
        userID: UUID,
        accountID: UUID? = nil,
        accountHint: String? = nil
    ) throws -> [CapturedTransactionDraft] {
        var cleanedText = csvText
        if cleanedText.hasPrefix("\u{FEFF}") {
            cleanedText.removeFirst()
        }
        let rows = parseRFC4180CSV(cleanedText)
            .filter { row in row.contains { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty } }

        guard rows.count >= 2 else {
            throw CaptureError.emptyInput
        }

        let headers = rows[0].map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
        guard let dateIdx = headers.firstIndex(of: mapping.dateColumn.lowercased()) else {
            throw CaptureError.unsupportedFormat("Missing CSV date column '\(mapping.dateColumn)'.")
        }
        guard let descIdx = headers.firstIndex(of: mapping.descriptionColumn.lowercased()) else {
            throw CaptureError.unsupportedFormat("Missing CSV description column '\(mapping.descriptionColumn)'.")
        }

        let amountIdx = mapping.amountColumn.flatMap { headers.firstIndex(of: $0.lowercased()) }
        let debitIdx = mapping.debitColumn.flatMap { headers.firstIndex(of: $0.lowercased()) }
        let creditIdx = mapping.creditColumn.flatMap { headers.firstIndex(of: $0.lowercased()) }

        guard amountIdx != nil || debitIdx != nil || creditIdx != nil else {
            throw CaptureError.unsupportedFormat("CSV mapping must specify an amount column or debit/credit columns present in headers.")
        }

        let currency = resolveCurrency(code: mapping.currencyCode)
        let defaultTZ = TimeZone(identifier: mapping.timezoneIdentifier)
            ?? TimeZone(identifier: "Asia/Jakarta")
            ?? TimeZone(secondsFromGMT: 7 * 3600)!
        let hint = accountHint ?? mapping.institutionName.lowercased()

        var drafts: [CapturedTransactionDraft] = []
        for row in rows.dropFirst() {
            guard dateIdx < row.count, descIdx < row.count else { continue }
            let rawDate = row[dateIdx].trimmingCharacters(in: .whitespacesAndNewlines)
            let rawDesc = row[descIdx].trimmingCharacters(in: .whitespacesAndNewlines)
            guard !rawDate.isEmpty, !rawDesc.isEmpty else { continue }

            guard let occurredAt = parseStatementDate(rawDate, format: mapping.dateFormat, defaultTimeZone: defaultTZ) else {
                continue
            }

            let amountMinor: Int64
            let intentKind: CaptureIntentKind

            if let idx = amountIdx, idx < row.count {
                let rawAmt = row[idx].trimmingCharacters(in: .whitespacesAndNewlines)
                guard !rawAmt.isEmpty else { continue }
                let parsed = try IndonesianAmountParser.parseFormattedNumber(
                    rawAmt,
                    currency: currency,
                    decimalSeparator: mapping.decimalSeparator,
                    groupingSeparator: mapping.groupingSeparator
                )
                guard parsed.amountMinor > 0 else { continue }
                amountMinor = parsed.amountMinor
                intentKind = parsed.isNegative ? .expense : .income
            } else {
                let debitRaw = debitIdx.flatMap { $0 < row.count ? row[$0].trimmingCharacters(in: .whitespacesAndNewlines) : nil } ?? ""
                let creditRaw = creditIdx.flatMap { $0 < row.count ? row[$0].trimmingCharacters(in: .whitespacesAndNewlines) : nil } ?? ""

                if !debitRaw.isEmpty,
                   let parsedDebit = try? IndonesianAmountParser.parseFormattedNumber(
                       debitRaw,
                       currency: currency,
                       decimalSeparator: mapping.decimalSeparator,
                       groupingSeparator: mapping.groupingSeparator
                   ),
                   parsedDebit.amountMinor > 0 {
                    amountMinor = parsedDebit.amountMinor
                    intentKind = .expense
                } else if !creditRaw.isEmpty,
                          let parsedCredit = try? IndonesianAmountParser.parseFormattedNumber(
                              creditRaw,
                              currency: currency,
                              decimalSeparator: mapping.decimalSeparator,
                              groupingSeparator: mapping.groupingSeparator
                          ),
                          parsedCredit.amountMinor > 0 {
                    amountMinor = parsedCredit.amountMinor
                    intentKind = .income
                } else {
                    continue
                }
            }

            let merchant = SensitiveTextRedactor.redact(rawDesc)
            let redactedRow = SensitiveTextRedactor.redact(row.joined(separator: " | "))
            let fingerprint = CaptureFingerprintGenerator.generate(
                accountID: accountID?.uuidString ?? hint,
                amountMinor: amountMinor,
                currencyCode: currency.code,
                occurredAt: occurredAt,
                merchant: merchant
            )

            drafts.append(
                CapturedTransactionDraft(
                    userID: userID,
                    amountMinor: amountMinor,
                    currency: currency,
                    intentKind: intentKind,
                    suggestedSourceAccountID: intentKind == .expense ? accountID : nil,
                    suggestedDestinationAccountID: intentKind == .income ? accountID : nil,
                    sourceAccountHint: intentKind == .expense ? hint : nil,
                    destinationAccountHint: intentKind == .income ? hint : nil,
                    merchant: merchant,
                    note: "CSV • \(mapping.institutionName)",
                    occurredAt: occurredAt,
                    confidenceBps: 9_200,
                    channel: .csvImport,
                    redactedSnippet: redactedRow,
                    externalFingerprint: fingerprint,
                    status: .pendingReview
                )
            )
        }

        return drafts
    }

    /// RFC-4180 compliant state-machine CSV parser.
    public func parseRFC4180CSV(_ text: String) -> [[String]] {
        var rows: [[String]] = []
        var currentRow: [String] = []
        var currentField = ""
        var inQuotes = false

        let chars = Array(text)
        var i = 0
        while i < chars.count {
            let c = chars[i]
            if inQuotes {
                if c == "\"" {
                    if i + 1 < chars.count && chars[i + 1] == "\"" {
                        currentField.append("\"")
                        i += 1
                    } else {
                        inQuotes = false
                    }
                } else {
                    currentField.append(c)
                }
            } else {
                switch c {
                case "\"":
                    inQuotes = true
                case ",":
                    currentRow.append(currentField)
                    currentField = ""
                case "\r\n", "\r", "\n":
                    currentRow.append(currentField)
                    rows.append(currentRow)
                    currentRow = []
                    currentField = ""
                default:
                    currentField.append(c)
                }
            }
            i += 1
        }

        if !currentField.isEmpty || !currentRow.isEmpty {
            currentRow.append(currentField)
            rows.append(currentRow)
        }
        return rows
    }

    // MARK: - OFX (<STMTTRN>)

    /// Parses OFX 1.x (SGML unclosed tags) and OFX 2.x (XML closed tags) `<STMTTRN>` blocks.
    public func importOFX(
        _ ofxText: String,
        userID: UUID,
        defaultCurrency: Currency = .idr,
        accountID: UUID? = nil,
        accountHint: String? = nil
    ) throws -> [CapturedTransactionDraft] {
        let trimmed = ofxText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw CaptureError.emptyInput
        }

        let currencyCode = extractOFXTag("CURDEF", from: trimmed)
        let currency = currencyCode.map { resolveCurrency(code: $0) } ?? defaultCurrency

        guard let blockRegex = SendableRegex(#"(?is)<STMTTRN>(.*?)</STMTTRN>"#) else {
            throw CaptureError.unsupportedFormat("Unable to compile OFX parser.")
        }

        var rawBlocks: [String] = blockRegex.matches(in: trimmed).compactMap { match in
            Range(match.range(at: 1), in: trimmed).map { String(trimmed[$0]) }
        }

        // Fallback for SGML OFX files without closing </STMTTRN> tags.
        if rawBlocks.isEmpty {
            let parts = trimmed.components(separatedBy: "<STMTTRN>")
            if parts.count > 1 {
                for part in parts.dropFirst() {
                    if let endIdx = part.range(of: "</BANKTRANLIST>", options: .caseInsensitive)?.lowerBound {
                        rawBlocks.append(String(part[..<endIdx]))
                    } else {
                        rawBlocks.append(part)
                    }
                }
            }
        }

        guard !rawBlocks.isEmpty else {
            throw CaptureError.unsupportedFormat("No <STMTTRN> blocks found in OFX document.")
        }

        var drafts: [CapturedTransactionDraft] = []
        for block in rawBlocks {
            guard let rawAmt = extractOFXTag("TRNAMT", from: block),
                  let rawDate = extractOFXTag("DTPOSTED", from: block) else {
                continue
            }

            let trnType = extractOFXTag("TRNTYPE", from: block)?.uppercased() ?? ""
            let name = extractOFXTag("NAME", from: block) ?? ""
            let memo = extractOFXTag("MEMO", from: block) ?? ""
            let fitID = extractOFXTag("FITID", from: block)

            let parsedAmt = try IndonesianAmountParser.parseFormattedNumber(
                rawAmt,
                currency: currency,
                decimalSeparator: ".",
                groupingSeparator: ","
            )
            guard parsedAmt.amountMinor > 0 else { continue }

            let intentKind: CaptureIntentKind
            if trnType == "XFER" {
                intentKind = .transfer
            } else if parsedAmt.isNegative || ["DEBIT", "POS", "ATM", "PAYMENT", "FEE", "SRVCHG"].contains(trnType) {
                intentKind = .expense
            } else {
                intentKind = .income
            }

            let occurredAt = parseOFXDate(rawDate) ?? Date()
            let displayMerchantRaw = !name.isEmpty ? name : (!memo.isEmpty ? memo : "OFX Transaction")
            let merchant = SensitiveTextRedactor.redact(displayMerchantRaw)
            let redactedSnippet = SensitiveTextRedactor.redact(block.trimmingCharacters(in: .whitespacesAndNewlines))
            let hint = accountHint ?? "ofx"

            let fingerprint = CaptureFingerprintGenerator.generate(
                accountID: accountID?.uuidString ?? hint,
                amountMinor: parsedAmt.amountMinor,
                currencyCode: currency.code,
                occurredAt: occurredAt,
                merchant: merchant
            )

            let noteBase = [memo, fitID.map { "FITID:\($0)" }].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " • ")

            drafts.append(
                CapturedTransactionDraft(
                    userID: userID,
                    amountMinor: parsedAmt.amountMinor,
                    currency: currency,
                    intentKind: intentKind,
                    suggestedSourceAccountID: intentKind == .expense || intentKind == .transfer ? accountID : nil,
                    suggestedDestinationAccountID: intentKind == .income ? accountID : nil,
                    sourceAccountHint: intentKind == .expense || intentKind == .transfer ? hint : nil,
                    destinationAccountHint: intentKind == .income ? hint : nil,
                    merchant: merchant,
                    note: SensitiveTextRedactor.redact(noteBase),
                    occurredAt: occurredAt,
                    confidenceBps: 9_500,
                    channel: .ofxImport,
                    redactedSnippet: redactedSnippet,
                    externalFingerprint: fingerprint,
                    status: .pendingReview
                )
            )
        }

        return drafts
    }

    // MARK: - PDF Text-Layer Import

    #if canImport(PDFKit)
    /// Extracts plain text from a text-layer PDF document on-device via `PDFKit`.
    public static func extractText(from pdfData: Data) throws -> String {
        guard let document = PDFDocument(data: pdfData) else {
            throw CaptureError.unsupportedFormat("Invalid PDF document data.")
        }
        var pages: [String] = []
        for index in 0..<document.pageCount {
            if let text = document.page(at: index)?.string {
                pages.append(text)
            }
        }
        let combined = pages.joined(separator: "\n")
        guard !combined.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw CaptureError.unsupportedFormat("PDF does not contain an extractable text layer.")
        }
        return combined
    }
    #endif

    /// Parses text-layer PDF statement lines (e.g., `"29/12/2026 KOPI KENANGAN DB 35.000,00 5.400.000,00"`).
    public func importPDFText(
        _ pdfText: String,
        userID: UUID,
        currency: Currency = .idr,
        timezoneIdentifier: String = "Asia/Jakarta",
        accountID: UUID? = nil,
        accountHint: String? = nil
    ) throws -> [CapturedTransactionDraft] {
        let lines = pdfText
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard !lines.isEmpty else {
            throw CaptureError.emptyInput
        }

        let defaultTZ = TimeZone(identifier: timezoneIdentifier)
            ?? TimeZone(identifier: "Asia/Jakarta")
            ?? TimeZone(secondsFromGMT: 7 * 3600)!

        // Pattern: <date> <description> <optional DB/CR/+/- amount> <optional balance>
        let rowRegex = SendableRegex(
            #"^(\d{1,2}[/\-]\d{1,2}(?:[/\-]\d{2,4})?|\d{4}-\d{2}-\d{2})\s+(.+?)\s+(?:(DB|DR|CR)\s+)?([+\-]?[\d.,]+)(?:\s+(DB|DR|CR))?(?:\s+[\d.,]+)?$"#,
            options: [.caseInsensitive]
        )

        var drafts: [CapturedTransactionDraft] = []
        for line in lines {
            guard let regex = rowRegex, let match = regex.firstMatch(in: line),
                  let dateRange = Range(match.range(at: 1), in: line),
                  let descRange = Range(match.range(at: 2), in: line),
                  let amtRange = Range(match.range(at: 4), in: line) else {
                continue
            }

            let rawDate = String(line[dateRange])
            let rawDesc = String(line[descRange]).trimmingCharacters(in: .whitespacesAndNewlines)
            let rawAmt = String(line[amtRange])
            let prefixDir = Range(match.range(at: 3), in: line).map { String(line[$0]).uppercased() }
            let suffixDir = Range(match.range(at: 5), in: line).map { String(line[$0]).uppercased() }
            let direction = prefixDir ?? suffixDir

            guard let occurredAt = parseStatementDate(rawDate, format: "dd/MM/yyyy", defaultTimeZone: defaultTZ) else {
                continue
            }
            guard let parsedAmt = try? IndonesianAmountParser.parse(rawAmt, defaultCurrency: currency, allowNegative: true),
                  parsedAmt.amountMinor > 0 else {
                continue
            }

            let intentKind: CaptureIntentKind
            if direction == "CR" {
                intentKind = .income
            } else if direction == "DB" || direction == "DR" || parsedAmt.isNegative {
                intentKind = .expense
            } else if rawAmt.hasPrefix("+") {
                intentKind = .income
            } else {
                intentKind = .expense
            }

            let merchant = SensitiveTextRedactor.redact(rawDesc)
            let redactedLine = SensitiveTextRedactor.redact(line)
            let hint = accountHint ?? "pdf"
            let fingerprint = CaptureFingerprintGenerator.generate(
                accountID: accountID?.uuidString ?? hint,
                amountMinor: parsedAmt.amountMinor,
                currencyCode: currency.code,
                occurredAt: occurredAt,
                merchant: merchant
            )

            drafts.append(
                CapturedTransactionDraft(
                    userID: userID,
                    amountMinor: parsedAmt.amountMinor,
                    currency: currency,
                    intentKind: intentKind,
                    suggestedSourceAccountID: intentKind == .expense ? accountID : nil,
                    suggestedDestinationAccountID: intentKind == .income ? accountID : nil,
                    sourceAccountHint: intentKind == .expense ? hint : nil,
                    destinationAccountHint: intentKind == .income ? hint : nil,
                    merchant: merchant,
                    note: "PDF Statement",
                    occurredAt: occurredAt,
                    confidenceBps: 8_400,
                    channel: .pdfImport,
                    redactedSnippet: redactedLine,
                    externalFingerprint: fingerprint,
                    status: .pendingReview
                )
            )
        }

        return drafts
    }

    // MARK: - Private Helpers

    private func extractOFXTag(_ tag: String, from block: String) -> String? {
        let escaped = NSRegularExpression.escapedPattern(for: tag)
        guard let regex = SendableRegex(#"(?im)<\s*\#(escaped)\s*>([^<\r\n]+)(?:</\s*\#(escaped)\s*>)?"#),
              let match = regex.firstMatch(in: block),
              let valueRange = Range(match.range(at: 1), in: block) else {
            return nil
        }
        let value = String(block[valueRange]).trimmingCharacters(in: .whitespacesAndNewlines)
        return value.isEmpty ? nil : value
    }

    private func parseOFXDate(_ raw: String) -> Date? {
        // Formats: "20261229101500[+7:WIB]", "20261229101500.000[-5:EST]", "20261229"
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        var tz = TimeZone(secondsFromGMT: 0)!
        if let tzRegex = SendableRegex(#"\[([+\-]?\d{1,2})(?::[A-Za-z]+)?\]"#),
           let tzMatch = tzRegex.firstMatch(in: trimmed),
           let offsetRange = Range(tzMatch.range(at: 1), in: trimmed),
           let hours = Int(trimmed[offsetRange]) {
            tz = TimeZone(secondsFromGMT: hours * 3600) ?? tz
        }

        let digits = String(trimmed.prefix(while: { $0.isASCII && $0.isNumber }))
        guard digits.count >= 8 else { return nil }

        let y = Int(digits.prefix(4)) ?? 1970
        let m = Int(digits.dropFirst(4).prefix(2)) ?? 1
        let d = Int(digits.dropFirst(6).prefix(2)) ?? 1
        let hh = digits.count >= 10 ? (Int(digits.dropFirst(8).prefix(2)) ?? 0) : 0
        let mm = digits.count >= 12 ? (Int(digits.dropFirst(10).prefix(2)) ?? 0) : 0
        let ss = digits.count >= 14 ? (Int(digits.dropFirst(12).prefix(2)) ?? 0) : 0

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = tz
        return calendar.date(from: DateComponents(year: y, month: m, day: d, hour: hh, minute: mm, second: ss))
    }

    private func parseStatementDate(_ raw: String, format: String, defaultTimeZone: TimeZone) -> Date? {
        var cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        var tz = defaultTimeZone

        let upper = cleaned.uppercased()
        if upper.hasSuffix(" WIB") {
            tz = TimeZone(identifier: "Asia/Jakarta") ?? TimeZone(secondsFromGMT: 7 * 3600)!
            cleaned = String(cleaned.dropLast(4)).trimmingCharacters(in: .whitespaces)
        } else if upper.hasSuffix(" WITA") {
            tz = TimeZone(identifier: "Asia/Makassar") ?? TimeZone(secondsFromGMT: 8 * 3600)!
            cleaned = String(cleaned.dropLast(5)).trimmingCharacters(in: .whitespaces)
        } else if upper.hasSuffix(" WIT") {
            tz = TimeZone(identifier: "Asia/Jayapura") ?? TimeZone(secondsFromGMT: 9 * 3600)!
            cleaned = String(cleaned.dropLast(4)).trimmingCharacters(in: .whitespaces)
        }

        let candidateFormats = [
            format,
            "dd/MM/yyyy HH:mm:ss",
            "dd/MM/yyyy HH:mm",
            "dd/MM/yyyy",
            "yyyy-MM-dd HH:mm:ss",
            "yyyy-MM-dd HH:mm",
            "yyyy-MM-dd",
            "dd-MM-yyyy HH:mm:ss",
            "dd-MM-yyyy",
            "dd MMM yyyy HH:mm",
            "dd MMM yyyy",
        ]

        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = tz

        for fmt in candidateFormats {
            formatter.dateFormat = fmt
            if let date = formatter.date(from: cleaned) {
                return date
            }
        }
        return nil
    }

    private func resolveCurrency(code: String) -> Currency {
        switch code.uppercased() {
        case "IDR": return .idr
        case "USD": return .usd
        case "SGD": return .sgd
        case "EUR": return .eur
        case "JPY": return .jpy
        case "MYR": return .myr
        default:
            return (try? Currency(code: code.uppercased(), exponent: 2, symbol: code.uppercased())) ?? .idr
        }
    }
}
