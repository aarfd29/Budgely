import Foundation
import CoreContracts
import BudgelyLedger

/// Pure-`Foundation` offline-first ledger store coupling `LedgerEngine` invariants with
/// an atomic durable sync outbox, sync cursor watermark, and conflict-safe delta merging.
///
/// Compiles and runs identically on Linux Swift 6 CI and Apple iOS/macOS platforms.
/// Note: `SwiftDataModels.swift` defines the iOS `@Model` disk schema; Sprint 3 will wire
/// a persistent SwiftData-backed adapter conforming to `LocalSyncStore` onto this contract.
public actor LocalFirstLedgerStore: LedgerPostingService, LedgerQueryService, LocalSyncStore {
    private let ledgerEngine: LedgerEngine
    private var outboxByID: [UUID: SyncOutboxItemDTO] = [:]
    private var outboxOrder: [UUID] = []
    private var cursor: SyncCursor?

    // Synchronous actor-owned tracking eliminating re-entrancy races and O(N) ledger scans
    private var enqueuedIdempotencyKeys: Set<UUID> = []
    private var reservedIdempotencyKeys: Set<UUID> = []
    private var knownEntryIDsByIdempotencyKey: [UUID: UUID] = [:]
    private var knownEntryIDs: Set<UUID> = []
    private var lastEnqueuedAccountSnapshot: [UUID: AccountDTO] = [:]
    private var inFlightAccountReservations: [UUID: [AccountDTO]] = [:]

    private static func makeEncoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }

    public init(ledgerEngine: LedgerEngine = LedgerEngine()) {
        self.ledgerEngine = ledgerEngine
    }

    // MARK: - LedgerPostingService

    /// Registers or updates an account and atomically enqueues `.upsertAccount` unless
    /// an identical `AccountDTO` is already stored or currently reserved in-flight.
    /// Encodes the payload BEFORE committing to `LedgerEngine`.
    public func registerAccount(_ account: AccountDTO) async throws {
        // Encode payload before any state mutation or suspension point
        let payload = try Self.makeEncoder().encode(account)

        if lastEnqueuedAccountSnapshot[account.id] == account {
            return
        }
        if inFlightAccountReservations[account.id]?.contains(account) == true {
            return
        }

        inFlightAccountReservations[account.id, default: []].append(account)
        defer {
            if var list = inFlightAccountReservations[account.id],
               let idx = list.firstIndex(of: account) {
                list.remove(at: idx)
                inFlightAccountReservations[account.id] = list.isEmpty ? nil : list
            }
        }

        try await ledgerEngine.registerAccount(account)

        lastEnqueuedAccountSnapshot[account.id] = account
        let now = account.updatedAt
        let outboxItem = SyncOutboxItemDTO(
            id: UUIDv7.generate(at: now),
            userID: account.userID,
            entityType: .account,
            entityID: account.id,
            operation: .upsertAccount,
            payloadJSON: payload,
            idempotencyKey: UUIDv7.generate(at: now),
            status: .pending,
            attemptCount: 0,
            nextRetryAt: nil,
            lastError: nil,
            createdAt: now,
            updatedAt: now
        )
        enqueue(outboxItem)
    }

    /// Validates and posts a journal draft via `LedgerEngine`, atomically enqueuing a
    /// `.postJournalEntry` outbox mutation only when a brand-new entry is created.
    ///
    /// Pre-validates JSON encoding and synchronously reserves `draft.idempotencyKey` before
    /// suspending on `ledgerEngine.post(_:)` so concurrent re-entrant calls cannot double-enqueue.
    public func post(_ draft: JournalDraft) async throws -> PostedJournalEntry {
        let alreadyKnown = knownEntryIDsByIdempotencyKey[draft.idempotencyKey] != nil
            || enqueuedIdempotencyKeys.contains(draft.idempotencyKey)

        // Pre-validate payload encoding BEFORE committing to LedgerEngine
        let candidateLines = draft.lines.map { line in
            PostedJournalLine(
                id: draft.id,
                entryID: draft.id,
                accountID: line.accountID,
                side: line.side,
                amount: line.amount,
                fxSnapshot: line.fxSnapshot
            )
        }
        let candidateEntry = PostedJournalEntry(
            id: draft.id,
            userID: draft.userID,
            idempotencyKey: draft.idempotencyKey,
            occurredAt: draft.occurredAt,
            postedAt: draft.occurredAt,
            memo: draft.memo,
            source: draft.source,
            status: .posted,
            reversalOfID: draft.reversalOfID,
            externalFingerprint: draft.externalFingerprint,
            lines: candidateLines
        )
        _ = try Self.makeEncoder().encode(candidateEntry)

        let didReserve: Bool
        if !alreadyKnown && !reservedIdempotencyKeys.contains(draft.idempotencyKey) {
            reservedIdempotencyKeys.insert(draft.idempotencyKey)
            didReserve = true
        } else {
            didReserve = false
        }

        let posted: PostedJournalEntry
        do {
            posted = try await ledgerEngine.post(draft)
        } catch {
            if didReserve {
                reservedIdempotencyKeys.remove(draft.idempotencyKey)
            }
            throw error
        }

        knownEntryIDs.insert(posted.id)
        knownEntryIDsByIdempotencyKey[posted.idempotencyKey] = posted.id

        if didReserve {
            reservedIdempotencyKeys.remove(draft.idempotencyKey)
            let isReplay = enqueuedIdempotencyKeys.contains(draft.idempotencyKey)
            if !isReplay {
                let payload = try Self.makeEncoder().encode(posted)
                enqueuedIdempotencyKeys.insert(draft.idempotencyKey)
                let now = posted.postedAt
                let outboxItem = SyncOutboxItemDTO(
                    id: UUIDv7.generate(at: now),
                    userID: posted.userID,
                    entityType: .journalEntry,
                    entityID: posted.id,
                    operation: .postJournalEntry,
                    payloadJSON: payload,
                    idempotencyKey: draft.idempotencyKey,
                    status: .pending,
                    attemptCount: 0,
                    nextRetryAt: nil,
                    lastError: nil,
                    createdAt: now,
                    updatedAt: now
                )
                enqueue(outboxItem)
            }
        }

        return posted
    }

    /// Reverses a posted entry with an explicit `idempotencyKey` (and optional `reversalEntryID`),
    /// atomically enqueuing `.reverseJournalEntry` only if this call newly created the reversal.
    public func reverse(
        entryID: UUID,
        reversalEntryID: UUID? = nil,
        idempotencyKey: UUID,
        occurredAt: Date,
        memo: String
    ) async throws -> PostedJournalEntry {
        let alreadyKnown = knownEntryIDsByIdempotencyKey[idempotencyKey] != nil
            || enqueuedIdempotencyKeys.contains(idempotencyKey)

        // Pre-validate payload encoding BEFORE committing to LedgerEngine
        let placeholderID = reversalEntryID ?? entryID
        let candidateReversal = PostedJournalEntry(
            id: placeholderID,
            userID: entryID,
            idempotencyKey: idempotencyKey,
            occurredAt: occurredAt,
            postedAt: occurredAt,
            memo: memo,
            source: .reversal,
            status: .posted,
            reversalOfID: entryID,
            externalFingerprint: nil,
            lines: []
        )
        _ = try Self.makeEncoder().encode(candidateReversal)

        let didReserve: Bool
        if !alreadyKnown && !reservedIdempotencyKeys.contains(idempotencyKey) {
            reservedIdempotencyKeys.insert(idempotencyKey)
            didReserve = true
        } else {
            didReserve = false
        }

        let reversal: PostedJournalEntry
        do {
            reversal = try await ledgerEngine.reverse(
                entryID: entryID,
                reversalEntryID: reversalEntryID,
                idempotencyKey: idempotencyKey,
                occurredAt: occurredAt,
                memo: memo
            )
        } catch {
            if didReserve {
                reservedIdempotencyKeys.remove(idempotencyKey)
            }
            throw error
        }

        knownEntryIDs.insert(reversal.id)
        knownEntryIDsByIdempotencyKey[reversal.idempotencyKey] = reversal.id

        if didReserve {
            reservedIdempotencyKeys.remove(idempotencyKey)
            let isReplay = enqueuedIdempotencyKeys.contains(idempotencyKey)
            if !isReplay {
                let payload = try Self.makeEncoder().encode(reversal)
                enqueuedIdempotencyKeys.insert(idempotencyKey)
                let now = reversal.postedAt
                let outboxItem = SyncOutboxItemDTO(
                    id: UUIDv7.generate(at: now),
                    userID: reversal.userID,
                    entityType: .journalEntry,
                    entityID: reversal.id,
                    operation: .reverseJournalEntry,
                    payloadJSON: payload,
                    idempotencyKey: idempotencyKey,
                    status: .pending,
                    attemptCount: 0,
                    nextRetryAt: nil,
                    lastError: nil,
                    createdAt: now,
                    updatedAt: now
                )
                enqueue(outboxItem)
            }
        }

        return reversal
    }

    /// Protocol conformance overload generating a fresh `UUIDv7` idempotency key.
    public func reverse(
        entryID: UUID,
        reason: String,
        at date: Date
    ) async throws -> PostedJournalEntry {
        try await reverse(
            entryID: entryID,
            reversalEntryID: nil,
            idempotencyKey: UUIDv7.generate(at: date),
            occurredAt: date,
            memo: reason
        )
    }

    // MARK: - LedgerQueryService

    public func allAccounts() async -> [AccountDTO] {
        await ledgerEngine.allAccounts()
    }

    public func allEntries() async -> [PostedJournalEntry] {
        await ledgerEngine.allEntries()
    }

    public func account(id: UUID) async -> AccountDTO? {
        await ledgerEngine.account(id: id)
    }

    public func entry(id: UUID) async -> PostedJournalEntry? {
        await ledgerEngine.entry(id: id)
    }

    // MARK: - LocalSyncStore

    /// Returns pending outbox items eligible for dispatch as of `asOf`, ordered strictly FIFO
    /// by `(createdAt, id.uuidString)`.
    public func pendingOutboxItems(asOf: Date) async -> [SyncOutboxItemDTO] {
        outboxOrder
            .compactMap { outboxByID[$0] }
            .filter { item in
                guard item.status == .pending else { return false }
                guard let nextRetryAt = item.nextRetryAt else { return true }
                return nextRetryAt <= asOf
            }
            .sorted { lhs, rhs in
                if lhs.createdAt != rhs.createdAt {
                    return lhs.createdAt < rhs.createdAt
                }
                return lhs.id.uuidString < rhs.id.uuidString
            }
    }

    public func allOutboxItems() async -> [SyncOutboxItemDTO] {
        outboxOrder.compactMap { outboxByID[$0] }
    }

    public func markOutboxInFlight(id: UUID, at: Date) async throws {
        guard let existing = outboxByID[id] else {
            throw SyncError.outboxItemNotFound(id)
        }
        outboxByID[id] = SyncOutboxItemDTO(
            id: existing.id,
            userID: existing.userID,
            entityType: existing.entityType,
            entityID: existing.entityID,
            operation: existing.operation,
            payloadJSON: existing.payloadJSON,
            idempotencyKey: existing.idempotencyKey,
            status: .inFlight,
            attemptCount: existing.attemptCount,
            nextRetryAt: existing.nextRetryAt,
            lastError: existing.lastError,
            createdAt: existing.createdAt,
            updatedAt: at
        )
    }

    public func markOutboxSynced(id: UUID, at: Date) async throws {
        guard let existing = outboxByID[id] else {
            throw SyncError.outboxItemNotFound(id)
        }
        outboxByID[id] = SyncOutboxItemDTO(
            id: existing.id,
            userID: existing.userID,
            entityType: existing.entityType,
            entityID: existing.entityID,
            operation: existing.operation,
            payloadJSON: existing.payloadJSON,
            idempotencyKey: existing.idempotencyKey,
            status: .synced,
            attemptCount: existing.attemptCount,
            nextRetryAt: nil,
            lastError: nil,
            createdAt: existing.createdAt,
            updatedAt: at
        )
    }

    public func markOutboxRetry(id: UUID, error: String, nextRetryAt: Date, at: Date) async throws {
        guard let existing = outboxByID[id] else {
            throw SyncError.outboxItemNotFound(id)
        }
        outboxByID[id] = SyncOutboxItemDTO(
            id: existing.id,
            userID: existing.userID,
            entityType: existing.entityType,
            entityID: existing.entityID,
            operation: existing.operation,
            payloadJSON: existing.payloadJSON,
            idempotencyKey: existing.idempotencyKey,
            status: .pending,
            attemptCount: existing.attemptCount + 1,
            nextRetryAt: nextRetryAt,
            lastError: error,
            createdAt: existing.createdAt,
            updatedAt: at
        )
    }

    public func markOutboxDeadLetter(id: UUID, error: String, at: Date) async throws {
        guard let existing = outboxByID[id] else {
            throw SyncError.outboxItemNotFound(id)
        }
        outboxByID[id] = SyncOutboxItemDTO(
            id: existing.id,
            userID: existing.userID,
            entityType: existing.entityType,
            entityID: existing.entityID,
            operation: existing.operation,
            payloadJSON: existing.payloadJSON,
            idempotencyKey: existing.idempotencyKey,
            status: .deadLetter,
            attemptCount: existing.attemptCount + 1,
            nextRetryAt: nil,
            lastError: error,
            createdAt: existing.createdAt,
            updatedAt: at
        )
    }

    /// Resets any items stuck in `.inFlight` back to `.pending` without incrementing `attemptCount`.
    public func resetStaleInFlightOutboxItems(at: Date) async {
        for id in outboxOrder {
            guard let existing = outboxByID[id], existing.status == .inFlight else {
                continue
            }
            outboxByID[id] = SyncOutboxItemDTO(
                id: existing.id,
                userID: existing.userID,
                entityType: existing.entityType,
                entityID: existing.entityID,
                operation: existing.operation,
                payloadJSON: existing.payloadJSON,
                idempotencyKey: existing.idempotencyKey,
                status: .pending,
                attemptCount: existing.attemptCount,
                nextRetryAt: existing.nextRetryAt,
                lastError: existing.lastError,
                createdAt: existing.createdAt,
                updatedAt: at
            )
        }
    }

    /// Resets a specific outbox item back to `.pending` (`nextRetryAt = nil`) without incrementing `attemptCount`.
    public func resetOutboxToPending(id: UUID, at: Date) async throws {
        guard let existing = outboxByID[id] else {
            throw SyncError.outboxItemNotFound(id)
        }
        outboxByID[id] = SyncOutboxItemDTO(
            id: existing.id,
            userID: existing.userID,
            entityType: existing.entityType,
            entityID: existing.entityID,
            operation: existing.operation,
            payloadJSON: existing.payloadJSON,
            idempotencyKey: existing.idempotencyKey,
            status: .pending,
            attemptCount: existing.attemptCount,
            nextRetryAt: nil,
            lastError: existing.lastError,
            createdAt: existing.createdAt,
            updatedAt: at
        )
    }

    public func syncCursor() async -> SyncCursor? {
        cursor
    }

    public func updateSyncCursor(_ cursor: SyncCursor) async {
        self.cursor = cursor
    }

    /// Merges a remote delta batch into the local ledger without re-enqueuing outbox mutations.
    ///
    /// - Accounts use **Last-Write-Wins (LWW)** by `updatedAt`; stale remotes are silently skipped.
    ///   Core accounting identity changes (`userID`, `type`, `currency`) on referenced accounts are
    ///   rejected by `LedgerEngine`.
    /// - Journal entries use **append-only immutable merge**: normal entries are validated and posted
    ///   before reversals so dependencies resolve cleanly, and `remoteReversal.id` is preserved 1:1.
    public func applyRemoteDelta(_ batch: RemoteDeltaBatch) async throws {
        // 1. Merge accounts with LWW by updatedAt
        for remoteAccount in batch.accounts {
            if let existing = await ledgerEngine.account(id: remoteAccount.id) {
                guard existing.userID == remoteAccount.userID else {
                    throw LedgerError.ownershipMismatch(
                        expectedUserID: existing.userID,
                        actualUserID: remoteAccount.userID
                    )
                }
                guard remoteAccount.updatedAt > existing.updatedAt else {
                    continue
                }
            }
            try await ledgerEngine.registerAccount(remoteAccount)
            lastEnqueuedAccountSnapshot[remoteAccount.id] = remoteAccount
        }

        // 2. Partition entries so normal postings always apply before reversals
        let normalEntries = batch.entries.filter { $0.source != .reversal && $0.reversalOfID == nil }
        let reversalEntries = batch.entries.filter { $0.source == .reversal || $0.reversalOfID != nil }

        for remoteEntry in normalEntries {
            if knownEntryIDs.contains(remoteEntry.id)
                || knownEntryIDsByIdempotencyKey[remoteEntry.idempotencyKey] != nil
            {
                continue
            }

            let draft = JournalDraft(
                id: remoteEntry.id,
                userID: remoteEntry.userID,
                idempotencyKey: remoteEntry.idempotencyKey,
                occurredAt: remoteEntry.occurredAt,
                memo: remoteEntry.memo,
                source: remoteEntry.source,
                reversalOfID: nil,
                externalFingerprint: remoteEntry.externalFingerprint,
                lines: remoteEntry.lines.map { line in
                    JournalLineDraft(
                        accountID: line.accountID,
                        side: line.side,
                        amount: line.amount,
                        fxSnapshot: line.fxSnapshot
                    )
                }
            )
            let posted = try await ledgerEngine.post(draft)
            knownEntryIDs.insert(posted.id)
            knownEntryIDsByIdempotencyKey[posted.idempotencyKey] = posted.id
        }

        for remoteReversal in reversalEntries {
            if knownEntryIDs.contains(remoteReversal.id)
                || knownEntryIDsByIdempotencyKey[remoteReversal.idempotencyKey] != nil
            {
                continue
            }

            guard let originalID = remoteReversal.reversalOfID else {
                throw LedgerError.invalidReversal("Remote reversal \(remoteReversal.id) is missing reversalOfID.")
            }

            if let localOriginal = await ledgerEngine.entry(id: originalID),
               localOriginal.status == .reversed
            {
                continue
            }

            let reversal = try await ledgerEngine.reverse(
                entryID: originalID,
                reversalEntryID: remoteReversal.id,
                idempotencyKey: remoteReversal.idempotencyKey,
                occurredAt: remoteReversal.occurredAt,
                memo: remoteReversal.memo
            )
            knownEntryIDs.insert(reversal.id)
            knownEntryIDsByIdempotencyKey[reversal.idempotencyKey] = reversal.id
        }
    }

    // MARK: - Private Helpers

    private func enqueue(_ item: SyncOutboxItemDTO) {
        outboxByID[item.id] = item
        outboxOrder.append(item.id)
    }
}
