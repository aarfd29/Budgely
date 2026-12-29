import Foundation
import CoreContracts

/// Thread-safe, actor-isolated double-entry ledger engine enforcing zero-sum invariants,
/// immutability of posted entries, idempotent posting, and compensating reversals.
public actor LedgerEngine: LedgerPostingService, LedgerQueryService {
    private var accounts: [UUID: AccountDTO] = [:]
    private var accountOrder: [UUID] = []
    private var entriesByID: [UUID: PostedJournalEntry] = [:]
    private var entryOrder: [UUID] = []
    private var idempotencyIndex: [UUID: UUID] = [:]
    private var referencedAccountIDs: Set<UUID> = []

    public init() {}

    /// Registers an account or updates non-accounting metadata for an existing account.
    /// Rejects cross-user account ID reuse and prevents changing `type` or `currency`
    /// once any posted entry references the account.
    public func registerAccount(_ account: AccountDTO) throws {
        if let existing = accounts[account.id] {
            guard existing.userID == account.userID else {
                throw LedgerError.ownershipMismatch(
                    expectedUserID: existing.userID,
                    actualUserID: account.userID
                )
            }
            if referencedAccountIDs.contains(account.id) {
                guard existing.type == account.type else {
                    throw LedgerError.invalidAccountType(
                        expected: existing.type,
                        actual: account.type
                    )
                }
                guard existing.currency == account.currency else {
                    throw LedgerError.currencyMismatch(
                        expected: existing.currency.code,
                        actual: account.currency.code
                    )
                }
            }
            accounts[account.id] = account
            return
        }

        accounts[account.id] = account
        accountOrder.append(account.id)
    }

    /// Validates and atomically posts an immutable double-entry journal draft.
    ///
    /// Replaying a previously posted `idempotencyKey` for the same `userID` returns the
    /// existing entry without duplication. Direct posting of reversal entries is forbidden.
    public func post(_ draft: JournalDraft) throws -> PostedJournalEntry {
        if let existingID = idempotencyIndex[draft.idempotencyKey],
           let existingEntry = entriesByID[existingID] {
            guard existingEntry.userID == draft.userID else {
                throw LedgerError.idempotencyConflict(draft.idempotencyKey)
            }
            return existingEntry
        }

        guard draft.source != .reversal && draft.reversalOfID == nil else {
            throw LedgerError.invalidReversal(
                "Reversal entries must be created via reverse(entryID:...) rather than direct post(_:)."
            )
        }

        return try validateAndStore(
            draft,
            allowReversal: false,
            allowArchivedAccounts: false
        )
    }

    /// Reverses a posted entry using an explicit idempotency key by appending a compensating
    /// entry with opposite debit/credit sides. Original lines remain strictly immutable.
    ///
    /// Pass `reversalEntryID` when applying a remote server reversal whose ID must be preserved.
    public func reverse(
        entryID: UUID,
        reversalEntryID: UUID? = nil,
        idempotencyKey: UUID = UUIDv7.generate(),
        occurredAt: Date = Date(),
        memo: String = "Reversal"
    ) throws -> PostedJournalEntry {
        if let existingID = idempotencyIndex[idempotencyKey],
           let existingEntry = entriesByID[existingID] {
            guard existingEntry.source == .reversal,
                  existingEntry.reversalOfID == entryID else {
                throw LedgerError.idempotencyConflict(idempotencyKey)
            }
            if let explicitID = reversalEntryID, existingEntry.id != explicitID {
                throw LedgerError.idempotencyConflict(idempotencyKey)
            }
            if let original = entriesByID[entryID],
               existingEntry.userID != original.userID {
                throw LedgerError.idempotencyConflict(idempotencyKey)
            }
            return existingEntry
        }

        if let explicitID = reversalEntryID {
            guard explicitID != entryID else {
                throw LedgerError.invalidReversal("Reversal entry ID must differ from target entry ID")
            }
            guard entriesByID[explicitID] == nil else {
                throw LedgerError.duplicateEntryID(explicitID)
            }
        }

        guard let original = entriesByID[entryID] else {
            throw LedgerError.entryNotFound(entryID)
        }

        guard original.source != .reversal else {
            throw LedgerError.invalidReversal("Cannot reverse a reversal entry.")
        }

        guard original.status != .reversed else {
            throw LedgerError.alreadyReversed(entryID)
        }

        let reversalID: UUID
        if let explicitID = reversalEntryID {
            reversalID = explicitID
        } else {
            var generated = UUIDv7.generate(at: occurredAt)
            while entriesByID[generated] != nil {
                generated = UUIDv7.generate(at: occurredAt)
            }
            reversalID = generated
        }

        let compensatingDraftLines = original.lines.map { line in
            JournalLineDraft(
                accountID: line.accountID,
                side: line.side.opposite,
                amount: line.amount,
                fxSnapshot: line.fxSnapshot
            )
        }

        let reversalDraft = JournalDraft(
            id: reversalID,
            userID: original.userID,
            idempotencyKey: idempotencyKey,
            occurredAt: occurredAt,
            memo: memo,
            source: .reversal,
            reversalOfID: original.id,
            externalFingerprint: nil,
            lines: compensatingDraftLines
        )

        let reversalEntry = try validateAndStore(
            reversalDraft,
            allowReversal: true,
            allowArchivedAccounts: true
        )

        let markedOriginal = PostedJournalEntry(
            id: original.id,
            userID: original.userID,
            idempotencyKey: original.idempotencyKey,
            occurredAt: original.occurredAt,
            postedAt: original.postedAt,
            memo: original.memo,
            source: original.source,
            status: .reversed,
            reversalOfID: original.reversalOfID,
            externalFingerprint: original.externalFingerprint,
            lines: original.lines
        )

        entriesByID[original.id] = markedOriginal
        return reversalEntry
    }

    /// Protocol conformance overload generating a fresh UUIDv7 idempotency key for the reversal.
    public func reverse(
        entryID: UUID,
        reason: String,
        at date: Date
    ) throws -> PostedJournalEntry {
        try reverse(
            entryID: entryID,
            idempotencyKey: UUIDv7.generate(at: date),
            occurredAt: date,
            memo: reason
        )
    }

    // MARK: - Internal Validation & Storage

    private func validateAndStore(
        _ draft: JournalDraft,
        allowReversal: Bool,
        allowArchivedAccounts: Bool
    ) throws -> PostedJournalEntry {
        guard entriesByID[draft.id] == nil else {
            throw LedgerError.duplicateEntryID(draft.id)
        }

        if !allowReversal {
            guard draft.source != .reversal && draft.reversalOfID == nil else {
                throw LedgerError.invalidReversal(
                    "Reversal entries must be created via reverse(entryID:...) rather than direct post(_:)."
                )
            }
        }

        guard draft.lines.count >= 2 else {
            throw LedgerError.insufficientLines
        }

        var debitByCurrency: [String: Int64] = [:]
        var creditByCurrency: [String: Int64] = [:]
        var baseDebitByCurrency: [String: Int64] = [:]
        var baseCreditByCurrency: [String: Int64] = [:]

        for line in draft.lines {
            guard line.amount.amountMinor > 0 else {
                throw LedgerError.nonPositiveAmount
            }

            try Self.validateFXSnapshot(line.fxSnapshot, lineAmount: line.amount)

            guard let account = accounts[line.accountID] else {
                throw LedgerError.unknownAccount(line.accountID)
            }

            guard account.userID == draft.userID else {
                throw LedgerError.ownershipMismatch(
                    expectedUserID: draft.userID,
                    actualUserID: account.userID
                )
            }

            if !allowArchivedAccounts {
                guard !account.isArchived else {
                    throw LedgerError.archivedAccount(line.accountID)
                }
            }

            guard line.amount.currency == account.currency else {
                throw LedgerError.currencyMismatch(
                    expected: account.currency.code,
                    actual: line.amount.currency.code
                )
            }

            let code = line.amount.currency.code
            let baseCode = line.fxSnapshot.baseCurrency.code
            switch line.side {
            case .debit:
                debitByCurrency[code] = try Self.checkedAdd(
                    debitByCurrency[code] ?? 0,
                    line.amount.amountMinor
                )
                baseDebitByCurrency[baseCode] = try Self.checkedAdd(
                    baseDebitByCurrency[baseCode] ?? 0,
                    line.fxSnapshot.baseAmountMinor
                )
            case .credit:
                creditByCurrency[code] = try Self.checkedAdd(
                    creditByCurrency[code] ?? 0,
                    line.amount.amountMinor
                )
                baseCreditByCurrency[baseCode] = try Self.checkedAdd(
                    baseCreditByCurrency[baseCode] ?? 0,
                    line.fxSnapshot.baseAmountMinor
                )
            }
        }

        try Self.assertZeroSum(debits: debitByCurrency, credits: creditByCurrency)
        try Self.assertZeroSum(debits: baseDebitByCurrency, credits: baseCreditByCurrency)

        let postedAt = Date()
        let postedLines = draft.lines.map { line in
            PostedJournalLine(
                id: UUIDv7.generate(at: postedAt),
                entryID: draft.id,
                accountID: line.accountID,
                side: line.side,
                amount: line.amount,
                fxSnapshot: line.fxSnapshot
            )
        }

        let entry = PostedJournalEntry(
            id: draft.id,
            userID: draft.userID,
            idempotencyKey: draft.idempotencyKey,
            occurredAt: draft.occurredAt,
            postedAt: postedAt,
            memo: draft.memo,
            source: draft.source,
            status: .posted,
            reversalOfID: draft.reversalOfID,
            externalFingerprint: draft.externalFingerprint,
            lines: postedLines
        )

        entriesByID[entry.id] = entry
        entryOrder.append(entry.id)
        idempotencyIndex[entry.idempotencyKey] = entry.id
        for line in postedLines {
            referencedAccountIDs.insert(line.accountID)
        }

        return entry
    }

    static func validateFXSnapshot(_ snapshot: FXSnapshot, lineAmount: Money) throws {
        guard snapshot.baseAmountMinor > 0,
              !snapshot.fxRate.isNaN,
              snapshot.fxRate > 0 else {
            throw LedgerError.invalidFXSnapshot
        }

        if snapshot.baseCurrency == lineAmount.currency {
            guard snapshot.baseAmountMinor == lineAmount.amountMinor,
                  snapshot.fxRate == Decimal(1) else {
                throw LedgerError.invalidFXSnapshot
            }
        }
    }

    static func checkedAdd(_ lhs: Int64, _ rhs: Int64) throws -> Int64 {
        let (sum, overflow) = lhs.addingReportingOverflow(rhs)
        guard !overflow else {
            throw LedgerError.arithmeticOverflow
        }
        return sum
    }

    static func assertZeroSum(
        debits: [String: Int64],
        credits: [String: Int64]
    ) throws {
        let currencyCodes = Set(debits.keys).union(credits.keys).sorted()
        for code in currencyCodes {
            let totalDebit = debits[code] ?? 0
            let totalCredit = credits[code] ?? 0
            guard totalDebit == totalCredit else {
                throw LedgerError.unbalancedEntry(
                    currencyCode: code,
                    debitMinor: totalDebit,
                    creditMinor: totalCredit
                )
            }
        }
    }

    // MARK: - LedgerQueryService

    public func allAccounts() -> [AccountDTO] {
        accountOrder.compactMap { accounts[$0] }
    }

    public func allEntries() -> [PostedJournalEntry] {
        entryOrder.compactMap { entriesByID[$0] }
    }

    public func account(id: UUID) -> AccountDTO? {
        accounts[id]
    }

    public func entry(id: UUID) -> PostedJournalEntry? {
        entriesByID[id]
    }
}
