import Foundation
import CoreContracts

/// Immutable snapshot of Budgely's persisted local-first ledger, outbox queue, and sync cursor.
///
/// Used when hydrating `LocalFirstLedgerStore` on cold launch so balances, history, and
/// pending offline sync mutations survive app restarts identically.
public struct PersistedLedgerSnapshot: Sendable, Equatable {
    public let accounts: [AccountDTO]
    public let entries: [PostedJournalEntry]
    public let outboxItems: [SyncOutboxItemDTO]
    public let cursor: SyncCursor?

    public init(
        accounts: [AccountDTO],
        entries: [PostedJournalEntry],
        outboxItems: [SyncOutboxItemDTO],
        cursor: SyncCursor?
    ) {
        self.accounts = accounts
        self.entries = entries
        self.outboxItems = outboxItems
        self.cursor = cursor
    }
}

/// Pure-`Foundation` durability boundary backing `LocalFirstLedgerStore`.
///
/// Implementations (such as `SwiftDataBudgelyStore` on Apple platforms) MUST commit each
/// domain record together with its matching `SyncOutboxItemDTO` in a single atomic transaction.
public protocol LedgerPersistenceBackend: Sendable {
    func loadSnapshot() async throws -> PersistedLedgerSnapshot
    func persistAccountAndOutbox(_ account: AccountDTO, outboxItem: SyncOutboxItemDTO) async throws
    func persistEntryAndOutbox(
        _ entry: PostedJournalEntry,
        reversedOriginalID: UUID?,
        outboxItem: SyncOutboxItemDTO
    ) async throws
    func persistOutboxUpdate(_ item: SyncOutboxItemDTO) async throws
    func persistSyncCursor(_ cursor: SyncCursor) async throws
    func persistRemoteDelta(
        accounts: [AccountDTO],
        entries: [PostedJournalEntry],
        reversedOriginalIDs: [UUID]
    ) async throws
}
