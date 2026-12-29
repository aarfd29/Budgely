import Foundation
import CoreContracts
import BudgelyLedger
import BudgelyPersistence
import BudgelyCaptureAI

/// Typed validation errors emitted by Quick Add before ledger posting.
public enum QuickAddError: Error, Sendable, Equatable {
    case nonPositiveAmount
    case missingAccount
    case missingCategory
    case sameAccountTransfer
    case storeUnavailable
}

/// Pure-`Foundation` ViewModel driving the Center Action Quick Add detent sheet.
///
/// Uses strict overflow-safe `Int64` numpad arithmetic and constructs zero-sum
/// entries exclusively through `JournalBuilders`.
@MainActor
public final class QuickAddViewModel {
    /// Conservative upper bound preventing overflow in displays and multi-line sums.
    public static let maxInputMinor: Int64 = 999_999_999_999

    public var mode: QuickAddMode
    public var captureTab: CaptureInputTab
    public private(set) var amountMinor: Int64 = 0
    public let currency: Currency
    public var sourceAccountID: UUID?
    public var destinationAccountID: UUID?
    public var categoryAccountID: UUID?
    public var adminFeeMinor: Int64 = 0
    public var feeExpenseAccountID: UUID?
    public var note: String = ""
    public var occurredAt: Date
    public private(set) var isCommitting: Bool = false
    public private(set) var lastErrorMessage: String?
    public private(set) var parsedPreviewDraft: CapturedTransactionDraft?

    private let store: LocalFirstLedgerStore?
    private let userID: UUID
    private let nlpParser: VoiceChatNLPParser
    private let ocrParser: ReceiptOCRParser
    private let bankAlertParser: BankAlertTemplateParser

    public init(
        userID: UUID,
        store: LocalFirstLedgerStore? = nil,
        currency: Currency = .idr,
        mode: QuickAddMode = .expense,
        captureTab: CaptureInputTab = .manual,
        occurredAt: Date = Date(),
        nlpParser: VoiceChatNLPParser = VoiceChatNLPParser(),
        ocrParser: ReceiptOCRParser = ReceiptOCRParser(),
        bankAlertParser: BankAlertTemplateParser = BankAlertTemplateParser()
    ) {
        self.userID = userID
        self.store = store
        self.currency = currency
        self.mode = mode
        self.captureTab = captureTab
        self.occurredAt = occurredAt
        self.nlpParser = nlpParser
        self.ocrParser = ocrParser
        self.bankAlertParser = bankAlertParser
    }

    public var amountMoney: Money {
        Money(amountMinor: amountMinor, currency: currency)
    }

    /// Appends a single decimal digit (`0...9`) using overflow-checked `Int64` arithmetic.
    /// Rejects digits that would overflow `Int64` or exceed `maxInputMinor`.
    @discardableResult
    public func appendDigit(_ digit: Int) -> Bool {
        guard (0...9).contains(digit) else { return false }
        let (timesTen, mulOverflow) = amountMinor.multipliedReportingOverflow(by: 10)
        guard !mulOverflow else { return false }
        let (next, addOverflow) = timesTen.addingReportingOverflow(Int64(digit))
        guard !addOverflow, next <= Self.maxInputMinor else { return false }
        amountMinor = next
        lastErrorMessage = nil
        return true
    }

    /// Appends `"00"` using overflow-checked `Int64` arithmetic.
    @discardableResult
    public func appendDoubleZero() -> Bool {
        guard amountMinor > 0 else { return true }
        let (next, mulOverflow) = amountMinor.multipliedReportingOverflow(by: 100)
        guard !mulOverflow, next <= Self.maxInputMinor else { return false }
        amountMinor = next
        lastErrorMessage = nil
        return true
    }

    /// Removes the trailing digit (`amountMinor / 10`).
    public func backspace() {
        amountMinor /= 10
        lastErrorMessage = nil
    }

    /// Resets the numpad value back to zero.
    public func clear() {
        amountMinor = 0
        lastErrorMessage = nil
    }

    /// Sets an exact validated non-negative minor-unit amount (e.g., from OCR/Voice NLP draft).
    public func setAmountMinor(_ value: Int64) {
        guard value >= 0 && value <= Self.maxInputMinor else { return }
        amountMinor = value
        lastErrorMessage = nil
    }

    // MARK: - Live Auto-Capture Parsing

    /// Parses Indonesian/English conversational text into an editable preview draft.
    @discardableResult
    public func parseNLPText(
        _ text: String,
        accounts: [AccountDTO],
        referenceDate: Date = Date()
    ) -> CapturedTransactionDraft? {
        do {
            let draft = try nlpParser.parse(
                text,
                userID: userID,
                channel: .chatNLP,
                defaultCurrency: currency,
                occurredAt: referenceDate
            )
            let enriched = attachMatchedAccounts(to: draft, accounts: accounts)
            parsedPreviewDraft = enriched
            lastErrorMessage = nil
            return enriched
        } catch {
            parsedPreviewDraft = nil
            lastErrorMessage = "Teks tidak dapat dianalisis. Coba sertakan nominal, mis. \"kopi 35rb pakai gopay\"."
            return nil
        }
    }

    /// Parses multiline receipt OCR text into an editable preview draft.
    @discardableResult
    public func parseReceiptText(
        _ rawText: String,
        accounts: [AccountDTO],
        referenceDate: Date = Date()
    ) -> CapturedTransactionDraft? {
        do {
            let draft = try ocrParser.parse(
                rawText: rawText,
                userID: userID,
                channel: .ocrReceipt,
                defaultCurrency: currency,
                fallbackOccurredAt: referenceDate
            )
            let enriched = attachMatchedAccounts(to: draft, accounts: accounts)
            parsedPreviewDraft = enriched
            lastErrorMessage = nil
            return enriched
        } catch {
            parsedPreviewDraft = nil
            lastErrorMessage = "Teks struk tidak memiliki total yang terbaca."
            return nil
        }
    }

    /// Parses an Indonesian bank/e-wallet alert text (with NLP fallback) into a preview draft.
    @discardableResult
    public func parseShortcutAlert(
        _ text: String,
        accounts: [AccountDTO],
        referenceDate: Date = Date()
    ) -> CapturedTransactionDraft? {
        do {
            let draft: CapturedTransactionDraft
            do {
                draft = try bankAlertParser.parse(
                    text,
                    userID: userID,
                    occurredAt: referenceDate,
                    channel: .appleShortcut
                )
            } catch CaptureError.templateMatchFailed {
                draft = try nlpParser.parse(
                    text,
                    userID: userID,
                    channel: .appleShortcut,
                    defaultCurrency: currency,
                    occurredAt: referenceDate
                )
            }
            let enriched = attachMatchedAccounts(to: draft, accounts: accounts)
            parsedPreviewDraft = enriched
            lastErrorMessage = nil
            return enriched
        } catch {
            parsedPreviewDraft = nil
            lastErrorMessage = "Format alert tidak dikenali."
            return nil
        }
    }

    /// Applies a parsed draft directly into the editable manual confirmation form.
    public func applyCapturedDraft(_ draft: CapturedTransactionDraft, accounts: [AccountDTO]) {
        setAmountMinor(draft.amountMinor)
        occurredAt = draft.occurredAt

        let resolvedNote = draft.merchant.isEmpty ? draft.note : draft.merchant
        note = resolvedNote

        let active = accounts.filter { !$0.isArchived && $0.currency == currency }
        let assets = active.filter { $0.type == .asset }
        let expenses = active.filter { $0.type == .expense }
        let incomes = active.filter { $0.type == .income }

        switch draft.intentKind {
        case .expense:
            mode = .expense
            sourceAccountID = draft.suggestedSourceAccountID
                ?? draft.sourceAccountHint.flatMap { matchAccountID(hint: $0, in: assets) }
                ?? sourceAccountID
                ?? assets.first?.id
            categoryAccountID = draft.suggestedCategoryAccountID
                ?? draft.categoryHint.flatMap { matchCategoryID(hint: $0, in: expenses) }
                ?? categoryAccountID
                ?? expenses.first?.id
            destinationAccountID = nil

        case .income:
            mode = .income
            sourceAccountID = draft.suggestedDestinationAccountID
                ?? draft.destinationAccountHint.flatMap { matchAccountID(hint: $0, in: assets) }
                ?? sourceAccountID
                ?? assets.first?.id
            categoryAccountID = draft.suggestedCategoryAccountID
                ?? draft.categoryHint.flatMap { matchCategoryID(hint: $0, in: incomes) }
                ?? categoryAccountID
                ?? incomes.first?.id
            destinationAccountID = nil

        case .transfer:
            mode = .transfer
            let matchedSource = draft.suggestedSourceAccountID
                ?? draft.sourceAccountHint.flatMap { matchAccountID(hint: $0, in: assets) }
                ?? sourceAccountID
                ?? assets.first?.id
            sourceAccountID = matchedSource
            destinationAccountID = draft.suggestedDestinationAccountID
                ?? draft.destinationAccountHint.flatMap { matchAccountID(hint: $0, in: assets) }
                ?? assets.first(where: { $0.id != matchedSource })?.id
            categoryAccountID = nil
        }

        parsedPreviewDraft = draft
        lastErrorMessage = nil
    }

    private func attachMatchedAccounts(
        to draft: CapturedTransactionDraft,
        accounts: [AccountDTO]
    ) -> CapturedTransactionDraft {
        let active = accounts.filter { !$0.isArchived && $0.currency == draft.currency }
        let assets = active.filter { $0.type == .asset }
        let expenses = active.filter { $0.type == .expense }
        let incomes = active.filter { $0.type == .income }

        let srcID = draft.suggestedSourceAccountID
            ?? draft.sourceAccountHint.flatMap { matchAccountID(hint: $0, in: assets) }
        let dstID = draft.suggestedDestinationAccountID
            ?? draft.destinationAccountHint.flatMap { matchAccountID(hint: $0, in: assets) }
        let catID: UUID?
        switch draft.intentKind {
        case .expense:
            catID = draft.suggestedCategoryAccountID
                ?? draft.categoryHint.flatMap { matchCategoryID(hint: $0, in: expenses) }
        case .income:
            catID = draft.suggestedCategoryAccountID
                ?? draft.categoryHint.flatMap { matchCategoryID(hint: $0, in: incomes) }
        case .transfer:
            catID = nil
        }

        return CapturedTransactionDraft(
            id: draft.id,
            userID: draft.userID,
            amountMinor: draft.amountMinor,
            currency: draft.currency,
            intentKind: draft.intentKind,
            suggestedSourceAccountID: srcID,
            suggestedDestinationAccountID: dstID,
            suggestedCategoryAccountID: catID,
            sourceAccountHint: draft.sourceAccountHint,
            destinationAccountHint: draft.destinationAccountHint,
            categoryHint: draft.categoryHint,
            merchant: draft.merchant,
            note: draft.note,
            occurredAt: draft.occurredAt,
            lineItems: draft.lineItems,
            subtotalMinor: draft.subtotalMinor,
            taxMinor: draft.taxMinor,
            serviceChargeMinor: draft.serviceChargeMinor,
            discountMinor: draft.discountMinor,
            confidenceBps: draft.confidenceBps,
            channel: draft.channel,
            redactedSnippet: draft.redactedSnippet,
            externalFingerprint: draft.externalFingerprint,
            status: draft.status,
            duplicateOfEntryID: draft.duplicateOfEntryID,
            duplicateOfDraftID: draft.duplicateOfDraftID,
            createdAt: draft.createdAt
        )
    }

    private func matchAccountID(hint: String, in candidates: [AccountDTO]) -> UUID? {
        let lower = hint.lowercased()
        if let codeMatch = candidates.first(where: { $0.institutionCode?.lowercased() == lower }) {
            return codeMatch.id
        }
        return candidates.first(where: {
            $0.name.lowercased().contains(lower) || $0.subtype.rawValue.lowercased() == lower
        })?.id
    }

    private func matchCategoryID(hint: String, in candidates: [AccountDTO]) -> UUID? {
        let lower = hint.lowercased()
        if lower == "coffee", let food = candidates.first(where: { $0.subtype == .food }) {
            return food.id
        }
        if let subtypeMatch = candidates.first(where: { $0.subtype.rawValue.lowercased() == lower }) {
            return subtypeMatch.id
        }
        return candidates.first(where: { $0.name.lowercased().contains(lower) })?.id
    }

    /// Validates inputs, builds an invariant-safe `JournalDraft` via `JournalBuilders`,
    /// and atomically posts through `LocalFirstLedgerStore`.
    ///
    /// Inter-account transfers strictly move principal between `.asset` accounts (never an expense).
    public func commitTransaction(accounts: [AccountDTO]) async throws -> PostedJournalEntry {
        guard amountMinor > 0 else {
            lastErrorMessage = "Masukkan nominal lebih dari nol."
            throw QuickAddError.nonPositiveAmount
        }
        guard let store else {
            lastErrorMessage = "Store ledger tidak tersedia."
            throw QuickAddError.storeUnavailable
        }

        let accountsByID = Dictionary(
            accounts.map { ($0.id, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        let amount = Money(amountMinor: amountMinor, currency: currency)
        let trimmedNote = note.trimmingCharacters(in: .whitespacesAndNewlines)
        let source: EntrySource
        switch captureTab {
        case .manual: source = .manual
        case .ocr: source = .ocr
        case .voiceChat: source = .chat
        case .shortcut: source = .shortcut
        }

        let draft: JournalDraft
        switch mode {
        case .expense:
            guard let paymentID = sourceAccountID else {
                lastErrorMessage = "Pilih akun pembayaran."
                throw QuickAddError.missingAccount
            }
            guard let categoryID = categoryAccountID else {
                lastErrorMessage = "Pilih kategori pengeluaran."
                throw QuickAddError.missingCategory
            }
            draft = try JournalBuilders.expense(
                userID: userID,
                occurredAt: occurredAt,
                memo: trimmedNote,
                source: source,
                expenseAccountID: categoryID,
                paymentAccountID: paymentID,
                amount: amount
            )

        case .income:
            guard let destinationID = sourceAccountID else {
                lastErrorMessage = "Pilih akun tujuan pemasukan."
                throw QuickAddError.missingAccount
            }
            guard let incomeID = categoryAccountID else {
                lastErrorMessage = "Pilih kategori pemasukan."
                throw QuickAddError.missingCategory
            }
            draft = try JournalBuilders.income(
                userID: userID,
                occurredAt: occurredAt,
                memo: trimmedNote,
                source: source,
                incomeAccountID: incomeID,
                destinationAccountID: destinationID,
                amount: amount
            )

        case .transfer:
            guard let fromID = sourceAccountID, let toID = destinationAccountID else {
                lastErrorMessage = "Pilih akun asal dan akun tujuan transfer."
                throw QuickAddError.missingAccount
            }
            guard fromID != toID else {
                lastErrorMessage = "Akun asal dan tujuan transfer harus berbeda."
                throw QuickAddError.sameAccountTransfer
            }
            guard let fromAccount = accountsByID[fromID], let toAccount = accountsByID[toID] else {
                lastErrorMessage = "Akun transfer tidak ditemukan."
                throw QuickAddError.missingAccount
            }
            let feeMoney = adminFeeMinor > 0 ? Money(amountMinor: adminFeeMinor, currency: currency) : nil
            let feeAccount = feeExpenseAccountID.flatMap { accountsByID[$0] }
            draft = try JournalBuilders.transfer(
                userID: userID,
                occurredAt: occurredAt,
                memo: trimmedNote,
                source: source,
                fromAccount: fromAccount,
                toAccount: toAccount,
                amount: amount,
                adminFee: feeMoney,
                feeExpenseAccount: feeAccount
            )
        }

        isCommitting = true
        defer { isCommitting = false }
        lastErrorMessage = nil

        let posted = try await store.post(draft)
        amountMinor = 0
        adminFeeMinor = 0
        note = ""
        return posted
    }
}
