import Foundation
import CoreContracts
import BudgelyCaptureAI
#if canImport(AppIntents)
import AppIntents
#endif

/// Guided setup metadata surfaced inside Tab 4 → Sync & Import Center so users can configure
/// App Store–compliant Apple Shortcuts Automations without cross-app notification scraping.
public struct ShortcutsWizardPreset: Sendable, Equatable, Hashable, Identifiable {
    public let id: String
    public let institutionName: String
    public let institutionCode: String
    public let channelType: String
    public let triggerGuidance: String
    public let sampleAlert: String
    public let shortcutSteps: [String]

    public init(
        id: String,
        institutionName: String,
        institutionCode: String,
        channelType: String,
        triggerGuidance: String,
        sampleAlert: String,
        shortcutSteps: [String]
    ) {
        self.id = id
        self.institutionName = institutionName
        self.institutionCode = institutionCode
        self.channelType = channelType
        self.triggerGuidance = triggerGuidance
        self.sampleAlert = sampleAlert
        self.shortcutSteps = shortcutSteps
    }

    /// Guided Shortcuts Wizard presets for all 13 supported Indonesian banks and e-wallets.
    public static let allIndonesianPresets: [ShortcutsWizardPreset] = [
        ShortcutsWizardPreset(
            id: "preset_bca",
            institutionName: "BCA",
            institutionCode: "bca",
            channelType: "bank",
            triggerGuidance: "Pesan (SMS) atau Email berisi \"BCA\" dan \"Transaksi\" / \"Dana masuk\".",
            sampleAlert: "BCA: Transaksi Debit Rp 125.000,00 di KOPI KENANGAN SENOPATI pada 29/12/2026 10:15.",
            shortcutSteps: [
                "Buka aplikasi Pintasan (Shortcuts) → Automasi → +.",
                "Pilih Email atau Pesan, lalu isi kata kunci \"BCA\".",
                "Tambahkan aksi \"Catat Transaksi dari Teks\" milik Budgely.",
                "Sambungkan isi pesan ke parameter Teks Transaksi."
            ]
        ),
        ShortcutsWizardPreset(
            id: "preset_mandiri",
            institutionName: "Mandiri (Livin')",
            institutionCode: "mandiri",
            channelType: "bank",
            triggerGuidance: "Email atau SMS berisi \"Livin'\" atau \"Mandiri\".",
            sampleAlert: "Livin' by Mandiri: Pembayaran berhasil sebesar Rp 85.000 ke STARBUCKS INDONESIA.",
            shortcutSteps: [
                "Buka Pintasan → Automasi → + → Email/Pesan.",
                "Filter pengirim/subjek berisi \"Livin\" atau \"Mandiri\".",
                "Pilih aksi Budgely \"Catat Transaksi dari Teks\"."
            ]
        ),
        ShortcutsWizardPreset(
            id: "preset_bri",
            institutionName: "BRI (BRImo)",
            institutionCode: "bri",
            channelType: "bank",
            triggerGuidance: "Email atau SMS berisi \"BRImo\" atau \"BRI\".",
            sampleAlert: "BRImo: Anda telah melakukan pembayaran Rp 250.000 di INDOMARET SUDIRMAN.",
            shortcutSteps: [
                "Buka Pintasan → Automasi → + → Email/Pesan.",
                "Isi filter kata kunci \"BRImo\".",
                "Pilih aksi Budgely \"Catat Transaksi dari Teks\"."
            ]
        ),
        ShortcutsWizardPreset(
            id: "preset_bni",
            institutionName: "BNI (wondr)",
            institutionCode: "bni",
            channelType: "bank",
            triggerGuidance: "Email atau SMS berisi \"wondr\" atau \"BNI\".",
            sampleAlert: "wondr by BNI: Transaksi QRIS sebesar Rp 45.000 di WARUNG TEGAL JAYA berhasil.",
            shortcutSteps: [
                "Buka Pintasan → Automasi → + → Email/Pesan.",
                "Isi filter kata kunci \"wondr\" atau \"BNI\".",
                "Pilih aksi Budgely \"Catat Transaksi dari Teks\"."
            ]
        ),
        ShortcutsWizardPreset(
            id: "preset_jago",
            institutionName: "Bank Jago",
            institutionCode: "jago",
            channelType: "bank",
            triggerGuidance: "Email notifikasi transaksi berisi \"Bank Jago\".",
            sampleAlert: "Bank Jago: Kamu baru saja bayar Rp 67.500 ke TOKOPEDIA dari Kantong Utama.",
            shortcutSteps: [
                "Buka Pintasan → Automasi → + → Email.",
                "Filter pengirim Bank Jago.",
                "Pilih aksi Budgely \"Catat Transaksi dari Teks\"."
            ]
        ),
        ShortcutsWizardPreset(
            id: "preset_seabank",
            institutionName: "SeaBank",
            institutionCode: "seabank",
            channelType: "bank",
            triggerGuidance: "Email notifikasi transaksi berisi \"SeaBank\".",
            sampleAlert: "SeaBank: Pembayaran QRIS Rp 32.000 di ALFAMART KEMANG telah berhasil.",
            shortcutSteps: [
                "Buka Pintasan → Automasi → + → Email.",
                "Filter pengirim/subjek \"SeaBank\".",
                "Pilih aksi Budgely \"Catat Transaksi dari Teks\"."
            ]
        ),
        ShortcutsWizardPreset(
            id: "preset_jenius",
            institutionName: "Jenius",
            institutionCode: "jenius",
            channelType: "bank",
            triggerGuidance: "Email transaksi m-Card/e-Card berisi \"Jenius\".",
            sampleAlert: "Jenius: Kamu baru saja melakukan transaksi Rp 199.000 di NETFLIX.COM menggunakan m-Card.",
            shortcutSteps: [
                "Buka Pintasan → Automasi → + → Email.",
                "Filter kata kunci \"Jenius\".",
                "Pilih aksi Budgely \"Catat Transaksi dari Teks\"."
            ]
        ),
        ShortcutsWizardPreset(
            id: "preset_permata",
            institutionName: "Permata",
            institutionCode: "permata",
            channelType: "bank",
            triggerGuidance: "Email atau SMS berisi \"PermataME\" atau \"Permata\".",
            sampleAlert: "PermataME: Transaksi Debit Rp 150.000 di SUPERINDO KUNINGAN berhasil.",
            shortcutSteps: [
                "Buka Pintasan → Automasi → + → Email/Pesan.",
                "Filter kata kunci \"Permata\".",
                "Pilih aksi Budgely \"Catat Transaksi dari Teks\"."
            ]
        ),
        ShortcutsWizardPreset(
            id: "preset_gopay",
            institutionName: "GoPay",
            institutionCode: "gopay",
            channelType: "ewallet",
            triggerGuidance: "Email struk Gojek/GoPay atau input manual via Share Sheet.",
            sampleAlert: "GoPay: Pembayaran sebesar Rp 35.000 ke Fore Coffee berhasil.",
            shortcutSteps: [
                "Buka Pintasan → Automasi → + → Email.",
                "Filter kata kunci \"GoPay\".",
                "Pilih aksi Budgely \"Catat Transaksi dari Teks\"."
            ]
        ),
        ShortcutsWizardPreset(
            id: "preset_ovo",
            institutionName: "OVO",
            institutionCode: "ovo",
            channelType: "ewallet",
            triggerGuidance: "Email ringkasan transaksi OVO atau salin teks ke Shortcut.",
            sampleAlert: "OVO: Transaksi kamu sebesar Rp 48.000 di GRABFOOD telah berhasil.",
            shortcutSteps: [
                "Buka Pintasan → Automasi → + → Email.",
                "Filter kata kunci \"OVO\".",
                "Pilih aksi Budgely \"Catat Transaksi dari Teks\"."
            ]
        ),
        ShortcutsWizardPreset(
            id: "preset_dana",
            institutionName: "DANA",
            institutionCode: "dana",
            channelType: "ewallet",
            triggerGuidance: "Email bukti pembayaran DANA atau bagikan struk via Share Sheet.",
            sampleAlert: "DANA: Pembayaran Rp 25.000 ke PLN PRABAYAR berhasil!",
            shortcutSteps: [
                "Buka Pintasan → Automasi → + → Email.",
                "Filter kata kunci \"DANA\".",
                "Pilih aksi Budgely \"Catat Transaksi dari Teks\"."
            ]
        ),
        ShortcutsWizardPreset(
            id: "preset_shopeepay",
            institutionName: "ShopeePay",
            institutionCode: "shopeepay",
            channelType: "ewallet",
            triggerGuidance: "Email konfirmasi ShopeePay atau bagikan struk via Share Sheet.",
            sampleAlert: "ShopeePay: Kamu telah membayar Rp 79.000 di SHOPEE ID.",
            shortcutSteps: [
                "Buka Pintasan → Automasi → + → Email.",
                "Filter kata kunci \"ShopeePay\".",
                "Pilih aksi Budgely \"Catat Transaksi dari Teks\"."
            ]
        ),
        ShortcutsWizardPreset(
            id: "preset_linkaja",
            institutionName: "LinkAja",
            institutionCode: "linkaja",
            channelType: "ewallet",
            triggerGuidance: "Email/SMS transaksi berisi \"LinkAja\".",
            sampleAlert: "LinkAja: Transaksi kamu sebesar Rp 50.000 di PERTAMINA SPBU berhasil.",
            shortcutSteps: [
                "Buka Pintasan → Automasi → + → Email/Pesan.",
                "Filter kata kunci \"LinkAja\".",
                "Pilih aksi Budgely \"Catat Transaksi dari Teks\"."
            ]
        ),
    ]
}

/// Pure-`Foundation` handler routing text supplied by Apple Shortcuts into the Staging Review Queue.
///
/// Order: `BankAlertTemplateParser` → `VoiceChatNLPParser` fallback → `StagingQueueManager`.
/// Always redacts sensitive credentials and never posts directly to the ledger.
public actor ShortcutCaptureHandler {
    private let templateParser: BankAlertTemplateParser
    private let nlpParser: VoiceChatNLPParser
    private let stagingQueue: StagingQueueManager

    public init(
        templateParser: BankAlertTemplateParser = BankAlertTemplateParser(),
        nlpParser: VoiceChatNLPParser = VoiceChatNLPParser(),
        stagingQueue: StagingQueueManager = StagingQueueManager()
    ) {
        self.templateParser = templateParser
        self.nlpParser = nlpParser
        self.stagingQueue = stagingQueue
    }

    /// Parses incoming Shortcut alert text, redacts secrets, checks duplicates, and stages it.
    public func ingest(
        text: String,
        userID: UUID,
        occurredAt: Date = Date(),
        sourceAccountID: UUID? = nil,
        defaultCurrency: Currency = .idr,
        existingEntries: [PostedJournalEntry] = []
    ) async throws -> CapturedTransactionDraft {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            throw CaptureError.emptyInput
        }

        let parsedDraft: CapturedTransactionDraft
        do {
            parsedDraft = try templateParser.parse(
                trimmed,
                userID: userID,
                occurredAt: occurredAt,
                sourceAccountID: sourceAccountID,
                channel: .appleShortcut
            )
        } catch CaptureError.templateMatchFailed {
            parsedDraft = try nlpParser.parse(
                trimmed,
                userID: userID,
                channel: .appleShortcut,
                defaultCurrency: defaultCurrency,
                occurredAt: occurredAt,
                sourceAccountID: sourceAccountID
            )
        }

        return await stagingQueue.enqueue(parsedDraft, existingEntries: existingEntries)
    }

    /// Exposes staged drafts for inspection or confirmation flows.
    public func pendingDrafts() async -> [CapturedTransactionDraft] {
        await stagingQueue.pendingDrafts()
    }
}

/// Pure-`Foundation` App Group bridge persisting Apple Shortcuts alerts between separate
/// `Intent.perform()` invocations without depending on `BudgelyWidgets` or storing secrets.
///
/// Uses `BudgelyAppGroupConfig.sessionStateFilename` for the authenticated `activeUserID`
/// and `BudgelyAppGroupConfig.shortcutsStagingQueueFilename` for atomic JSON staging.
public actor AppGroupShortcutsBridge {
    private let containerURL: URL?
    private let templateParser: BankAlertTemplateParser
    private let nlpParser: VoiceChatNLPParser

    public init(
        containerURL: URL? = nil,
        templateParser: BankAlertTemplateParser = BankAlertTemplateParser(),
        nlpParser: VoiceChatNLPParser = VoiceChatNLPParser()
    ) {
        if let containerURL {
            self.containerURL = containerURL
        } else {
            #if canImport(Darwin)
            self.containerURL = FileManager.default.containerURL(
                forSecurityApplicationGroupIdentifier: BudgelyAppGroupConfig.suiteIdentifier
            )
            #else
            self.containerURL = nil
            #endif
        }
        self.templateParser = templateParser
        self.nlpParser = nlpParser
    }

    /// Reads the non-secret App Group session state written by the main Budgely app.
    public func readSessionState() throws -> AppGroupSessionState? {
        guard let url = sessionStateURL() else {
            return nil
        }
        guard FileManager.default.fileExists(atPath: url.path) else {
            return nil
        }
        let data = try Data(contentsOf: url)
        return try Self.makeDecoder().decode(AppGroupSessionState.self, from: data)
    }

    /// Parses, redacts, deduplicates across invocations, and atomically persists a Shortcuts alert.
    ///
    /// Throws `CaptureError.missingAccount("No authenticated App Group session")` when no
    /// authenticated session exists in the App Group — never uses a placeholder UUID.
    public func ingestAlertText(
        _ text: String,
        sourceAccountHint: String? = nil,
        defaultCurrency: Currency = .idr,
        occurredAt: Date = Date()
    ) async throws -> CapturedTransactionDraft {
        guard let session = try readSessionState(),
              let queueURL = stagingQueueURL() else {
            throw CaptureError.missingAccount("No authenticated App Group session")
        }

        let trimmedText = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedText.isEmpty else {
            throw CaptureError.emptyInput
        }

        let trimmedHint = sourceAccountHint?.trimmingCharacters(in: .whitespacesAndNewlines)
        let combined: String
        if let hint = trimmedHint, !hint.isEmpty {
            combined = "\(hint): \(trimmedText)"
        } else {
            combined = trimmedText
        }

        let parsedDraft: CapturedTransactionDraft
        do {
            parsedDraft = try templateParser.parse(
                combined,
                userID: session.activeUserID,
                occurredAt: occurredAt,
                channel: .appleShortcut
            )
        } catch CaptureError.templateMatchFailed {
            parsedDraft = try nlpParser.parse(
                combined,
                userID: session.activeUserID,
                channel: .appleShortcut,
                defaultCurrency: defaultCurrency,
                occurredAt: occurredAt
            )
        }

        let existingQueued = try loadQueuedDrafts(from: queueURL)
        let tempQueue = StagingQueueManager()
        for existing in existingQueued {
            await tempQueue.enqueue(existing)
        }

        let staged = await tempQueue.enqueue(parsedDraft)
        let updatedQueue = await tempQueue.allDrafts()
        let encoded = try Self.makeEncoder().encode(updatedQueue)
        try writeDataAtomically(encoded, to: queueURL)
        return staged
    }

    /// Drains all drafts persisted in `shortcuts_staging_queue.json` into `stagingQueue`
    /// (deduplicating against both committed entries and already-staged drafts) and clears the file atomically.
    public func drainQueuedDrafts(
        into stagingQueue: StagingQueueManager,
        existingEntries: [PostedJournalEntry] = []
    ) async throws -> [CapturedTransactionDraft] {
        guard let queueURL = stagingQueueURL() else {
            return []
        }
        let queued = try loadQueuedDrafts(from: queueURL)
        guard !queued.isEmpty else {
            return []
        }

        var enqueued: [CapturedTransactionDraft] = []
        enqueued.reserveCapacity(queued.count)
        for draft in queued {
            let staged = await stagingQueue.enqueue(draft, existingEntries: existingEntries)
            enqueued.append(staged)
        }

        let emptyData = try Self.makeEncoder().encode([CapturedTransactionDraft]())
        try writeDataAtomically(emptyData, to: queueURL)
        return enqueued
    }

    // MARK: - Helpers

    private func sessionStateURL() -> URL? {
        containerURL?.appendingPathComponent(BudgelyAppGroupConfig.sessionStateFilename)
    }

    private func stagingQueueURL() -> URL? {
        containerURL?.appendingPathComponent(BudgelyAppGroupConfig.shortcutsStagingQueueFilename)
    }

    private func loadQueuedDrafts(from url: URL) throws -> [CapturedTransactionDraft] {
        guard FileManager.default.fileExists(atPath: url.path) else {
            return []
        }
        let data = try Data(contentsOf: url)
        guard !data.isEmpty else {
            return []
        }
        return try Self.makeDecoder().decode([CapturedTransactionDraft].self, from: data)
    }

    private func writeDataAtomically(_ data: Data, to url: URL) throws {
        let directory = url.deletingLastPathComponent()
        if !FileManager.default.fileExists(atPath: directory.path) {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }
        #if os(iOS)
        try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        #else
        try data.write(to: url, options: [.atomic])
        #endif
    }

    private static func makeEncoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .custom { date, encoder in
            let formatter = ISO8601DateFormatter()
            formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            var container = encoder.singleValueContainer()
            try container.encode(formatter.string(from: date))
        }
        encoder.outputFormatting = [.sortedKeys]
        return encoder
    }

    private static func makeDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            let string = try container.decode(String.self)
            let fractional = ISO8601DateFormatter()
            fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            if let date = fractional.date(from: string) {
                return date
            }
            let standard = ISO8601DateFormatter()
            standard.formatOptions = [.withInternetDateTime]
            if let date = standard.date(from: string) {
                return date
            }
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Invalid ISO-8601 date: \(string)")
        }
        return decoder
    }
}

#if canImport(AppIntents)
/// App Store–compliant iOS 17+ App Intent for logging bank, e-wallet, SMS, email, or Wallet
/// alerts configured by the user inside **Shortcuts → Automation**.
///
/// Never performs background scraping of other apps' notifications.
public struct LogTransactionFromTextIntent: AppIntent {
    public static let title: LocalizedStringResource = "Catat Transaksi dari Teks"
    public static let description = IntentDescription(
        "Menganalisis teks alert bank, e-wallet, email, atau catatan singkat dan memasukkannya ke Antrean Tinjauan Budgely."
    )
    public static let openAppWhenRun: Bool = false

    @Parameter(title: "Teks Transaksi")
    public var alertText: String

    @Parameter(title: "Akun Sumber (Opsional)")
    public var sourceAccountHint: String?

    public init() {}

    public init(alertText: String, sourceAccountHint: String? = nil) {
        self.alertText = alertText
        self.sourceAccountHint = sourceAccountHint
    }

    public func perform() async throws -> some IntentResult & ProvidesDialog {
        let bridge = AppGroupShortcutsBridge()
        do {
            let draft = try await bridge.ingestAlertText(
                alertText,
                sourceAccountHint: sourceAccountHint
            )
            let moneyText = Money(amountMinor: draft.amountMinor, currency: draft.currency).formattedPlain
            let statusNote = draft.status == .possibleDuplicate ? " (kemungkinan duplikat)" : ""
            return .result(
                dialog: IntentDialog("Tercatat di Antrean Tinjauan: \(draft.merchant) sebesar \(moneyText)\(statusNote).")
            )
        } catch CaptureError.missingAccount {
            return .result(
                dialog: IntentDialog("Silakan buka aplikasi Budgely dan masuk terlebih dahulu sebelum mencatat transaksi via Pintasan.")
            )
        }
    }
}
#endif
