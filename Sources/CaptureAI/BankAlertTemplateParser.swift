import Foundation
import CoreContracts

/// Parses bank and e-wallet transaction alerts supplied via Apple Shortcuts automation
/// using a versioned `BankAlertTemplateCatalog`.
///
/// Covers all 13 Indonesian institutions: BCA, Mandiri (Livin'), BRI (BRImo), BNI (wondr),
/// Bank Jago, SeaBank, Jenius, Permata, GoPay, OVO, DANA, ShopeePay, and LinkAja.
public struct BankAlertTemplateParser: Sendable {
    public let catalog: BankAlertTemplateCatalog

    public init(catalog: BankAlertTemplateCatalog = Self.builtInCatalog) {
        self.catalog = catalog
    }

    /// Decodes a `BankAlertTemplateCatalog` from raw JSON `Data`.
    public static func loadCatalog(from jsonData: Data) throws -> BankAlertTemplateCatalog {
        let decoder = JSONDecoder()
        return try decoder.decode(BankAlertTemplateCatalog.self, from: jsonData)
    }

    /// Decodes a `BankAlertTemplateCatalog` from a JSON file URL.
    public static func loadCatalog(from url: URL) throws -> BankAlertTemplateCatalog {
        let data = try Data(contentsOf: url)
        return try loadCatalog(from: data)
    }

    /// Built-in fallback catalog mirroring `Resources/ParserTemplates/indonesia_bank_alert_templates.json`.
    public static let builtInCatalog = BankAlertTemplateCatalog(
        version: "1.0.0",
        templates: [
            BankAlertTemplate(
                id: "bca_debit",
                institutionName: "BCA",
                institutionCode: "bca",
                channelType: "bank",
                intentKind: .expense,
                regexPattern: #"(?i)BCA[:\s].*?(?:Debit|Pembayaran|QRIS|Transfer)\s+(?:Rp\.?\s*|IDR\s*)([\d.,]+)\s+(?:di|ke)\s+([^.\n]+?)(?:\s+pada\s+|\s+tgl\s+|\.|$)"#,
                amountGroup: 1,
                merchantGroup: 2,
                currencyCode: "IDR",
                sampleAlert: "BCA: Transaksi Debit Rp 125.000,00 di KOPI KENANGAN SENOPATI pada 29/12/2026 10:15. Saldo akhir Rp 5.400.000."
            ),
            BankAlertTemplate(
                id: "mandiri_livin",
                institutionName: "Mandiri (Livin')",
                institutionCode: "mandiri",
                channelType: "bank",
                intentKind: .expense,
                regexPattern: #"(?i)(?:Livin['’]?(?:\s+by\s+Mandiri)?|Mandiri)[:\s].*?(?:Pembayaran|Transaksi).*?(?:Rp\.?\s*|IDR\s*)([\d.,]+)\s+(?:ke|di|at)\s+([^.\n]+?)(?:\s+No\.|\s+pada\s+|\.|$)"#,
                amountGroup: 1,
                merchantGroup: 2,
                currencyCode: "IDR",
                sampleAlert: "Livin' by Mandiri: Pembayaran berhasil sebesar Rp 85.000 ke STARBUCKS INDONESIA. No. Ref 9988776655."
            ),
            BankAlertTemplate(
                id: "bri_brimo",
                institutionName: "BRI (BRImo)",
                institutionCode: "bri",
                channelType: "bank",
                intentKind: .expense,
                regexPattern: #"(?i)(?:BRImo|BRI)[:\s].*?(?:pembayaran|transaksi|transfer|pembelian)\s+(?:sebesar\s+)?(?:Rp\.?\s*|IDR\s*)([\d.,]+)\s+(?:di|ke)\s+([^.\n]+?)(?:\.|$)"#,
                amountGroup: 1,
                merchantGroup: 2,
                currencyCode: "IDR",
                sampleAlert: "BRImo: Anda telah melakukan pembayaran Rp 250.000 di INDOMARET SUDIRMAN. Hubungi BRI bila tidak dikenali."
            ),
            BankAlertTemplate(
                id: "bni_wondr",
                institutionName: "BNI (wondr)",
                institutionCode: "bni",
                channelType: "bank",
                intentKind: .expense,
                regexPattern: #"(?i)(?:wondr(?:\s+by\s+BNI)?|BNI)[:\s].*?(?:Transaksi|Pembayaran|QRIS|Transfer).*?(?:Rp\.?\s*|IDR\s*)([\d.,]+)\s+(?:di|ke)\s+([^.\n]+?)(?:\s+berhasil|\s+sukses|\s+pada\s+|\.|$)"#,
                amountGroup: 1,
                merchantGroup: 2,
                currencyCode: "IDR",
                sampleAlert: "wondr by BNI: Transaksi QRIS sebesar Rp 45.000 di WARUNG TEGAL JAYA berhasil."
            ),
            BankAlertTemplate(
                id: "jago_debit",
                institutionName: "Bank Jago",
                institutionCode: "jago",
                channelType: "bank",
                intentKind: .expense,
                regexPattern: #"(?i)(?:Bank\s+Jago|Jago)[:\s].*?(?:bayar|transaksi|transfer|pembayaran)\s+(?:sebesar\s+)?(?:Rp\.?\s*|IDR\s*)([\d.,]+)\s+(?:ke|di)\s+([^.\n]+?)(?:\s+dari\s+|\.|$)"#,
                amountGroup: 1,
                merchantGroup: 2,
                currencyCode: "IDR",
                sampleAlert: "Bank Jago: Kamu baru saja bayar Rp 67.500 ke TOKOPEDIA dari Kantong Utama."
            ),
            BankAlertTemplate(
                id: "seabank_qris",
                institutionName: "SeaBank",
                institutionCode: "seabank",
                channelType: "bank",
                intentKind: .expense,
                regexPattern: #"(?i)SeaBank[:\s].*?(?:Pembayaran|Transaksi|Transfer|QRIS).*?(?:Rp\.?\s*|IDR\s*)([\d.,]+)\s+(?:di|ke)\s+([^.\n]+?)(?:\s+telah|\s+berhasil|\s+pada\s+|\.|$)"#,
                amountGroup: 1,
                merchantGroup: 2,
                currencyCode: "IDR",
                sampleAlert: "SeaBank: Pembayaran QRIS Rp 32.000 di ALFAMART KEMANG telah berhasil."
            ),
            BankAlertTemplate(
                id: "jenius_mcard",
                institutionName: "Jenius",
                institutionCode: "jenius",
                channelType: "bank",
                intentKind: .expense,
                regexPattern: #"(?i)Jenius[:\s].*?(?:transaksi|pembayaran|transfer).*?(?:Rp\.?\s*|IDR\s*)([\d.,]+)\s+(?:di|ke)\s+(.+?)(?:\s+menggunakan\s+|\s+pada\s+|\.$|$)"#,
                amountGroup: 1,
                merchantGroup: 2,
                currencyCode: "IDR",
                sampleAlert: "Jenius: Kamu baru saja melakukan transaksi Rp 199.000 di NETFLIX.COM menggunakan m-Card."
            ),
            BankAlertTemplate(
                id: "permata_me",
                institutionName: "Permata",
                institutionCode: "permata",
                channelType: "bank",
                intentKind: .expense,
                regexPattern: #"(?i)(?:PermataME|Permata(?:\s+Bank)?)[:\s].*?(?:Transaksi|Pembayaran|Debit|QRIS).*?(?:Rp\.?\s*|IDR\s*)([\d.,]+)\s+(?:di|ke)\s+([^.\n]+?)(?:\s+berhasil|\s+sukses|\s+pada\s+|\.|$)"#,
                amountGroup: 1,
                merchantGroup: 2,
                currencyCode: "IDR",
                sampleAlert: "PermataME: Transaksi Debit Rp 150.000 di SUPERINDO KUNINGAN berhasil. Jangan bagikan OTP 123456."
            ),
            BankAlertTemplate(
                id: "gopay_payment",
                institutionName: "GoPay",
                institutionCode: "gopay",
                channelType: "ewallet",
                intentKind: .expense,
                regexPattern: #"(?i)GoPay[:\s].*?(?:Pembayaran|Bayar|Transfer).*?(?:Rp\.?\s*|IDR\s*)([\d.,]+)\s+(?:ke|di)\s+([^.\n]+?)(?:\s+berhasil|\s+sukses|\s+pada\s+|\.|$)"#,
                amountGroup: 1,
                merchantGroup: 2,
                currencyCode: "IDR",
                sampleAlert: "GoPay: Pembayaran sebesar Rp 35.000 ke Fore Coffee berhasil."
            ),
            BankAlertTemplate(
                id: "ovo_payment",
                institutionName: "OVO",
                institutionCode: "ovo",
                channelType: "ewallet",
                intentKind: .expense,
                regexPattern: #"(?i)OVO[:\s].*?(?:Transaksi|Pembayaran|Bayar).*?(?:Rp\.?\s*|IDR\s*)([\d.,]+)\s+(?:di|ke)\s+([^.\n]+?)(?:\s+telah|\s+berhasil|\s+sukses|\s+pada\s+|\.|$)"#,
                amountGroup: 1,
                merchantGroup: 2,
                currencyCode: "IDR",
                sampleAlert: "OVO: Transaksi kamu sebesar Rp 48.000 di GRABFOOD telah berhasil."
            ),
            BankAlertTemplate(
                id: "dana_payment",
                institutionName: "DANA",
                institutionCode: "dana",
                channelType: "ewallet",
                intentKind: .expense,
                regexPattern: #"(?i)DANA[:\s].*?(?:Pembayaran|Transaksi|Kirim).*?(?:Rp\.?\s*|IDR\s*)([\d.,]+)\s+(?:ke|di)\s+([^.!\n]+?)(?:\s+berhasil|\s+sukses|\s+pada\s+|[.!]|$)"#,
                amountGroup: 1,
                merchantGroup: 2,
                currencyCode: "IDR",
                sampleAlert: "DANA: Pembayaran Rp 25.000 ke PLN PRABAYAR berhasil!"
            ),
            BankAlertTemplate(
                id: "shopeepay_payment",
                institutionName: "ShopeePay",
                institutionCode: "shopeepay",
                channelType: "ewallet",
                intentKind: .expense,
                regexPattern: #"(?i)(?:ShopeePay|SPay)[:\s].*?(?:membayar|pembayaran|transaksi).*?(?:Rp\.?\s*|IDR\s*)([\d.,]+)\s+(?:di|ke)\s+([^.!\n]+?)(?:\s+berhasil|\s+telah|[.!]|$)"#,
                amountGroup: 1,
                merchantGroup: 2,
                currencyCode: "IDR",
                sampleAlert: "ShopeePay: Kamu telah membayar Rp 79.000 di SHOPEE ID. Terima kasih!"
            ),
            BankAlertTemplate(
                id: "linkaja_payment",
                institutionName: "LinkAja",
                institutionCode: "linkaja",
                channelType: "ewallet",
                intentKind: .expense,
                regexPattern: #"(?i)LinkAja[:\s].*?(?:Transaksi|Pembayaran|Bayar).*?(?:Rp\.?\s*|IDR\s*)([\d.,]+)\s+(?:di|ke)\s+([^.\n]+?)(?:\s+berhasil|\s+sukses|\s+pada\s+|\.|$)"#,
                amountGroup: 1,
                merchantGroup: 2,
                currencyCode: "IDR",
                sampleAlert: "LinkAja: Transaksi kamu sebesar Rp 50.000 di PERTAMINA SPBU berhasil."
            ),
            BankAlertTemplate(
                id: "bca_income",
                institutionName: "BCA",
                institutionCode: "bca",
                channelType: "bank",
                intentKind: .income,
                regexPattern: #"(?i)BCA[:\s].*?(?:Dana\s+masuk|Kredit|Transfer\s+masuk|CR)\s+(?:Rp\.?\s*|IDR\s*)([\d.,]+)\s+(?:dari)\s+([^.\n]+?)(?:\s+ke\s+rek(?:ening)?\s+([\d*\-]+))?(?:\.|$)"#,
                amountGroup: 1,
                merchantGroup: 2,
                counterpartyAccountGroup: 3,
                currencyCode: "IDR",
                sampleAlert: "BCA: Dana masuk Rp 8.000.000,00 dari PT MAJU BERSAMA ke rek 1234567890."
            ),
            BankAlertTemplate(
                id: "mandiri_transfer",
                institutionName: "Mandiri (Livin')",
                institutionCode: "mandiri",
                channelType: "bank",
                intentKind: .transfer,
                regexPattern: #"(?i)(?:Livin['’]?(?:\s+by\s+Mandiri)?|Mandiri)[:\s].*?Transfer\s+(?:berhasil\s+)?(?:Rp\.?\s*|IDR\s*)([\d.,]+)\s+ke\s+(?:rek(?:ening)?\s+)?([\d*\-]+)"#,
                amountGroup: 1,
                merchantGroup: nil,
                counterpartyAccountGroup: 2,
                currencyCode: "IDR",
                sampleAlert: "Livin' by Mandiri: Transfer berhasil Rp 500.000 ke rek 880812345678."
            ),
        ],
        csvPresets: [
            StatementColumnMapping(
                id: "bca_csv",
                institutionName: "BCA",
                dateColumn: "Tanggal",
                descriptionColumn: "Keterangan",
                amountColumn: "Jumlah",
                currencyCode: "IDR",
                dateFormat: "dd/MM/yyyy",
                timezoneIdentifier: "Asia/Jakarta",
                decimalSeparator: ".",
                groupingSeparator: ","
            ),
            StatementColumnMapping(
                id: "mandiri_csv",
                institutionName: "Mandiri",
                dateColumn: "Tanggal Transaksi",
                descriptionColumn: "Deskripsi",
                debitColumn: "Debit",
                creditColumn: "Kredit",
                currencyCode: "IDR",
                dateFormat: "dd/MM/yyyy HH:mm:ss",
                timezoneIdentifier: "Asia/Jakarta",
                decimalSeparator: ",",
                groupingSeparator: "."
            ),
            StatementColumnMapping(
                id: "bri_csv",
                institutionName: "BRI",
                dateColumn: "Tanggal",
                descriptionColumn: "Uraian",
                debitColumn: "Debet",
                creditColumn: "Kredit",
                currencyCode: "IDR",
                dateFormat: "yyyy-MM-dd HH:mm:ss",
                timezoneIdentifier: "Asia/Jakarta",
                decimalSeparator: ".",
                groupingSeparator: ","
            ),
            StatementColumnMapping(
                id: "gopay_csv",
                institutionName: "GoPay",
                dateColumn: "Date",
                descriptionColumn: "Description",
                amountColumn: "Amount",
                currencyCode: "IDR",
                dateFormat: "yyyy-MM-dd HH:mm",
                timezoneIdentifier: "Asia/Jakarta",
                decimalSeparator: ",",
                groupingSeparator: "."
            ),
            StatementColumnMapping(
                id: "jago_csv",
                institutionName: "Bank Jago",
                dateColumn: "Date & Time",
                descriptionColumn: "Transaction Details",
                amountColumn: "Amount",
                currencyCode: "IDR",
                dateFormat: "dd MMM yyyy HH:mm",
                timezoneIdentifier: "Asia/Jakarta",
                decimalSeparator: ".",
                groupingSeparator: ","
            ),
        ]
    )

    /// Returns the first template whose regex matches `alertText`.
    public func matchTemplate(for alertText: String) -> BankAlertTemplate? {
        for template in catalog.templates {
            guard let regex = SendableRegex(template.regexPattern) else { continue }
            if regex.firstMatch(in: alertText) != nil {
                return template
            }
        }
        return nil
    }

    /// Parses a bank/e-wallet alert text into a redacted, fingerprinted `CapturedTransactionDraft`.
    public func parse(
        _ alertText: String,
        userID: UUID,
        occurredAt: Date = Date(),
        sourceAccountID: UUID? = nil,
        channel: CaptureChannel = .appleShortcut
    ) throws -> CapturedTransactionDraft {
        let trimmed = alertText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw CaptureError.emptyInput
        }

        let redactedSnippet = SensitiveTextRedactor.redact(trimmed)

        for template in catalog.templates {
            guard let regex = SendableRegex(template.regexPattern),
                  let match = regex.firstMatch(in: trimmed) else {
                continue
            }

            guard let rawAmount = extractGroup(template.amountGroup, from: match, in: trimmed) else {
                continue
            }

            let currency = resolveCurrency(code: template.currencyCode)
            let parsedAmount = try IndonesianAmountParser.parse(rawAmount, defaultCurrency: currency)

            let rawMerchant = template.merchantGroup
                .flatMap { extractGroup($0, from: match, in: trimmed) }?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let cleanMerchant = SensitiveTextRedactor.redact(
                (rawMerchant?.isEmpty == false ? rawMerchant! : template.institutionName)
            )

            let maskedCounterparty = template.counterpartyAccountGroup
                .flatMap { extractGroup($0, from: match, in: trimmed) }
                .map { SensitiveTextRedactor.maskAccountIdentifier($0) }

            let sourceHint: String?
            let destHint: String?
            switch template.intentKind {
            case .expense:
                sourceHint = template.institutionCode
                destHint = maskedCounterparty
            case .income:
                sourceHint = maskedCounterparty
                destHint = template.institutionCode
            case .transfer:
                sourceHint = template.institutionCode
                destHint = maskedCounterparty
            }

            let fingerprintAccountKey = sourceAccountID?.uuidString ?? template.institutionCode
            let fingerprint = CaptureFingerprintGenerator.generate(
                accountID: fingerprintAccountKey,
                amountMinor: parsedAmount.amountMinor,
                currencyCode: parsedAmount.currency.code,
                occurredAt: occurredAt,
                merchant: cleanMerchant
            )

            let note = maskedCounterparty.map { "\(template.institutionName) • \($0)" } ?? template.institutionName

            return CapturedTransactionDraft(
                userID: userID,
                amountMinor: parsedAmount.amountMinor,
                currency: parsedAmount.currency,
                intentKind: template.intentKind,
                suggestedSourceAccountID: sourceAccountID,
                sourceAccountHint: sourceHint,
                destinationAccountHint: destHint,
                categoryHint: template.intentKind == .transfer ? "transfer" : (template.intentKind == .income ? "otherIncome" : "otherExpense"),
                merchant: cleanMerchant,
                note: SensitiveTextRedactor.redact(note),
                occurredAt: occurredAt,
                confidenceBps: 9_400,
                channel: channel,
                redactedSnippet: redactedSnippet,
                externalFingerprint: fingerprint,
                status: .pendingReview
            )
        }

        throw CaptureError.templateMatchFailed
    }

    /// Validates that every template in the catalog compiles and matches its own `sampleAlert`.
    /// Returns a list of validation error strings (empty when catalog is valid).
    public func validateCatalog() -> [String] {
        var errors: [String] = []
        for template in catalog.templates {
            guard let regex = SendableRegex(template.regexPattern) else {
                errors.append("Template \(template.id): invalid regex pattern.")
                continue
            }
            guard let match = regex.firstMatch(in: template.sampleAlert) else {
                errors.append("Template \(template.id): regex did not match sampleAlert.")
                continue
            }
            guard let rawAmount = extractGroup(template.amountGroup, from: match, in: template.sampleAlert) else {
                errors.append("Template \(template.id): amountGroup \(template.amountGroup) did not capture.")
                continue
            }
            let currency = resolveCurrency(code: template.currencyCode)
            do {
                let parsed = try IndonesianAmountParser.parse(rawAmount, defaultCurrency: currency)
                guard parsed.amountMinor > 0 else {
                    errors.append("Template \(template.id): parsed sample amount was non-positive.")
                    continue
                }
            } catch {
                errors.append("Template \(template.id): failed to parse amount '\(rawAmount)': \(error).")
            }
        }
        return errors
    }

    // MARK: - Helpers

    private func extractGroup(_ index: Int, from match: NSTextCheckingResult, in text: String) -> String? {
        guard index >= 0, index < match.numberOfRanges else { return nil }
        let nsRange = match.range(at: index)
        guard nsRange.location != NSNotFound, let range = Range(nsRange, in: text) else {
            return nil
        }
        return String(text[range])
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
