import Foundation
import CoreContracts
import BudgelyLedger
import BudgelyMotion3D

/// Account summary card snapshot rendered on the Dashboard carousel.
public struct DashboardAccountCard: Sendable, Equatable, Identifiable {
    public let id: UUID
    public let name: String
    public let type: AccountType
    public let subtype: AccountSubtype
    public let balance: Money

    public init(id: UUID, name: String, type: AccountType, subtype: AccountSubtype, balance: Money) {
        self.id = id
        self.name = name
        self.type = type
        self.subtype = subtype
        self.balance = balance
    }
}

/// Recent transaction row snapshot with exact multi-leg debit total and transfer flag.
public struct DashboardRecentRow: Sendable, Equatable, Identifiable {
    public let id: UUID
    public let entry: PostedJournalEntry
    public let primaryAmount: Money?
    public let isTransfer: Bool

    public init(id: UUID, entry: PostedJournalEntry, primaryAmount: Money?, isTransfer: Bool) {
        self.id = id
        self.entry = entry
        self.primaryAmount = primaryAmount
        self.isTransfer = isTransfer
    }
}

/// Pure-`Foundation` ViewModel driving Tab 1 (Dashboard).
///
/// Computes net worth and account balances strictly via `AccountBalanceCalculator`
/// and resolves Budi's mood via `BudiMascotController`.
@MainActor
public final class DashboardViewModel {
    public private(set) var baseCurrency: Currency
    public private(set) var netWorthMinor: Int64 = 0
    public private(set) var isBalanceHidden: Bool
    public private(set) var accountCards: [DashboardAccountCard] = []
    public private(set) var virtualCardCount: Int = 0
    public private(set) var savingsGoalProgress: Decimal = 0
    public private(set) var savingsTargetMinor: Int64 = 0
    public private(set) var savingsCurrentMinor: Int64 = 0
    public private(set) var recentEntries: [PostedJournalEntry] = []
    public private(set) var recentRows: [DashboardRecentRow] = []
    public private(set) var syncState: SyncBannerState = .idle
    public private(set) var budiState: BudiMascotState = .neutral
    public private(set) var lastErrorMessage: String?

    public init(baseCurrency: Currency = .idr, isBalanceHidden: Bool = false) {
        self.baseCurrency = baseCurrency
        self.isBalanceHidden = isBalanceHidden
    }

    public var netWorthMoney: Money {
        Money(amountMinor: netWorthMinor, currency: baseCurrency)
    }

    public func toggleBalanceVisibility() {
        isBalanceHidden.toggle()
    }

    public func setBalanceHidden(_ hidden: Bool) {
        isBalanceHidden = hidden
    }

    public func updateSyncState(_ state: SyncBannerState) {
        syncState = state
    }

    /// Recomputes all Dashboard readouts strictly from double-entry accounts & posted entries.
    public func refresh(
        accounts: [AccountDTO],
        entries: [PostedJournalEntry],
        virtualCardCount: Int = 0,
        savingsTargetMinor: Int64 = 30_000_000,
        savingsRate: Decimal = 0,
        maxBudgetUsageRatio: Decimal = 0,
        recentLimit: Int = 5
    ) {
        lastErrorMessage = nil
        self.virtualCardCount = max(0, virtualCardCount)
        self.savingsTargetMinor = max(0, savingsTargetMinor)

        do {
            let computedNetWorth = try AccountBalanceCalculator.netWorth(
                accounts: accounts,
                entries: entries,
                baseCurrency: baseCurrency,
                requireAllAccounts: false
            )
            netWorthMinor = computedNetWorth.amountMinor
        } catch {
            lastErrorMessage = "Gagal menghitung total saldo bersih."
            netWorthMinor = 0
        }

        var cards: [DashboardAccountCard] = []
        var totalSavingsMinor: Int64 = 0
        for account in accounts where (account.type == .asset || account.type == .liability) && !account.isArchived {
            let balance = (try? AccountBalanceCalculator.balance(for: account, entries: entries))
                ?? Money.zero(account.currency)
            cards.append(
                DashboardAccountCard(
                    id: account.id,
                    name: account.name,
                    type: account.type,
                    subtype: account.subtype,
                    balance: balance
                )
            )
            if (account.subtype == .savings || account.subtype == .emergencyFund) && account.currency == baseCurrency {
                let (sum, overflow) = totalSavingsMinor.addingReportingOverflow(max(0, balance.amountMinor))
                totalSavingsMinor = overflow ? Int64.max : sum
            }
        }
        accountCards = cards
        savingsCurrentMinor = totalSavingsMinor

        if self.savingsTargetMinor > 0 {
            savingsGoalProgress = Decimal(totalSavingsMinor) / Decimal(self.savingsTargetMinor)
        } else {
            savingsGoalProgress = 0
        }

        let sortedRecent = entries
            .sorted { lhs, rhs in
                if lhs.occurredAt != rhs.occurredAt {
                    return lhs.occurredAt > rhs.occurredAt
                }
                return lhs.id.uuidString > rhs.id.uuidString
            }
            .prefix(max(0, recentLimit))
            .map { $0 }

        recentEntries = sortedRecent
        recentRows = sortedRecent.map { entry in
            DashboardRecentRow(
                id: entry.id,
                entry: entry,
                primaryAmount: primaryAmount(for: entry),
                isTransfer: isAssetTransfer(entry, accounts: accounts)
            )
        }

        budiState = BudiMascotController.resolveDashboardState(
            savingsRate: savingsRate,
            maxBudgetUsageRatio: maxBudgetUsageRatio
        )
    }

    /// Returns the total debit amount in the entry's leading currency for multi-leg display.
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

    /// Returns `true` when every line belongs strictly to an `.asset` account (non-reversal).
    public func isAssetTransfer(_ entry: PostedJournalEntry, accounts: [AccountDTO]) -> Bool {
        let accountsByID = Dictionary(
            accounts.map { ($0.id, $0) },
            uniquingKeysWith: { first, _ in first }
        )
        guard entry.source != .reversal, !entry.lines.isEmpty else { return false }
        let types = entry.lines.compactMap { accountsByID[$0.accountID]?.type }
        return types.count >= 2 && types.allSatisfy { $0 == .asset }
    }
}
