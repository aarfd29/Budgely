import Foundation
import CoreContracts
import BudgelyLedger
import BudgelyPersistence

/// Per-draft outcome returned by `StagingQueueManager.confirmBatch(...)`.
public struct BatchConfirmFailure: Sendable, Equatable {
    public let draftID: UUID
    public let error: CaptureError

    public init(draftID: UUID, error: CaptureError) {
        self.draftID = draftID
        self.error = error
    }
}

/// Summary of a batch confirmation attempt against `LocalFirstLedgerStore`.
public struct BatchConfirmResult: Sendable {
    public let confirmed: [PostedJournalEntry]
    public let skippedLowConfidenceIDs: [UUID]
    public let failures: [BatchConfirmFailure]

    public init(
        confirmed: [PostedJournalEntry],
        skippedLowConfidenceIDs: [UUID],
        failures: [BatchConfirmFailure]
    ) {
        self.confirmed = confirmed
        self.skippedLowConfidenceIDs = skippedLowConfidenceIDs
        self.failures = failures
    }
}

/// Account resolution bundle passed to `StagingQueueManager.confirmBatch(...)`.
public struct StagingAccountResolution: Sendable {
    public let sourceAccount: AccountDTO?
    public let destinationAccount: AccountDTO?
    public let categoryAccount: AccountDTO?
    public let feeExpenseAccount: AccountDTO?
    public let adminFeeMinor: Int64

    public init(
        sourceAccount: AccountDTO? = nil,
        destinationAccount: AccountDTO? = nil,
        categoryAccount: AccountDTO? = nil,
        feeExpenseAccount: AccountDTO? = nil,
        adminFeeMinor: Int64 = 0
    ) {
        self.sourceAccount = sourceAccount
        self.destinationAccount = destinationAccount
        self.categoryAccount = categoryAccount
        self.feeExpenseAccount = feeExpenseAccount
        self.adminFeeMinor = adminFeeMinor
    }
}

/// Thread-safe Staging Review Queue isolating all auto-capture channels from the immutable ledger.
///
/// Performs exact `externalFingerprint` AND sliding `±5-minute` (`±300s`) cross-boundary
/// duplicate detection against both committed entries and currently staged drafts.
/// Confirmed drafts always flow through `JournalBuilders` and `LocalFirstLedgerStore.post(_:)`.
public actor StagingQueueManager {
    private var draftsByID: [UUID: CapturedTransactionDraft] = [:]
    private var draftOrder: [UUID] = []
    private var inFlightDraftIDs: Set<UUID> = []

    public init() {}

    /// Enqueues a draft after defensive snippet redaction and cross-channel duplicate detection.
    ///
    /// Duplicates are NEVER silently discarded; they are flagged with `.possibleDuplicate`
    /// and linked to `duplicateOfEntryID` or `duplicateOfDraftID` for explicit user review.
    @discardableResult
    public func enqueue(
        _ draft: CapturedTransactionDraft,
        existingEntries: [PostedJournalEntry] = []
    ) -> CapturedTransactionDraft {
        let safeSnippet = SensitiveTextRedactor.redact(draft.redactedSnippet)
        let safeMerchant = SensitiveTextRedactor.redact(draft.merchant)
        let safeNote = SensitiveTextRedactor.redact(draft.note)

        var duplicateOfEntryID: UUID?
        var duplicateOfDraftID: UUID?

        // 1. Check against committed (non-reversed) journal entries.
        for entry in existingEntries where entry.status != .reversed && entry.source != .reversal {
            if let existingFP = entry.externalFingerprint, existingFP == draft.externalFingerprint {
                duplicateOfEntryID = entry.id
                break
            }
            if isSlidingWindowDuplicate(draft: draft, entry: entry) {
                duplicateOfEntryID = entry.id
                break
            }
        }

        // 2. Check against active staged drafts (pendingReview or possibleDuplicate).
        if duplicateOfEntryID == nil {
            for id in draftOrder {
                guard let staged = draftsByID[id],
                      staged.id != draft.id,
                      staged.status == .pendingReview || staged.status == .possibleDuplicate else {
                    continue
                }
                if staged.externalFingerprint == draft.externalFingerprint {
                    duplicateOfDraftID = staged.id
                    break
                }
                if isSlidingWindowDuplicate(draft: draft, staged: staged) {
                    duplicateOfDraftID = staged.id
                    break
                }
            }
        }

        let status: StagingDraftStatus = (duplicateOfEntryID != nil || duplicateOfDraftID != nil)
            ? .possibleDuplicate
            : draft.status

        let stored = CapturedTransactionDraft(
            id: draft.id,
            userID: draft.userID,
            amountMinor: draft.amountMinor,
            currency: draft.currency,
            intentKind: draft.intentKind,
            suggestedSourceAccountID: draft.suggestedSourceAccountID,
            suggestedDestinationAccountID: draft.suggestedDestinationAccountID,
            suggestedCategoryAccountID: draft.suggestedCategoryAccountID,
            sourceAccountHint: draft.sourceAccountHint,
            destinationAccountHint: draft.destinationAccountHint,
            categoryHint: draft.categoryHint,
            merchant: safeMerchant,
            note: safeNote,
            occurredAt: draft.occurredAt,
            lineItems: draft.lineItems,
            subtotalMinor: draft.subtotalMinor,
            taxMinor: draft.taxMinor,
            serviceChargeMinor: draft.serviceChargeMinor,
            discountMinor: draft.discountMinor,
            confidenceBps: draft.confidenceBps,
            channel: draft.channel,
            redactedSnippet: safeSnippet,
            externalFingerprint: draft.externalFingerprint,
            status: status,
            duplicateOfEntryID: duplicateOfEntryID,
            duplicateOfDraftID: duplicateOfDraftID,
            createdAt: draft.createdAt
        )

        if draftsByID[stored.id] == nil {
            draftOrder.append(stored.id)
        }
        draftsByID[stored.id] = stored
        return stored
    }

    public func allDrafts() -> [CapturedTransactionDraft] {
        draftOrder.compactMap { draftsByID[$0] }
    }

    public func pendingDrafts() -> [CapturedTransactionDraft] {
        draftOrder.compactMap { id in
            guard let draft = draftsByID[id],
                  draft.status == .pendingReview || draft.status == .possibleDuplicate else {
                return nil
            }
            return draft
        }
    }

    public func draft(id: UUID) -> CapturedTransactionDraft? {
        draftsByID[id]
    }

    /// Marks a staged draft as `.dismissed` without mutating the immutable ledger.
    @discardableResult
    public func dismiss(draftID: UUID) throws -> CapturedTransactionDraft {
        guard let existing = draftsByID[draftID] else {
            throw CaptureError.draftNotFound(draftID)
        }
        guard !inFlightDraftIDs.contains(draftID),
              existing.status == .pendingReview || existing.status == .possibleDuplicate else {
            throw CaptureError.draftAlreadyProcessed(draftID)
        }
        let dismissed = updatingStatus(existing, to: .dismissed)
        draftsByID[draftID] = dismissed
        return dismissed
    }

    /// Confirms a single staged draft by building a zero-sum `JournalDraft` via `JournalBuilders`
    /// and posting it atomically through `LocalFirstLedgerStore.post(_:)`.
    public func confirmDraft(
        id: UUID,
        sourceAccount: AccountDTO? = nil,
        destinationAccount: AccountDTO? = nil,
        categoryAccount: AccountDTO? = nil,
        feeExpenseAccount: AccountDTO? = nil,
        adminFeeMinor: Int64 = 0,
        into store: LocalFirstLedgerStore
    ) async throws -> PostedJournalEntry {
        guard let draft = draftsByID[id] else {
            throw CaptureError.draftNotFound(id)
        }
        guard !inFlightDraftIDs.contains(id),
              draft.status == .pendingReview || draft.status == .possibleDuplicate else {
            throw CaptureError.draftAlreadyProcessed(id)
        }
        guard draft.amountMinor > 0 else {
            throw CaptureError.invalidAmount
        }

        // Synchronously reserve draft ID before any suspension point to prevent re-entrant double-posting.
        inFlightDraftIDs.insert(id)
        defer { inFlightDraftIDs.remove(id) }

        let amount = Money(amountMinor: draft.amountMinor, currency: draft.currency)
        let memo = draft.merchant.isEmpty ? draft.note : draft.merchant

        let journalDraft: JournalDraft
        do {
            switch draft.intentKind {
            case .expense:
                guard let source = sourceAccount else {
                    throw CaptureError.missingAccount("source")
                }
                guard let category = categoryAccount else {
                    throw CaptureError.missingCategory
                }
                journalDraft = try JournalBuilders.expense(
                    userID: draft.userID,
                    idempotencyKey: draft.id,
                    occurredAt: draft.occurredAt,
                    memo: memo,
                    source: draft.entrySource,
                    externalFingerprint: draft.externalFingerprint,
                    expenseAccountID: category.id,
                    paymentAccountID: source.id,
                    amount: amount
                )

            case .income:
                guard let destination = destinationAccount else {
                    throw CaptureError.missingAccount("destination")
                }
                guard let category = categoryAccount else {
                    throw CaptureError.missingCategory
                }
                journalDraft = try JournalBuilders.income(
                    userID: draft.userID,
                    idempotencyKey: draft.id,
                    occurredAt: draft.occurredAt,
                    memo: memo,
                    source: draft.entrySource,
                    externalFingerprint: draft.externalFingerprint,
                    incomeAccountID: category.id,
                    destinationAccountID: destination.id,
                    amount: amount
                )

            case .transfer:
                guard let source = sourceAccount else {
                    throw CaptureError.missingAccount("source")
                }
                guard let destination = destinationAccount else {
                    throw CaptureError.missingAccount("destination")
                }
                let feeMoney: Money? = adminFeeMinor > 0
                    ? Money(amountMinor: adminFeeMinor, currency: draft.currency)
                    : nil
                journalDraft = try JournalBuilders.transfer(
                    userID: draft.userID,
                    idempotencyKey: draft.id,
                    occurredAt: draft.occurredAt,
                    memo: memo,
                    source: draft.entrySource,
                    externalFingerprint: draft.externalFingerprint,
                    fromAccount: source,
                    toAccount: destination,
                    amount: amount,
                    adminFee: feeMoney,
                    feeExpenseAccount: feeExpenseAccount
                )
            }
        } catch let captureError as CaptureError {
            throw captureError
        } catch let ledgerError as LedgerError {
            throw CaptureError.ledgerError(ledgerError)
        }

        let posted: PostedJournalEntry
        do {
            posted = try await store.post(journalDraft)
        } catch let ledgerError as LedgerError {
            throw CaptureError.ledgerError(ledgerError)
        }

        draftsByID[id] = updatingStatus(draft, to: .confirmed)
        return posted
    }

    /// Confirms multiple drafts in order, excluding low-confidence drafts (`< 75%`) by default.
    public func confirmBatch(
        draftIDs: [UUID],
        skipLowConfidence: Bool = true,
        resolveAccounts: @Sendable (CapturedTransactionDraft) -> StagingAccountResolution,
        into store: LocalFirstLedgerStore
    ) async -> BatchConfirmResult {
        var confirmed: [PostedJournalEntry] = []
        var skipped: [UUID] = []
        var failures: [BatchConfirmFailure] = []

        for id in draftIDs {
            guard let draft = draftsByID[id] else {
                failures.append(BatchConfirmFailure(draftID: id, error: .draftNotFound(id)))
                continue
            }
            if skipLowConfidence && draft.isLowConfidence {
                skipped.append(id)
                continue
            }
            let resolution = resolveAccounts(draft)
            do {
                let posted = try await confirmDraft(
                    id: id,
                    sourceAccount: resolution.sourceAccount,
                    destinationAccount: resolution.destinationAccount,
                    categoryAccount: resolution.categoryAccount,
                    feeExpenseAccount: resolution.feeExpenseAccount,
                    adminFeeMinor: resolution.adminFeeMinor,
                    into: store
                )
                confirmed.append(posted)
            } catch let error as CaptureError {
                failures.append(BatchConfirmFailure(draftID: id, error: error))
            } catch let error as LedgerError {
                failures.append(BatchConfirmFailure(draftID: id, error: .ledgerError(error)))
            } catch {
                failures.append(BatchConfirmFailure(draftID: id, error: .unsupportedFormat(String(describing: error))))
            }
        }

        return BatchConfirmResult(
            confirmed: confirmed,
            skippedLowConfidenceIDs: skipped,
            failures: failures
        )
    }

    // MARK: - Duplicate Detection Helpers

    private func isSlidingWindowDuplicate(draft: CapturedTransactionDraft, entry: PostedJournalEntry) -> Bool {
        guard entry.userID == draft.userID else { return false }
        guard CaptureFingerprintGenerator.isWithinDeduplicationWindow(draft.occurredAt, entry.occurredAt) else {
            return false
        }
        // Compute debit total for draft's currency across the entry lines.
        var matchingCurrencyDebitTotal: Int64 = 0
        var hasMatchingCurrencyLine = false
        for line in entry.lines where line.amount.currency == draft.currency {
            hasMatchingCurrencyLine = true
            if line.side == .debit {
                let (next, overflow) = matchingCurrencyDebitTotal.addingReportingOverflow(line.amount.amountMinor)
                if !overflow {
                    matchingCurrencyDebitTotal = next
                }
            }
        }
        guard hasMatchingCurrencyLine, matchingCurrencyDebitTotal == draft.amountMinor else {
            return false
        }

        let merchantMatch = CaptureFingerprintGenerator.merchantsMatch(draft.merchant, entry.memo)
        let accountMatch: Bool
        if let srcID = draft.suggestedSourceAccountID {
            accountMatch = entry.lines.contains { $0.accountID == srcID }
        } else {
            accountMatch = false
        }
        return merchantMatch || accountMatch
    }

    private func isSlidingWindowDuplicate(draft: CapturedTransactionDraft, staged: CapturedTransactionDraft) -> Bool {
        guard staged.userID == draft.userID else { return false }
        guard staged.currency == draft.currency, staged.amountMinor == draft.amountMinor else {
            return false
        }
        guard CaptureFingerprintGenerator.isWithinDeduplicationWindow(draft.occurredAt, staged.occurredAt) else {
            return false
        }

        let merchantMatch = CaptureFingerprintGenerator.merchantsMatch(draft.merchant, staged.merchant)
        let sameSourceAccountID: Bool
        if let lhs = draft.suggestedSourceAccountID, let rhs = staged.suggestedSourceAccountID {
            sameSourceAccountID = (lhs == rhs)
        } else {
            sameSourceAccountID = false
        }
        let sameSourceHint: Bool
        if let lhs = draft.sourceAccountHint?.lowercased(), let rhs = staged.sourceAccountHint?.lowercased() {
            sameSourceHint = !lhs.isEmpty && lhs == rhs
        } else {
            sameSourceHint = false
        }
        return merchantMatch || sameSourceAccountID || sameSourceHint
    }

    private func updatingStatus(_ draft: CapturedTransactionDraft, to status: StagingDraftStatus) -> CapturedTransactionDraft {
        CapturedTransactionDraft(
            id: draft.id,
            userID: draft.userID,
            amountMinor: draft.amountMinor,
            currency: draft.currency,
            intentKind: draft.intentKind,
            suggestedSourceAccountID: draft.suggestedSourceAccountID,
            suggestedDestinationAccountID: draft.suggestedDestinationAccountID,
            suggestedCategoryAccountID: draft.suggestedCategoryAccountID,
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
            status: status,
            duplicateOfEntryID: draft.duplicateOfEntryID,
            duplicateOfDraftID: draft.duplicateOfDraftID,
            createdAt: draft.createdAt
        )
    }
}
