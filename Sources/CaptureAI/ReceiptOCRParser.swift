import Foundation
import CoreContracts
#if canImport(CoreGraphics)
import CoreGraphics
#endif
#if canImport(Vision)
import Vision
#endif
#if canImport(VisionKit) && os(iOS)
import VisionKit
#endif

/// Pure-`Foundation` OCR receipt parser producing normalized `CapturedTransactionDraft` entries.
///
/// Extracts merchant header, transaction timestamp, itemized line items (for optional Split Bill),
/// subtotal, tax (`PPN 11%` / `PB1`), service charge, discount, and grand total (`GRAND TOTAL` /
/// `TOTAL BAYAR` / `TOTAL` / `JUMLAH`) while distinguishing subtotals from grand totals.
public struct ReceiptOCRParser: Sendable {
    private static let noiseLineKeywords: [String] = [
        "npwp", "telp", "phone", "fax", "jl.", "jalan ", "rt ", "rw ", "www.", "http",
        "terima kasih", "thank you", "kasir", "cashier", "no. struk", "no struk", "invoice",
        "receipt", "struk", "table ", "meja ", "pax", "guest", "follow us", "instagram",
    ]

    private static let paymentKeywords: [(canonical: String, tokens: [String])] = [
        ("shopeepay", ["shopeepay", "shopee pay", "spay"]),
        ("seabank", ["seabank"]),
        ("linkaja", ["linkaja"]),
        ("gopay", ["gopay", "go-pay"]),
        ("mandiri", ["mandiri", "livin"]),
        ("permata", ["permata"]),
        ("jenius", ["jenius"]),
        ("jago", ["jago"]),
        ("dana", ["dana"]),
        ("ovo", ["ovo"]),
        ("bca", ["bca", "flazz"]),
        ("bri", ["bri", "brizzi"]),
        ("bni", ["bni", "tapcash"]),
        ("cash", ["tunai", "cash"]),
    ]

    private static let qtyPrefixRegex = SendableRegex(
        #"^(\d{1,3})\s*[xX@×]\s*(.+)$"#
    )
    private static let qtyUnitPriceRegex = SendableRegex(
        #"^(.+?)\s+(\d{1,3})\s*[xX×@]\s*(?:Rp\.?\s*|IDR\s*|\$)?([\d.,]+)\s+(?:Rp\.?\s*|IDR\s*|\$)?([\d.,]+)$"#
    )
    private static let trailingAmountRegex = SendableRegex(
        #"^(.+?)\s{1,}(?:Rp\.?\s*|IDR\s*|USD\s*|\$)?([\d]{1,3}(?:[.,]\d{3})*(?:[.,]\d{1,2})?|\d+(?:[.,]\d{1,2})?)$"#
    )

    private static let indonesianMonths: [String: Int] = [
        "jan": 1, "januari": 1, "january": 1,
        "feb": 2, "februari": 2, "february": 2,
        "mar": 3, "maret": 3, "march": 3,
        "apr": 4, "april": 4,
        "mei": 5, "may": 5,
        "jun": 6, "juni": 6, "june": 6,
        "jul": 7, "juli": 7, "july": 7,
        "agu": 8, "ags": 8, "agustus": 8, "aug": 8, "august": 8,
        "sep": 9, "sept": 9, "september": 9,
        "okt": 10, "oktober": 10, "oct": 10, "october": 10,
        "nov": 11, "november": 11,
        "des": 12, "desember": 12, "dec": 12, "december": 12,
    ]

    public init() {}

    /// Parses raw multiline OCR text into a `CapturedTransactionDraft`.
    public func parse(
        rawText: String,
        userID: UUID,
        channel: CaptureChannel = .ocrReceipt,
        defaultCurrency: Currency = .idr,
        fallbackOccurredAt: Date = Date(),
        sourceAccountID: UUID? = nil
    ) throws -> CapturedTransactionDraft {
        let lines = rawText
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        return try parse(
            lines: lines,
            userID: userID,
            channel: channel,
            defaultCurrency: defaultCurrency,
            fallbackOccurredAt: fallbackOccurredAt,
            sourceAccountID: sourceAccountID
        )
    }

    /// Parses OCR lines into a redacted, fingerprinted `CapturedTransactionDraft`.
    public func parse(
        lines rawLines: [String],
        userID: UUID,
        channel: CaptureChannel = .ocrReceipt,
        defaultCurrency: Currency = .idr,
        fallbackOccurredAt: Date = Date(),
        sourceAccountID: UUID? = nil
    ) throws -> CapturedTransactionDraft {
        let lines = rawLines
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard !lines.isEmpty else {
            throw CaptureError.emptyInput
        }

        let redactedSnippet = SensitiveTextRedactor.redact(lines.joined(separator: "\n"))
        let detectedCurrency = detectCurrency(in: lines) ?? defaultCurrency
        let merchant = extractMerchant(from: lines)
        let occurredAt = extractDate(from: lines) ?? fallbackOccurredAt

        var subtotalMinor: Int64?
        var taxMinor: Int64?
        var serviceChargeMinor: Int64?
        var discountMinor: Int64?
        var grandTotalMinor: Int64?
        var secondaryTotalMinor: Int64?
        var paymentHint: String?
        var lineItems: [CapturedReceiptLineItem] = []
        var enteredSummarySection = false

        for line in lines {
            let lower = line.lowercased()

            // Detect payment method hint anywhere in the receipt footer/body.
            if paymentHint == nil, let hint = detectPaymentHint(in: lower) {
                paymentHint = hint
            }

            // Skip decorative separator lines.
            if isSeparatorLine(line) {
                continue
            }

            // Classify summary rows carefully so SUBTOTAL is never mistaken for GRAND TOTAL.
            if isSubtotalLine(lower) {
                enteredSummarySection = true
                if let amount = extractRightmostAmount(from: line, currency: detectedCurrency) {
                    subtotalMinor = amount.amountMinor
                }
                continue
            }

            if isTaxLine(lower) {
                enteredSummarySection = true
                if let amount = extractRightmostAmount(from: line, currency: detectedCurrency) {
                    taxMinor = try? addOrSet(taxMinor, amount.amountMinor)
                }
                continue
            }

            if isServiceChargeLine(lower) {
                enteredSummarySection = true
                if let amount = extractRightmostAmount(from: line, currency: detectedCurrency) {
                    serviceChargeMinor = try? addOrSet(serviceChargeMinor, amount.amountMinor)
                }
                continue
            }

            if isDiscountLine(lower) {
                enteredSummarySection = true
                if let amount = extractRightmostAmount(from: line, currency: detectedCurrency, allowNegative: true) {
                    discountMinor = try? addOrSet(discountMinor, amount.amountMinor)
                }
                continue
            }

            if isGrandTotalLine(lower) {
                enteredSummarySection = true
                if let amount = extractRightmostAmount(from: line, currency: detectedCurrency) {
                    grandTotalMinor = amount.amountMinor
                }
                continue
            }

            if isTotalLine(lower) {
                enteredSummarySection = true
                if let amount = extractRightmostAmount(from: line, currency: detectedCurrency) {
                    secondaryTotalMinor = amount.amountMinor
                }
                continue
            }

            if isPaymentOrFooterLine(lower) {
                enteredSummarySection = true
                continue
            }

            // Skip header noise / merchant line / date line when collecting itemized lines.
            if !enteredSummarySection && line != merchant && !isHeaderNoise(lower) && !looksLikeDateLine(line) {
                if let item = parseLineItem(from: line, currency: detectedCurrency) {
                    lineItems.append(item)
                }
            }
        }

        // Choose final total in strict priority order.
        let resolvedTotalMinor: Int64
        var totalWasInferred = false
        if let grand = grandTotalMinor, grand > 0 {
            resolvedTotalMinor = grand
        } else if let secondary = secondaryTotalMinor, secondary > 0 {
            resolvedTotalMinor = secondary
        } else if let computed = computeExpectedTotal(
            subtotal: subtotalMinor,
            tax: taxMinor,
            service: serviceChargeMinor,
            discount: discountMinor
        ), computed > 0 {
            resolvedTotalMinor = computed
            totalWasInferred = true
        } else {
            let itemSum = lineItems.reduce(Int64(0)) { partial, item in
                let (next, overflow) = partial.addingReportingOverflow(item.lineTotalMinor)
                return overflow ? partial : next
            }
            guard itemSum > 0 else {
                throw CaptureError.unparseableAmount
            }
            resolvedTotalMinor = itemSum
            totalWasInferred = true
        }

        // Reconcile subtotal + tax + service - discount against grand total for confidence scoring.
        let confidenceBps = computeConfidenceBps(
            merchant: merchant,
            subtotal: subtotalMinor,
            tax: taxMinor,
            service: serviceChargeMinor,
            discount: discountMinor,
            grandTotal: resolvedTotalMinor,
            totalWasInferred: totalWasInferred,
            hasLineItems: !lineItems.isEmpty
        )

        let fingerprint = CaptureFingerprintGenerator.generate(
            accountID: sourceAccountID?.uuidString ?? paymentHint ?? "ocr",
            amountMinor: resolvedTotalMinor,
            currencyCode: detectedCurrency.code,
            occurredAt: occurredAt,
            merchant: merchant
        )

        return CapturedTransactionDraft(
            userID: userID,
            amountMinor: resolvedTotalMinor,
            currency: detectedCurrency,
            intentKind: .expense,
            suggestedSourceAccountID: sourceAccountID,
            sourceAccountHint: paymentHint,
            categoryHint: inferCategoryHint(merchant: merchant, items: lineItems),
            merchant: SensitiveTextRedactor.redact(merchant),
            note: "Struk OCR (\(lineItems.count) item)",
            occurredAt: occurredAt,
            lineItems: lineItems,
            subtotalMinor: subtotalMinor,
            taxMinor: taxMinor,
            serviceChargeMinor: serviceChargeMinor,
            discountMinor: discountMinor,
            confidenceBps: confidenceBps,
            channel: channel,
            redactedSnippet: redactedSnippet,
            externalFingerprint: fingerprint,
            status: .pendingReview
        )
    }

    // MARK: - Classification Helpers

    private func isSeparatorLine(_ line: String) -> Bool {
        let stripped = line.filter { !$0.isWhitespace }
        guard !stripped.isEmpty else { return true }
        return stripped.allSatisfy { $0 == "-" || $0 == "=" || $0 == "*" || $0 == "_" || $0 == "." }
    }

    private func isHeaderNoise(_ lower: String) -> Bool {
        Self.noiseLineKeywords.contains { lower.contains($0) }
    }

    private func isSubtotalLine(_ lower: String) -> Bool {
        lower.contains("subtotal") || lower.contains("sub total") || lower.contains("sub-total") || lower.hasPrefix("dpp")
    }

    private func isTaxLine(_ lower: String) -> Bool {
        lower.contains("ppn") || lower.contains("pb1") || lower.contains("pb 1") || lower.contains("pajak")
            || lower.contains("tax") || lower.contains("vat")
    }

    private func isServiceChargeLine(_ lower: String) -> Bool {
        lower.contains("service charge") || lower.contains("service ") || lower.hasPrefix("service")
            || lower.contains("svc") || lower.contains("biaya layanan") || lower.contains("layanan")
    }

    private func isDiscountLine(_ lower: String) -> Bool {
        lower.contains("discount") || lower.contains("diskon") || lower.contains("disc")
            || lower.contains("promo") || lower.contains("potongan") || lower.contains("voucher")
            || lower.contains("hemat")
    }

    private func isGrandTotalLine(_ lower: String) -> Bool {
        lower.contains("grand total") || lower.contains("total bayar") || lower.contains("total tagihan")
            || lower.contains("total akhir") || lower.contains("jumlah bayar") || lower.contains("net total")
            || lower.contains("amount due") || lower.contains("total belanja")
    }

    private func isTotalLine(_ lower: String) -> Bool {
        if isSubtotalLine(lower) || lower.contains("total item") || lower.contains("total qty")
            || lower.contains("total pcs") || lower.contains("total hemat") || lower.contains("total diskon") {
            return false
        }
        return lower.hasPrefix("total") || lower.hasPrefix("jumlah") || lower.contains(" total ")
    }

    private func isPaymentOrFooterLine(_ lower: String) -> Bool {
        let prefixes = [
            "tunai", "cash", "kembali", "change", "kembalian", "bayar", "paid", "debit",
            "credit", "kartu", "card", "qris", "gopay", "ovo", "dana", "shopeepay",
            "linkaja", "no. ref", "ref:", "approval", "auth", "trace", "mid:", "tid:",
            "terima kasih", "thank you",
        ]
        return prefixes.contains { lower.hasPrefix($0) }
    }

    private func detectCurrency(in lines: [String]) -> Currency? {
        for line in lines {
            let upper = line.uppercased()
            if upper.contains("IDR") || upper.contains("RP ") || upper.contains("RP.") {
                return .idr
            }
            if upper.contains("USD") || upper.contains("US$") {
                return .usd
            }
            if upper.contains("SGD") || upper.contains("S$") {
                return .sgd
            }
            if upper.contains("EUR") || upper.contains("€") {
                return .eur
            }
            if upper.contains("MYR") || upper.contains("RM ") {
                return .myr
            }
            if upper.contains("JPY") || upper.contains("¥") {
                return .jpy
            }
        }
        return nil
    }

    private func detectPaymentHint(in lower: String) -> String? {
        for entry in Self.paymentKeywords {
            for token in entry.tokens {
                let escaped = NSRegularExpression.escapedPattern(for: token)
                if let regex = SendableRegex(#"(?i)\b\#(escaped)\b"#), regex.firstMatch(in: lower) != nil {
                    return entry.canonical
                }
            }
        }
        return nil
    }

    private func extractMerchant(from lines: [String]) -> String {
        for line in lines.prefix(6) {
            let lower = line.lowercased()
            if isSeparatorLine(line) || isHeaderNoise(lower) || looksLikeDateLine(line) {
                continue
            }
            let letterCount = line.filter { $0.isLetter }.count
            if letterCount >= 2 {
                return line
            }
        }
        return "Receipt"
    }

    private func parseLineItem(from line: String, currency: Currency) -> CapturedReceiptLineItem? {
        // Pattern 1: "Kopi Susu 2 x 18.000 36.000"
        if let regex = Self.qtyUnitPriceRegex, let match = regex.firstMatch(in: line),
           let nameRange = Range(match.range(at: 1), in: line),
           let qtyRange = Range(match.range(at: 2), in: line),
           let unitRange = Range(match.range(at: 3), in: line),
           let totalRange = Range(match.range(at: 4), in: line),
           let qtyInt = Int64(line[qtyRange]), qtyInt > 0,
           let unit = try? IndonesianAmountParser.parse(String(line[unitRange]), defaultCurrency: currency),
           let total = try? IndonesianAmountParser.parse(String(line[totalRange]), defaultCurrency: currency) {
            let name = line[nameRange].trimmingCharacters(in: .whitespacesAndNewlines)
            if name.filter({ $0.isLetter }).count >= 2 {
                return CapturedReceiptLineItem(
                    name: name,
                    quantity: Decimal(qtyInt),
                    unitPriceMinor: unit.amountMinor,
                    lineTotalMinor: total.amountMinor
                )
            }
        }

        // Pattern 2: "2x Nasi Goreng 70.000" or "Cappuccino 35.000"
        guard let regex = Self.trailingAmountRegex, let match = regex.firstMatch(in: line),
              let leftRange = Range(match.range(at: 1), in: line),
              let amtRange = Range(match.range(at: 2), in: line),
              let total = try? IndonesianAmountParser.parse(String(line[amtRange]), defaultCurrency: currency),
              total.amountMinor > 0 else {
            return nil
        }

        var name = String(line[leftRange]).trimmingCharacters(in: .whitespacesAndNewlines)
        var quantity = Decimal(1)
        var unitPriceMinor = total.amountMinor

        if let qtyRegex = Self.qtyPrefixRegex, let qMatch = qtyRegex.firstMatch(in: name),
           let qRange = Range(qMatch.range(at: 1), in: name),
           let itemRange = Range(qMatch.range(at: 2), in: name),
           let qtyInt = Int64(name[qRange]), qtyInt > 0 {
            quantity = Decimal(qtyInt)
            name = String(name[itemRange]).trimmingCharacters(in: .whitespacesAndNewlines)
            unitPriceMinor = total.amountMinor / qtyInt
        }

        guard name.filter({ $0.isLetter }).count >= 2 else {
            return nil
        }

        return CapturedReceiptLineItem(
            name: name,
            quantity: quantity,
            unitPriceMinor: unitPriceMinor,
            lineTotalMinor: total.amountMinor
        )
    }

    private func extractRightmostAmount(
        from line: String,
        currency: Currency,
        allowNegative: Bool = false
    ) -> ParsedAmount? {
        // Remove percentage tags like "(11%)" or "11%" so tax percent is never picked as money.
        var cleaned = line
        if let pctRegex = SendableRegex(#"\(?\s*\d{1,3}(?:[.,]\d{1,2})?\s*%\s*\)?"#) {
            for match in pctRegex.matches(in: cleaned).reversed() {
                if let range = Range(match.range(at: 0), in: cleaned) {
                    cleaned.replaceSubrange(range, with: " ")
                }
            }
        }
        // Also strip "PB1" so the trailing "1" isn't confused with an amount.
        if let pb1Regex = SendableRegex(#"(?i)\bPB\s*1\b"#) {
            for match in pb1Regex.matches(in: cleaned).reversed() {
                if let range = Range(match.range(at: 0), in: cleaned) {
                    cleaned.replaceSubrange(range, with: " ")
                }
            }
        }
        let amounts = IndonesianAmountParser.extractAllAmounts(
            from: cleaned,
            defaultCurrency: currency,
            allowNegative: allowNegative
        )
        return amounts.last
    }

    private func computeExpectedTotal(
        subtotal: Int64?,
        tax: Int64?,
        service: Int64?,
        discount: Int64?
    ) -> Int64? {
        guard let subtotal else { return nil }
        var running = subtotal
        if let tax {
            let (next, overflow) = running.addingReportingOverflow(tax)
            if overflow { return nil }
            running = next
        }
        if let service {
            let (next, overflow) = running.addingReportingOverflow(service)
            if overflow { return nil }
            running = next
        }
        if let discount {
            let (next, overflow) = running.subtractingReportingOverflow(discount)
            if overflow { return nil }
            running = next
        }
        return running
    }

    private func addOrSet(_ current: Int64?, _ addition: Int64) throws -> Int64 {
        guard let current else { return addition }
        let (sum, overflow) = current.addingReportingOverflow(addition)
        guard !overflow else { throw CaptureError.arithmeticOverflow }
        return sum
    }

    private func computeConfidenceBps(
        merchant: String,
        subtotal: Int64?,
        tax: Int64?,
        service: Int64?,
        discount: Int64?,
        grandTotal: Int64,
        totalWasInferred: Bool,
        hasLineItems: Bool
    ) -> Int {
        var score = 7_800
        if merchant != "Receipt" { score += 500 }
        if hasLineItems { score += 500 }
        if totalWasInferred { score -= 1_200 }

        if let expected = computeExpectedTotal(subtotal: subtotal, tax: tax, service: service, discount: discount) {
            if expected == grandTotal {
                score += 1_000
            } else {
                score -= 1_500
            }
        }
        return max(0, min(10_000, score))
    }

    private func inferCategoryHint(merchant: String, items: [CapturedReceiptLineItem]) -> String? {
        let combined = ([merchant] + items.map { $0.name }).joined(separator: " ").lowercased()
        if ["kopi", "coffee", "starbucks", "kenangan", "janji jiwa", "fore", "tuku", "cafe"].contains(where: { combined.contains($0) }) {
            return "coffee"
        }
        if ["resto", "warung", "makan", "bakery", "burger", "pizza", "ramen", "sushi", "ayam"].contains(where: { combined.contains($0) }) {
            return "food"
        }
        if ["indomaret", "alfamart", "superindo", "hypermart", "tokopedia", "shopee"].contains(where: { combined.contains($0) }) {
            return "shopping"
        }
        if ["apotek", "kimia farma", "guardian", "klinik", "hospital"].contains(where: { combined.contains($0) }) {
            return "health"
        }
        if ["pertamina", "shell", "spbu", "parkir", "grab", "gojek"].contains(where: { combined.contains($0) }) {
            return "transport"
        }
        return "otherExpense"
    }

    private func looksLikeDateLine(_ line: String) -> Bool {
        SendableRegex(#"\b\d{1,2}[/\-]\d{1,2}[/\-]\d{2,4}\b|\b\d{4}[/\-]\d{2}[/\-]\d{2}\b"#)?
            .firstMatch(in: line) != nil
    }

    private func extractDate(from lines: [String]) -> Date? {
        let tzJakarta = TimeZone(identifier: "Asia/Jakarta") ?? TimeZone(secondsFromGMT: 7 * 3600)!
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = tzJakarta

        // Numeric: dd/MM/yyyy HH:mm(:ss)? or yyyy-MM-dd HH:mm(:ss)?
        let dmyRegex = SendableRegex(#"\b(\d{1,2})[/\-](\d{1,2})[/\-](\d{2,4})(?:\s+(\d{1,2}):(\d{2})(?::(\d{2}))?)?(?:\s*(WIB|WITA|WIT))?\b"#)
        let ymdRegex = SendableRegex(#"\b(\d{4})[/\-](\d{1,2})[/\-](\d{1,2})(?:\s+(\d{1,2}):(\d{2})(?::(\d{2}))?)?(?:\s*(WIB|WITA|WIT))?\b"#)
        let textMonthRegex = SendableRegex(#"(?i)\b(\d{1,2})\s+([a-z]{3,9})\s+(\d{4})(?:\s+(\d{1,2}):(\d{2})(?::(\d{2}))?)?(?:\s*(WIB|WITA|WIT))?\b"#)

        for line in lines {
            if let match = ymdRegex?.firstMatch(in: line),
               let yStr = Range(match.range(at: 1), in: line).map({ String(line[$0]) }),
               let mStr = Range(match.range(at: 2), in: line).map({ String(line[$0]) }),
               let dStr = Range(match.range(at: 3), in: line).map({ String(line[$0]) }),
               let year = Int(yStr), let month = Int(mStr), let day = Int(dStr),
               (1...12).contains(month), (1...31).contains(day) {
                let hour = Range(match.range(at: 4), in: line).flatMap { Int(line[$0]) } ?? 12
                let minute = Range(match.range(at: 5), in: line).flatMap { Int(line[$0]) } ?? 0
                let second = Range(match.range(at: 6), in: line).flatMap { Int(line[$0]) } ?? 0
                let tz = resolveIndonesianTimeZone(Range(match.range(at: 7), in: line).map { String(line[$0]) }) ?? tzJakarta
                calendar.timeZone = tz
                return calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute, second: second))
            }

            if let match = dmyRegex?.firstMatch(in: line),
               let dStr = Range(match.range(at: 1), in: line).map({ String(line[$0]) }),
               let mStr = Range(match.range(at: 2), in: line).map({ String(line[$0]) }),
               let yStr = Range(match.range(at: 3), in: line).map({ String(line[$0]) }),
               let day = Int(dStr), let month = Int(mStr), var year = Int(yStr),
               (1...12).contains(month), (1...31).contains(day) {
                if year < 100 { year += 2000 }
                let hour = Range(match.range(at: 4), in: line).flatMap { Int(line[$0]) } ?? 12
                let minute = Range(match.range(at: 5), in: line).flatMap { Int(line[$0]) } ?? 0
                let second = Range(match.range(at: 6), in: line).flatMap { Int(line[$0]) } ?? 0
                let tz = resolveIndonesianTimeZone(Range(match.range(at: 7), in: line).map { String(line[$0]) }) ?? tzJakarta
                calendar.timeZone = tz
                return calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute, second: second))
            }

            if let match = textMonthRegex?.firstMatch(in: line),
               let dStr = Range(match.range(at: 1), in: line).map({ String(line[$0]) }),
               let monStr = Range(match.range(at: 2), in: line).map({ String(line[$0]).lowercased() }),
               let yStr = Range(match.range(at: 3), in: line).map({ String(line[$0]) }),
               let day = Int(dStr), let month = Self.indonesianMonths[monStr], let year = Int(yStr),
               (1...31).contains(day) {
                let hour = Range(match.range(at: 4), in: line).flatMap { Int(line[$0]) } ?? 12
                let minute = Range(match.range(at: 5), in: line).flatMap { Int(line[$0]) } ?? 0
                let second = Range(match.range(at: 6), in: line).flatMap { Int(line[$0]) } ?? 0
                let tz = resolveIndonesianTimeZone(Range(match.range(at: 7), in: line).map { String(line[$0]) }) ?? tzJakarta
                calendar.timeZone = tz
                return calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute, second: second))
            }
        }
        return nil
    }

    private func resolveIndonesianTimeZone(_ token: String?) -> TimeZone? {
        guard let token = token?.uppercased() else { return nil }
        switch token {
        case "WIB":
            return TimeZone(identifier: "Asia/Jakarta") ?? TimeZone(secondsFromGMT: 7 * 3600)
        case "WITA":
            return TimeZone(identifier: "Asia/Makassar") ?? TimeZone(secondsFromGMT: 8 * 3600)
        case "WIT":
            return TimeZone(identifier: "Asia/Jayapura") ?? TimeZone(secondsFromGMT: 9 * 3600)
        default:
            return nil
        }
    }
}

/// Camera / OCR authorization result with graceful manual-entry fallback guidance.
public enum ReceiptCameraFallback: Sendable, Equatable {
    case authorized
    case manualEntryFallback(reason: String)
}

#if canImport(Vision)
/// On-device `VNRecognizeTextRequest` adapter keeping all receipt pixels on-device.
public struct VisionReceiptOCRAdapter: Sendable {
    public init() {}

    /// Extracts text lines from a `CGImage` using accurate on-device Vision OCR (`id-ID` / `en-US`).
    public func recognizeTextLines(from cgImage: CGImage) throws -> [String] {
        var recognizedLines: [String] = []
        var recognitionError: Error?

        let request = VNRecognizeTextRequest { req, error in
            if let error {
                recognitionError = error
                return
            }
            guard let observations = req.results as? [VNRecognizedTextObservation] else { return }
            recognizedLines = observations.compactMap { $0.topCandidates(1).first?.string }
        }
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        request.recognitionLanguages = ["id-ID", "en-US"]

        let handler = VNImageRequestHandler(cgImage: cgImage, options: [:])
        try handler.perform([request])
        if let recognitionError {
            throw recognitionError
        }
        return recognizedLines
    }
}
#endif

#if canImport(VisionKit) && os(iOS)
/// Checks whether live VisionKit document/data scanning is supported on the current device.
public enum VisionKitScannerCapability: Sendable {
    @MainActor
    public static func evaluateAvailability() -> ReceiptCameraFallback {
        if DataScannerViewController.isSupported && DataScannerViewController.isAvailable {
            return .authorized
        }
        return .manualEntryFallback(
            reason: "Pemindai kamera tidak tersedia atau izin kamera ditolak. Pilih foto struk dari Galeri atau masukkan transaksi secara manual."
        )
    }
}
#endif
