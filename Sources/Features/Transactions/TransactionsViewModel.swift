import Foundation
import CoreContracts
import BudgelyLedger
import BudgelyPersistence

/// Pure-`Foundation` ViewModel driving Tab 2 (Transactions / Full Immutable Ledger).
@MainActor
public final class TransactionsViewModel {
    public var filter: TransactionFilter
    public var stagingCount: Int
    public private(set) var isReversing: Bool = false
    public private(set) var lastErrorMessage: String?

    private let store: LocalFirstLedgerStore?

    public init(
        store: LocalFirstLedgerStore? = nil,
        filter: TransactionFilter = .empty,
        stagingCount: Int = 0
    ) {
        self.store = store
        self.filter = filter
        self.stagingCount = max(0, stagingCount)
    }

    public func updateSearchQuery(_ query: String) {
        filter = TransactionFilter(
            searchQuery: query,
            accountID: filter.accountID,
            categoryAccountID: filter.categoryAccountID,
            entryType: filter.entryType,
            from: filter.from,
            to: filter.to
        )
    }

    public func updateEntryTypeFilter(_ entryType: EntrySource?) {
        filter = TransactionFilter(
            searchQuery: filter.searchQuery,
            accountID: filter.accountID,
            categoryAccountID: filter.categoryAccountID,
            entryType: entryType,
            from: filter.from,
            to: filter.to
        )
    }

    public func updateAccountFilter(_ accountID: UUID?) {
        filter = TransactionFilter(
            searchQuery: filter.searchQuery,
            accountID: accountID,
            categoryAccountID: filter.categoryAccountID,
            entryType: filter.entryType,
            from: filter.from,
            to: filter.to
        )
    }

    public func resetFilters() {
        filter = .empty
    }

    /// Filters and sorts ledger entries chronologically (newest first).
    public func filteredEntries(
        accounts: [AccountDTO],
        entries: [PostedJournalEntry]
    ) -> [PostedJournalEntry] {
        let accountsByID = Dictionary(
            accounts.map { ($0.id, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        let query = filter.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        return entries
            .filter { entry in
                if let entryType = filter.entryType, entry.source != entryType {
                    return false
                }
                if let from = filter.from, entry.occurredAt < from {
                    return false
                }
                if let to = filter.to, entry.occurredAt > to {
                    return false
                }
                if let accountID = filter.accountID,
                   !entry.lines.contains(where: { $0.accountID == accountID }) {
                    return false
                }
                if let categoryID = filter.categoryAccountID,
                   !entry.lines.contains(where: { $0.accountID == categoryID }) {
                    return false
                }
                if !query.isEmpty {
                    let memoMatch = entry.memo.lowercased().contains(query)
                    let accountMatch = entry.lines.contains { line in
                        guard let name = accountsByID[line.accountID]?.name else { return false }
                        return name.lowercased().contains(query)
                    }
                    let sourceMatch = entry.source.rawValue.lowercased().contains(query)
                    if !memoMatch && !accountMatch && !sourceMatch {
                        return false
                    }
                }
                return true
            }
            .sorted { lhs, rhs in
                if lhs.occurredAt != rhs.occurredAt {
                    return lhs.occurredAt > rhs.occurredAt
                }
                return lhs.id.uuidString > rhs.id.uuidString
            }
    }

    /// Returns `true` when an entry represents a pure asset-to-asset transfer (no income/expense lines).
    public func isAssetTransfer(_ entry: PostedJournalEntry, accounts: [AccountDTO]) -> Bool {
        let accountsByID = Dictionary(
            accounts.map { ($0.id, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        guard entry.source != .reversal, !entry.lines.isEmpty else { return false }
        let types = entry.lines.compactMap { accountsByID[$0.accountID]?.type }
        return types.count >= 2 && types.allSatisfy { $0 == .asset }
    }

    /// Returns the headline display amount for a ledger row (max single line amount or debit total).
    public func primaryAmount(for entry: PostedJournalEntry) -> Money? {
        guard let first = entry.lines.first else { return nil }
        let currency = first.amount.currency
        var debitTotal: Int64 = 0
        for line in entry.lines where line.side == .debit && line.amount.currency == currency {
            let (sum, overflow) = debitTotal.addingReportingOverflow(line.amount.amountMinor)
            debitTotal = overflow ? Int64.max : sum
        }
        return Money(amountMinor: debitTotal > 0 ? debitTotal : first.amount.amountMinor, currency: currency)
    }

    /// Emits an immutable compensating reversal entry — posted originals are never deleted.
    public func reverseEntry(
        entryID: UUID,
        reason: String = "Reversal dari riwayat transaksi",
        at date: Date = Date()
    ) async throws -> PostedJournalEntry {
        guard let store else {
            lastErrorMessage = "Store ledger tidak tersedia."
            throw LedgerError.entryNotFound(entryID)
        }
        isReversing = true
        defer { isReversing = false }
        lastErrorMessage = nil

        do {
            return try await store.reverse(entryID: entryID, reason: reason, at: date)
        } catch {
            lastErrorMessage = "Gagal membalik transaksi."
            throw error
        }
    }
}
