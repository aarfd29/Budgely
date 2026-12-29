import Foundation
import CoreContracts
#if canImport(Speech)
import Speech
#endif

/// Known Indonesian bank, e-wallet, and cash institution alias entry.
private struct InstitutionAlias: Sendable {
    let canonicalCode: String
    let patterns: [String]
}

/// Deterministic Indonesian & English Voice/Chat NLP parser producing `CapturedTransactionDraft`.
///
/// Supports conversational slang (`"kopi 35rb pakai gopay"`, `"tf 500k bca ke ovo"`,
/// `"gaji 8jt masuk mandiri"`, `"refund 150k ke dana"`, `"coffee $4.50 with bca"`) and
/// recognizes 13+ Indonesian banks, e-wallets, and cash accounts.
public struct VoiceChatNLPParser: Sendable {
    private static let institutions: [InstitutionAlias] = [
        InstitutionAlias(canonicalCode: "shopeepay", patterns: ["shopeepay", "shopee pay", "spay"]),
        InstitutionAlias(canonicalCode: "seabank", patterns: ["seabank", "sea bank"]),
        InstitutionAlias(canonicalCode: "linkaja", patterns: ["linkaja", "link aja"]),
        InstitutionAlias(canonicalCode: "mandiri", patterns: ["mandiri", "livin'", "livin"]),
        InstitutionAlias(canonicalCode: "permata", patterns: ["permata bank", "permatame", "permata"]),
        InstitutionAlias(canonicalCode: "jenius", patterns: ["jenius", "btpn"]),
        InstitutionAlias(canonicalCode: "gopay", patterns: ["gopay", "go-pay", "go pay"]),
        InstitutionAlias(canonicalCode: "jago", patterns: ["bank jago", "jago"]),
        InstitutionAlias(canonicalCode: "dana", patterns: ["dana"]),
        InstitutionAlias(canonicalCode: "ovo", patterns: ["ovo"]),
        InstitutionAlias(canonicalCode: "bca", patterns: ["bca", "m-bca", "mybca", "klikbca"]),
        InstitutionAlias(canonicalCode: "bri", patterns: ["brimo", "bri"]),
        InstitutionAlias(canonicalCode: "bni", patterns: ["wondr", "bni"]),
        InstitutionAlias(canonicalCode: "cash", patterns: ["tunai", "cash", "dompet"]),
    ]

    private static let transferKeywords: [String] = [
        "transfer", "top up", "topup", "top-up", "pindah saldo", "tarik tunai", "tf", "kirim ke", "send to", "move",
    ]

    private static let incomeKeywords: [String] = [
        "gaji", "salary", "payroll", "bonus", "thr", "terima", "received", "receive", "refund",
        "cashback", "dividen", "dividend", "bunga", "interest", "pendapatan", "pemasukan",
        "income", "reimburse", "komisi", "freelance", "masuk",
    ]

    private static let categoryRules: [(category: String, keywords: [String])] = [
        ("coffee", ["kopi", "coffee", "latte", "espresso", "americano", "cappuccino", "starbucks", "kenangan", "janji jiwa", "tuku", "fore", "cafe", "kafe"]),
        ("food", ["makan", "lunch", "dinner", "breakfast", "sarapan", "bakso", "nasi", "ayam", "mie", "sate", "resto", "warung", "gofood", "grabfood", "shopeefood", "food", "snack", "roti", "minum", "boba", "tea", "teh"]),
        ("transport", ["gojek", "goride", "gocar", "grab", "grabcar", "grabbike", "mrt", "krl", "commuter", "transjakarta", "bensin", "pertamina", "shell", "spbu", "parkir", "parking", "tol", "toll", "taxi", "taksi", "uber", "ojek", "bus", "kereta", "tiket"]),
        ("bills", ["listrik", "pln", "token", "air", "pdam", "internet", "indihome", "wifi", "biznet", "pulsa", "paket data", "telkomsel", "xl", "indosat", "bpjs", "sewa", "rent", "tagihan", "bill", "bills", "kos", "iuran"]),
        ("shopping", ["belanja", "shopping", "tokopedia", "tokped", "shopee", "lazada", "blibli", "indomaret", "alfamart", "supermarket", "hypermart", "transmart", "uniqlo", "zara", "baju", "sepatu", "groceries"]),
        ("health", ["obat", "apotek", "kimia farma", "guardian", "dokter", "doctor", "rs", "rumah sakit", "klinik", "clinic", "hospital", "gym", "fitness", "vitamin", "sehat"]),
        ("entertainment", ["nonton", "bioskop", "xxi", "cgv", "cinema", "netflix", "spotify", "disney", "youtube", "game", "steam", "konser", "concert", "liburan", "hotel"]),
        ("salary", ["gaji", "salary", "payroll", "bonus", "thr", "freelance", "komisi"]),
        ("refund", ["refund", "cashback", "reimburse"]),
    ]

    private static let stopwords: Set<String> = [
        "pakai", "pake", "via", "dari", "ke", "di", "masuk", "using", "with", "from", "to", "into", "by",
        "transfer", "tf", "top", "up", "topup", "beli", "bayar", "paid", "pay", "spent", "spend",
        "buat", "untuk", "for", "at", "on", "the", "a", "an", "sebesar", "senilai", "uang", "saldo",
        "->", "→",
    ]

    public init() {}

    /// Parses a voice transcript or chat message into a redacted, fingerprinted `CapturedTransactionDraft`.
    public func parse(
        _ text: String,
        userID: UUID,
        channel: CaptureChannel = .chatNLP,
        defaultCurrency: Currency = .idr,
        occurredAt: Date = Date(),
        sourceAccountID: UUID? = nil,
        destinationAccountID: UUID? = nil
    ) throws -> CapturedTransactionDraft {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw CaptureError.emptyInput
        }

        let redacted = SensitiveTextRedactor.redact(trimmed)
        let amount = try IndonesianAmountParser.extractFirstAmount(from: redacted, defaultCurrency: defaultCurrency)
        let lower = redacted.lowercased()

        let intentKind = detectIntent(in: lower)
        let mentionedInstitutions = findInstitutions(in: lower)
        let (sourceHint, destHint) = assignAccountHints(
            lower: lower,
            intentKind: intentKind,
            institutions: mentionedInstitutions
        )

        let categoryHint = inferCategoryHint(lower: lower, intentKind: intentKind)
        let merchant = extractMerchant(
            original: trimmed,
            matchedAmountText: amount.matchedText,
            matchedInstitutions: mentionedInstitutions.map { $0.matchedText },
            intentKind: intentKind,
            categoryHint: categoryHint
        )

        let confidenceBps = computeConfidenceBps(
            intentKind: intentKind,
            sourceHint: sourceHint,
            destHint: destHint,
            merchant: merchant,
            hasMultipleAmounts: IndonesianAmountParser.extractAllAmounts(from: redacted, defaultCurrency: defaultCurrency).count > 1
        )

        let fingerprintAccountKey = sourceAccountID?.uuidString ?? sourceHint ?? destHint ?? "unknown"
        let fingerprint = CaptureFingerprintGenerator.generate(
            accountID: fingerprintAccountKey,
            amountMinor: amount.amountMinor,
            currencyCode: amount.currency.code,
            occurredAt: occurredAt,
            merchant: merchant
        )

        return CapturedTransactionDraft(
            userID: userID,
            amountMinor: amount.amountMinor,
            currency: amount.currency,
            intentKind: intentKind,
            suggestedSourceAccountID: sourceAccountID,
            suggestedDestinationAccountID: destinationAccountID,
            sourceAccountHint: sourceHint,
            destinationAccountHint: destHint,
            categoryHint: categoryHint,
            merchant: merchant,
            note: redacted,
            occurredAt: occurredAt,
            confidenceBps: confidenceBps,
            channel: channel,
            redactedSnippet: redacted,
            externalFingerprint: fingerprint,
            status: .pendingReview
        )
    }

    // MARK: - Private Parsing Helpers

    private struct MatchedInstitution {
        let canonicalCode: String
        let matchedText: String
        let range: Range<String.Index>
    }

    private func detectIntent(in lower: String) -> CaptureIntentKind {
        // Check explicit income keywords first so "refund 150k ke dana" is income, not transfer.
        for keyword in Self.incomeKeywords {
            if containsWord(keyword, in: lower) {
                return .income
            }
        }
        for keyword in Self.transferKeywords {
            if containsWord(keyword, in: lower) {
                return .transfer
            }
        }
        return .expense
    }

    private func findInstitutions(in lower: String) -> [MatchedInstitution] {
        var matches: [MatchedInstitution] = []
        var occupied: [Range<String.Index>] = []

        for institution in Self.institutions {
            for pattern in institution.patterns {
                let escaped = NSRegularExpression.escapedPattern(for: pattern)
                guard let regex = SendableRegex(#"(?i)\b\#(escaped)\b"#) else { continue }
                for result in regex.matches(in: lower) {
                    guard let range = Range(result.range(at: 0), in: lower) else { continue }
                    if occupied.contains(where: { $0.overlaps(range) }) {
                        continue
                    }
                    occupied.append(range)
                    matches.append(
                        MatchedInstitution(
                            canonicalCode: institution.canonicalCode,
                            matchedText: String(lower[range]),
                            range: range
                        )
                    )
                }
            }
        }

        return matches.sorted { $0.range.lowerBound < $1.range.lowerBound }
    }

    private func assignAccountHints(
        lower: String,
        intentKind: CaptureIntentKind,
        institutions: [MatchedInstitution]
    ) -> (source: String?, destination: String?) {
        guard !institutions.isEmpty else {
            return (nil, nil)
        }

        switch intentKind {
        case .transfer:
            if institutions.count >= 2 {
                // Check explicit "ke <dest> dari <src>" reversed phrasing
                if let keRange = lower.range(of: "ke "),
                   let dariRange = lower.range(of: "dari "),
                   keRange.lowerBound < dariRange.lowerBound {
                    let dest = institutions.first { $0.range.lowerBound > keRange.lowerBound && $0.range.lowerBound < dariRange.lowerBound }
                    let src = institutions.first { $0.range.lowerBound > dariRange.lowerBound }
                    if let src, let dest {
                        return (src.canonicalCode, dest.canonicalCode)
                    }
                }
                return (institutions[0].canonicalCode, institutions[1].canonicalCode)
            }
            let single = institutions[0]
            let prefix = lower[..<single.range.lowerBound]
            if prefix.hasSuffix("ke ") || prefix.hasSuffix("to ") || prefix.hasSuffix("into ") {
                return (nil, single.canonicalCode)
            }
            return (single.canonicalCode, nil)

        case .income:
            // Prefer destination hint for incoming funds ("gaji 8jt masuk mandiri", "refund 150k ke dana").
            return (nil, institutions[0].canonicalCode)

        case .expense:
            return (institutions[0].canonicalCode, nil)
        }
    }

    private func inferCategoryHint(lower: String, intentKind: CaptureIntentKind) -> String? {
        if intentKind == .transfer {
            return "transfer"
        }
        for rule in Self.categoryRules {
            for keyword in rule.keywords {
                if containsWord(keyword, in: lower) {
                    return rule.category
                }
            }
        }
        switch intentKind {
        case .income:
            return "otherIncome"
        case .expense:
            return "otherExpense"
        case .transfer:
            return "transfer"
        }
    }

    private func extractMerchant(
        original: String,
        matchedAmountText: String,
        matchedInstitutions: [String],
        intentKind: CaptureIntentKind,
        categoryHint: String?
    ) -> String {
        var working = SensitiveTextRedactor.redact(original)
        if !matchedAmountText.isEmpty, let range = working.range(of: matchedAmountText, options: .caseInsensitive) {
            working.replaceSubrange(range, with: " ")
        }
        for inst in matchedInstitutions {
            let escaped = NSRegularExpression.escapedPattern(for: inst)
            if let regex = SendableRegex(#"(?i)\b\#(escaped)\b"#) {
                for match in regex.matches(in: working).reversed() {
                    if let r = Range(match.range(at: 0), in: working) {
                        working.replaceSubrange(r, with: " ")
                    }
                }
            }
        }

        let tokens = working
            .components(separatedBy: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: ",.;:")))
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { token in
                guard !token.isEmpty else { return false }
                return !Self.stopwords.contains(token.lowercased())
            }

        let joined = tokens.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        if !joined.isEmpty {
            return joined
        }
        switch intentKind {
        case .transfer:
            return "Transfer"
        case .income:
            return categoryHint?.capitalized ?? "Income"
        case .expense:
            return categoryHint?.capitalized ?? "Expense"
        }
    }

    private func computeConfidenceBps(
        intentKind: CaptureIntentKind,
        sourceHint: String?,
        destHint: String?,
        merchant: String,
        hasMultipleAmounts: Bool
    ) -> Int {
        var score = 7_500
        if hasMultipleAmounts {
            score -= 1_200
        }
        switch intentKind {
        case .transfer:
            if sourceHint != nil && destHint != nil {
                score += 2_000
            } else if sourceHint != nil || destHint != nil {
                score += 400
            } else {
                score -= 1_500
            }
        case .income:
            if destHint != nil { score += 1_500 }
            if !merchant.isEmpty && merchant != "Income" { score += 500 }
        case .expense:
            if sourceHint != nil { score += 1_200 }
            if !merchant.isEmpty && merchant != "Expense" { score += 800 }
        }
        return max(0, min(10_000, score))
    }

    private func containsWord(_ keyword: String, in lower: String) -> Bool {
        let escaped = NSRegularExpression.escapedPattern(for: keyword)
        guard let regex = SendableRegex(#"(?i)\b\#(escaped)\b"#) else {
            return lower.contains(keyword)
        }
        return regex.firstMatch(in: lower) != nil
    }
}

/// Authorization outcome for on-device speech capture with graceful manual-entry fallback.
public enum VoiceCaptureFallback: Sendable, Equatable {
    case authorized
    case manualEntryFallback(reason: String)
}

#if canImport(Speech)
/// Protocol abstracting on-device `SFSpeechRecognizer` authorization and transcription.
public protocol SpeechCaptureAuthorizing: Sendable {
    func authorizationStatus() -> SFSpeechRecognizerAuthorizationStatus
    func requestAuthorization() async -> VoiceCaptureFallback
}

/// On-device Speech framework adapter that gracefully falls back to manual entry when denied.
public struct SpeechRecognitionAdapter: SpeechCaptureAuthorizing {
    public init() {}

    public func authorizationStatus() -> SFSpeechRecognizerAuthorizationStatus {
        SFSpeechRecognizer.authorizationStatus()
    }

    public func requestAuthorization() async -> VoiceCaptureFallback {
        let status = await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { result in
                continuation.resume(returning: result)
            }
        }
        switch status {
        case .authorized:
            return .authorized
        case .denied:
            return .manualEntryFallback(
                reason: "Akses mikrofon/pengenalan suara ditolak. Silakan ketik transaksi secara manual atau aktifkan izin di Pengaturan."
            )
        case .restricted:
            return .manualEntryFallback(
                reason: "Pengenalan suara dibatasi di perangkat ini. Gunakan input manual atau catatan teks."
            )
        case .notDetermined:
            return .manualEntryFallback(
                reason: "Izin pengenalan suara belum ditentukan. Anda tetap dapat mencatat transaksi secara manual."
            )
        @unknown default:
            return .manualEntryFallback(
                reason: "Pengenalan suara tidak tersedia saat ini. Gunakan input manual."
            )
        }
    }
}
#endif
