import Foundation
import CoreContracts
import BudgelyLedger
import BudgelyPersistence
import BudgelyCaptureAI

/// Pure-`Foundation` ViewModel coordinating the Staging Review Queue UI (`Transactions` sheet & `ShortcutsImportHubView`).
@MainActor
public final class StagingQueueViewModel {
    public private(set) var drafts: [CapturedTransactionDraft] = []
    public private(set) var pendingDrafts: [CapturedTransactionDraft] = []
    public private(set) var isProcessing: Bool = false
    public private(set) var lastErrorMessage: String?
    public private(set) var lastConfirmedCount: Int = 0
    public private(set) var stateVersion: Int = 0
    public var overrideSourceAccountID: [UUID: UUID] = [:]
    public var overrideDestinationAccountID: [UUID: UUID] = [:]
    public var overrideCategoryAccountID: [UUID: UUID] = [:]
    public var onStateChanged: (@MainActor () -> Void)?

    public let userID: UUID
    public let queueManager: StagingQueueManager
    private let statementImporter: StatementImporter

    public init(
        userID: UUID,
        queueManager: StagingQueueManager = StagingQueueManager(),
        statementImporter: StatementImporter = StatementImporter()
    ) {
        self.userID = userID
        self.queueManager = queueManager
        self.statementImporter = statementImporter
    }

    public var duplicateCount: Int {
        pendingDrafts.filter { $0.status == .possibleDuplicate }.count
    }

    public var lowConfidenceCount: Int {
        pendingDrafts.filter { $0.isLowConfidence }.count
    }

    public func refresh() async {
        drafts = await queueManager.allDrafts()
        pendingDrafts = await queueManager.pendingDrafts()
        notifyStateChanged()
    }

    /// Stages a single draft through deduplication & sensitive-text redaction.
    @discardableResult
    public func enqueue(
        _ draft: CapturedTransactionDraft,
        existingEntries: [PostedJournalEntry] = []
    ) async -> CapturedTransactionDraft {
        let stored = await queueManager.enqueue(draft, existingEntries: existingEntries)
        await refresh()
        return stored
    }

    /// Parses an RFC-4180 CSV statement and stages each row into the review queue with duplicate checks.
    @discardableResult
    public func enqueueImportedCSV(
        _ csvText: String,
        mapping: StatementColumnMapping,
        accountID: UUID? = nil,
        existingEntries: [PostedJournalEntry] = []
    ) async throws -> [CapturedTransactionDraft] {
        isProcessing = true
        defer { isProcessing = false }
        lastErrorMessage = nil

        do {
            let parsed = try statementImporter.importCSV(
                csvText,
                mapping: mapping,
                userID: userID,
                accountID: accountID
            )
            var staged: [CapturedTransactionDraft] = []
            for draft in parsed {
                staged.append(await queueManager.enqueue(draft, existingEntries: existingEntries))
            }
            await refresh()
            return staged
        } catch {
            lastErrorMessage = "Gagal mengimpor CSV."
            notifyStateChanged()
            throw error
        }
    }

    /// Parses an OFX statement (`<STMTTRN>`) and stages each transaction for review.
    @discardableResult
    public func enqueueImportedOFX(
        _ ofxText: String,
        defaultCurrency: Currency = .idr,
        accountID: UUID? = nil,
        existingEntries: [PostedJournalEntry] = []
    ) async throws -> [CapturedTransactionDraft] {
        isProcessing = true
        defer { isProcessing = false }
        lastErrorMessage = nil

        do {
            let parsed = try statementImporter.importOFX(
                ofxText,
                userID: userID,
                defaultCurrency: defaultCurrency,
                accountID: accountID
            )
            var staged: [CapturedTransactionDraft] = []
            for draft in parsed {
                staged.append(await queueManager.enqueue(draft, existingEntries: existingEntries))
            }
            await refresh()
            return staged
        } catch {
            lastErrorMessage = "Gagal mengimpor OFX."
            notifyStateChanged()
            throw error
        }
    }

    /// Parses text-layer PDF statement lines and stages each transaction for review.
    @discardableResult
    public func enqueueImportedPDFText(
        _ pdfText: String,
        currency: Currency = .idr,
        accountID: UUID? = nil,
        existingEntries: [PostedJournalEntry] = []
    ) async throws -> [CapturedTransactionDraft] {
        isProcessing = true
        defer { isProcessing = false }
        lastErrorMessage = nil

        do {
            let parsed = try statementImporter.importPDFText(
                pdfText,
                userID: userID,
                currency: currency,
                timezoneIdentifier: "Asia/Jakarta",
                accountID: accountID
            )
            var staged: [CapturedTransactionDraft] = []
            for draft in parsed {
                staged.append(await queueManager.enqueue(draft, existingEntries: existingEntries))
            }
            await refresh()
            return staged
        } catch {
            lastErrorMessage = "Gagal mengimpor teks PDF."
            notifyStateChanged()
            throw error
        }
    }

    public func setOverrideSourceAccountID(_ accountID: UUID?, for draftID: UUID) {
        overrideSourceAccountID[draftID] = accountID
        notifyStateChanged()
    }

    public func setOverrideDestinationAccountID(_ accountID: UUID?, for draftID: UUID) {
        overrideDestinationAccountID[draftID] = accountID
        notifyStateChanged()
    }

    public func setOverrideCategoryAccountID(_ accountID: UUID?, for draftID: UUID) {
        overrideCategoryAccountID[draftID] = accountID
        notifyStateChanged()
    }

    /// Resolves accounts for `draft`, giving explicit user overrides strict precedence over heuristics.
    public func effectiveAccounts(
        for draft: CapturedTransactionDraft,
        in accounts: [AccountDTO]
    ) -> StagingAccountResolution {
        let base = Self.resolveAccounts(for: draft, in: accounts)
        let active = accounts.filter { !$0.isArchived && $0.currency == draft.currency }

        let overrideSource = overrideSourceAccountID[draft.id].flatMap { id in active.first(where: { $0.id == id }) }
        let overrideDest = overrideDestinationAccountID[draft.id].flatMap { id in active.first(where: { $0.id == id }) }
        let overrideCat = overrideCategoryAccountID[draft.id].flatMap { id in active.first(where: { $0.id == id }) }

        switch draft.intentKind {
        case .expense:
            return StagingAccountResolution(
                sourceAccount: overrideSource ?? base.sourceAccount,
                destinationAccount: nil,
                categoryAccount: overrideCat ?? base.categoryAccount
            )
        case .income:
            return StagingAccountResolution(
                sourceAccount: nil,
                destinationAccount: overrideDest ?? overrideSource ?? base.destinationAccount,
                categoryAccount: overrideCat ?? base.categoryAccount
            )
        case .transfer:
            return StagingAccountResolution(
                sourceAccount: overrideSource ?? base.sourceAccount,
                destinationAccount: overrideDest ?? base.destinationAccount,
                categoryAccount: nil
            )
        }
    }

    /// Confirms one staged draft into `LocalFirstLedgerStore` via `JournalBuilders`.
    /// When optional account parameters are omitted, explicit per-draft overrides take precedence over heuristics.
    @discardableResult
    public func confirmDraft(
        id: UUID,
        sourceAccount: AccountDTO? = nil,
        destinationAccount: AccountDTO? = nil,
        categoryAccount: AccountDTO? = nil,
        feeExpenseAccount: AccountDTO? = nil,
        adminFeeMinor: Int64 = 0,
        accounts: [AccountDTO] = [],
        into store: LocalFirstLedgerStore
    ) async throws -> PostedJournalEntry {
        isProcessing = true
        defer { isProcessing = false }
        lastErrorMessage = nil

        let draft = pendingDrafts.first(where: { $0.id == id }) ?? drafts.first(where: { $0.id == id })
        let active = accounts.filter { !$0.isArchived }
        let overrideSource = overrideSourceAccountID[id].flatMap { oid in active.first(where: { $0.id == oid }) }
        let overrideDest = overrideDestinationAccountID[id].flatMap { oid in active.first(where: { $0.id == oid }) }
        let overrideCat = overrideCategoryAccountID[id].flatMap { oid in active.first(where: { $0.id == oid }) }
        let fallback = draft.map { Self.resolveAccounts(for: $0, in: accounts) }

        let resolvedSource = overrideSource ?? sourceAccount ?? fallback?.sourceAccount
        let resolvedDest = overrideDest ?? destinationAccount ?? fallback?.destinationAccount
        let resolvedCat = overrideCat ?? categoryAccount ?? fallback?.categoryAccount

        do {
            let posted = try await queueManager.confirmDraft(
                id: id,
                sourceAccount: resolvedSource,
                destinationAccount: resolvedDest,
                categoryAccount: resolvedCat,
                feeExpenseAccount: feeExpenseAccount,
                adminFeeMinor: adminFeeMinor,
                into: store
            )
            clearOverrides(for: id)
            lastConfirmedCount = 1
            await refresh()
            return posted
        } catch {
            lastErrorMessage = "Gagal memposting draf ke buku besar."
            notifyStateChanged()
            throw error
        }
    }

    /// Batch-confirms all pending high-confidence drafts (`>= 75%`), skipping low-confidence & duplicate drafts.
    @discardableResult
    public func confirmAllHighConfidence(
        accounts: [AccountDTO],
        into store: LocalFirstLedgerStore
    ) async -> BatchConfirmResult {
        isProcessing = true
        defer { isProcessing = false }
        lastErrorMessage = nil

        let eligibleDrafts = pendingDrafts.filter { $0.status == .pendingReview && !$0.isLowConfidence }
        var resolutionsByID: [UUID: StagingAccountResolution] = [:]
        for draft in eligibleDrafts {
            resolutionsByID[draft.id] = effectiveAccounts(for: draft, in: accounts)
        }
        let snapshotResolutions = resolutionsByID
        let eligibleIDs = eligibleDrafts.map(\.id)

        let result = await queueManager.confirmBatch(
            draftIDs: eligibleIDs,
            skipLowConfidence: true,
            resolveAccounts: { draft in
                snapshotResolutions[draft.id] ?? Self.resolveAccounts(for: draft, in: accounts)
            },
            into: store
        )
        for id in eligibleIDs where !result.failures.contains(where: { $0.draftID == id }) {
            clearOverrides(for: id)
        }
        lastConfirmedCount = result.confirmed.count
        if !result.failures.isEmpty {
            lastErrorMessage = "\(result.failures.count) draf gagal diposting."
        }
        await refresh()
        return result
    }

    /// Dismisses a staged draft without mutating the immutable ledger.
    public func dismissDraft(id: UUID) async throws {
        lastErrorMessage = nil
        do {
            _ = try await queueManager.dismiss(draftID: id)
            clearOverrides(for: id)
            await refresh()
        } catch {
            lastErrorMessage = "Gagal mengabaikan draf."
            notifyStateChanged()
            throw error
        }
    }

    private func clearOverrides(for draftID: UUID) {
        overrideSourceAccountID.removeValue(forKey: draftID)
        overrideDestinationAccountID.removeValue(forKey: draftID)
        overrideCategoryAccountID.removeValue(forKey: draftID)
    }

    /// Heuristic resolver matching draft IDs/hints against user's ledger accounts.
    public nonisolated static func resolveAccounts(
        for draft: CapturedTransactionDraft,
        in accounts: [AccountDTO]
    ) -> StagingAccountResolution {
        let active = accounts.filter { !$0.isArchived && $0.currency == draft.currency }
        let assets = active.filter { $0.type == .asset }
        let expenses = active.filter { $0.type == .expense }
        let incomes = active.filter { $0.type == .income }

        let matchedSource: AccountDTO? =
            draft.suggestedSourceAccountID.flatMap { id in active.first(where: { $0.id == id }) }
            ?? draft.sourceAccountHint.flatMap { hint in matchAccount(hint: hint, in: assets) }
            ?? assets.first

        let matchedDest: AccountDTO? =
            draft.suggestedDestinationAccountID.flatMap { id in active.first(where: { $0.id == id }) }
            ?? draft.destinationAccountHint.flatMap { hint in matchAccount(hint: hint, in: assets) }
            ?? assets.first(where: { $0.id != matchedSource?.id })

        let matchedCategory: AccountDTO?
        switch draft.intentKind {
        case .expense:
            matchedCategory =
                draft.suggestedCategoryAccountID.flatMap { id in expenses.first(where: { $0.id == id }) }
                ?? draft.categoryHint.flatMap { hint in matchCategory(hint: hint, in: expenses) }
                ?? expenses.first
        case .income:
            matchedCategory =
                draft.suggestedCategoryAccountID.flatMap { id in incomes.first(where: { $0.id == id }) }
                ?? draft.categoryHint.flatMap { hint in matchCategory(hint: hint, in: incomes) }
                ?? incomes.first
        case .transfer:
            matchedCategory = nil
        }

        switch draft.intentKind {
        case .expense:
            return StagingAccountResolution(sourceAccount: matchedSource, categoryAccount: matchedCategory)
        case .income:
            return StagingAccountResolution(destinationAccount: matchedDest ?? matchedSource, categoryAccount: matchedCategory)
        case .transfer:
            return StagingAccountResolution(sourceAccount: matchedSource, destinationAccount: matchedDest)
        }
    }

    private nonisolated static func matchAccount(hint: String, in candidates: [AccountDTO]) -> AccountDTO? {
        let lower = hint.lowercased()
        if let codeMatch = candidates.first(where: { $0.institutionCode?.lowercased() == lower }) {
            return codeMatch
        }
        return candidates.first(where: { $0.name.lowercased().contains(lower) || $0.subtype.rawValue.lowercased() == lower })
    }

    private nonisolated static func matchCategory(hint: String, in candidates: [AccountDTO]) -> AccountDTO? {
        let lower = hint.lowercased()
        if lower == "coffee" {
            if let food = candidates.first(where: { $0.subtype == .food }) {
                return food
            }
        }
        if let subtypeMatch = candidates.first(where: { $0.subtype.rawValue.lowercased() == lower }) {
            return subtypeMatch
        }
        return candidates.first(where: { $0.name.lowercased().contains(lower) })
    }

    private func notifyStateChanged() {
        stateVersion += 1
        onStateChanged?()
    }
}
