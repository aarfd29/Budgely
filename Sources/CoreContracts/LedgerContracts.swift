import Foundation

/// Double-entry posting side for a journal line.
public enum EntrySide: String, Sendable, Equatable, Hashable, Codable, CaseIterable {
    case debit
    case credit

    /// Complementary side used when constructing reversing entries.
    public var opposite: EntrySide {
        switch self {
        case .debit:
            return .credit
        case .credit:
            return .debit
        }
    }
}

/// Capture origin recorded on each journal entry for auditability.
public enum EntrySource: String, Sendable, Equatable, Hashable, Codable, CaseIterable {
    case manual
    case ocr
    case voice
    case chat
    case shortcut
    case `import`
    case split
    case reversal
}

/// Lifecycle status of a journal entry persisted in the immutable ledger.
public enum EntryStatus: String, Sendable, Equatable, Hashable, Codable, CaseIterable {
    case posted
    case reversed
}

/// Immutable foreign-exchange snapshot captured at posting time so historical reports never drift.
public struct FXSnapshot: Sendable, Equatable, Hashable, Codable {
    public let baseCurrency: Currency
    public let baseAmountMinor: Int64
    public let fxRate: Decimal

    public init(baseCurrency: Currency, baseAmountMinor: Int64, fxRate: Decimal) {
        self.baseCurrency = baseCurrency
        self.baseAmountMinor = baseAmountMinor
        self.fxRate = fxRate
    }

    /// Creates an identity (`1:1`) FX snapshot when the line currency matches the base currency.
    public static func identity(amount: Money) -> FXSnapshot {
        FXSnapshot(
            baseCurrency: amount.currency,
            baseAmountMinor: amount.amountMinor,
            fxRate: 1
        )
    }
}

/// Unposted journal line submitted to the ledger engine inside a `JournalDraft`.
public struct JournalLineDraft: Sendable, Equatable, Hashable, Codable {
    public let accountID: UUID
    public let side: EntrySide
    public let amount: Money
    public let fxSnapshot: FXSnapshot

    public init(accountID: UUID, side: EntrySide, amount: Money, fxSnapshot: FXSnapshot) {
        self.accountID = accountID
        self.side = side
        self.amount = amount
        self.fxSnapshot = fxSnapshot
    }

    /// Creates a line draft using an identity (`1:1`) FX snapshot derived from `amount`.
    public init(accountID: UUID, side: EntrySide, amount: Money) {
        self.init(
            accountID: accountID,
            side: side,
            amount: amount,
            fxSnapshot: .identity(amount: amount)
        )
    }
}

/// Candidate journal entry awaiting validation and atomic posting.
public struct JournalDraft: Sendable, Equatable, Hashable, Codable, Identifiable {
    public let id: UUID
    public let userID: UUID
    public let idempotencyKey: UUID
    public let occurredAt: Date
    public let memo: String
    public let source: EntrySource
    public let reversalOfID: UUID?
    public let externalFingerprint: String?
    public let lines: [JournalLineDraft]

    public init(
        id: UUID = UUIDv7.generate(),
        userID: UUID,
        idempotencyKey: UUID = UUIDv7.generate(),
        occurredAt: Date = Date(),
        memo: String = "",
        source: EntrySource = .manual,
        reversalOfID: UUID? = nil,
        externalFingerprint: String? = nil,
        lines: [JournalLineDraft]
    ) {
        self.id = id
        self.userID = userID
        self.idempotencyKey = idempotencyKey
        self.occurredAt = occurredAt
        self.memo = memo
        self.source = source
        self.reversalOfID = reversalOfID
        self.externalFingerprint = externalFingerprint
        self.lines = lines
    }
}

/// Immutable line belonging to a posted journal entry.
public struct PostedJournalLine: Sendable, Equatable, Hashable, Codable, Identifiable {
    public let id: UUID
    public let entryID: UUID
    public let accountID: UUID
    public let side: EntrySide
    public let amount: Money
    public let fxSnapshot: FXSnapshot

    public init(
        id: UUID,
        entryID: UUID,
        accountID: UUID,
        side: EntrySide,
        amount: Money,
        fxSnapshot: FXSnapshot
    ) {
        self.id = id
        self.entryID = entryID
        self.accountID = accountID
        self.side = side
        self.amount = amount
        self.fxSnapshot = fxSnapshot
    }
}

/// Immutable posted journal entry produced by `LedgerPostingService`.
public struct PostedJournalEntry: Sendable, Equatable, Hashable, Codable, Identifiable {
    public let id: UUID
    public let userID: UUID
    public let idempotencyKey: UUID
    public let occurredAt: Date
    public let postedAt: Date
    public let memo: String
    public let source: EntrySource
    public let status: EntryStatus
    public let reversalOfID: UUID?
    public let externalFingerprint: String?
    public let lines: [PostedJournalLine]

    public init(
        id: UUID,
        userID: UUID,
        idempotencyKey: UUID,
        occurredAt: Date,
        postedAt: Date,
        memo: String,
        source: EntrySource,
        status: EntryStatus,
        reversalOfID: UUID? = nil,
        externalFingerprint: String? = nil,
        lines: [PostedJournalLine]
    ) {
        self.id = id
        self.userID = userID
        self.idempotencyKey = idempotencyKey
        self.occurredAt = occurredAt
        self.postedAt = postedAt
        self.memo = memo
        self.source = source
        self.status = status
        self.reversalOfID = reversalOfID
        self.externalFingerprint = externalFingerprint
        self.lines = lines
    }
}

/// Aggregated income, expense, and net cashflow summary for a reporting window in base currency minor units.
public struct CashflowSummary: Sendable, Equatable, Hashable, Codable {
    public let baseCurrency: Currency
    public let periodStart: Date
    public let periodEnd: Date
    public let totalIncomeMinor: Int64
    public let totalExpenseMinor: Int64

    public init(
        baseCurrency: Currency,
        periodStart: Date,
        periodEnd: Date,
        totalIncomeMinor: Int64,
        totalExpenseMinor: Int64
    ) {
        self.baseCurrency = baseCurrency
        self.periodStart = periodStart
        self.periodEnd = periodEnd
        self.totalIncomeMinor = totalIncomeMinor
        self.totalExpenseMinor = totalExpenseMinor
    }

    /// Net cashflow (`totalIncomeMinor - totalExpenseMinor`), saturating at `Int64` bounds on overflow.
    /// Prefer `checkedNetCashflowMinor()` when overflow must be surfaced as an error.
    public var netCashflowMinor: Int64 {
        let (difference, overflow) = totalIncomeMinor.subtractingReportingOverflow(totalExpenseMinor)
        if overflow {
            return totalIncomeMinor >= 0 ? Int64.max : Int64.min
        }
        return difference
    }

    /// Overflow-checked net cashflow calculation (`totalIncomeMinor - totalExpenseMinor`).
    public func checkedNetCashflowMinor() throws -> Int64 {
        let (difference, overflow) = totalIncomeMinor.subtractingReportingOverflow(totalExpenseMinor)
        guard !overflow else {
            throw LedgerError.arithmeticOverflow
        }
        return difference
    }
}

/// Recurrence cadence for a spending budget rule.
public enum BudgetPeriod: String, Sendable, Equatable, Hashable, Codable, CaseIterable {
    case weekly
    case monthly
    case yearly
}

/// Threshold status driving budget progress bar color shifts and alerts.
public enum BudgetStatus: String, Sendable, Equatable, Hashable, Codable, CaseIterable {
    case healthy
    case caution
    case danger
    case exceeded
}

/// Budget configuration for an expense category account.
public struct BudgetRuleDTO: Sendable, Equatable, Hashable, Codable, Identifiable {
    public let id: UUID
    public let userID: UUID
    public let categoryAccountID: UUID
    public let period: BudgetPeriod
    public let limit: Money
    public let rolloverEnabled: Bool
    public let previousPeriodUnspentMinor: Int64

    public init(
        id: UUID,
        userID: UUID,
        categoryAccountID: UUID,
        period: BudgetPeriod,
        limit: Money,
        rolloverEnabled: Bool = false,
        previousPeriodUnspentMinor: Int64 = 0
    ) {
        self.id = id
        self.userID = userID
        self.categoryAccountID = categoryAccountID
        self.period = period
        self.limit = limit
        self.rolloverEnabled = rolloverEnabled
        self.previousPeriodUnspentMinor = previousPeriodUnspentMinor
    }
}

/// Computed budget consumption metrics in minor units and exact `Decimal` ratio.
public struct BudgetUtilization: Sendable, Equatable, Hashable, Codable {
    public let ruleID: UUID
    public let currency: Currency
    public let spentMinor: Int64
    public let baseLimitMinor: Int64
    public let rolloverMinor: Int64
    public let effectiveLimitMinor: Int64
    public let remainingMinor: Int64
    public let usageRatio: Decimal
    public let status: BudgetStatus

    public init(
        ruleID: UUID,
        currency: Currency,
        spentMinor: Int64,
        baseLimitMinor: Int64,
        rolloverMinor: Int64,
        effectiveLimitMinor: Int64,
        remainingMinor: Int64,
        usageRatio: Decimal,
        status: BudgetStatus
    ) {
        self.ruleID = ruleID
        self.currency = currency
        self.spentMinor = spentMinor
        self.baseLimitMinor = baseLimitMinor
        self.rolloverMinor = rolloverMinor
        self.effectiveLimitMinor = effectiveLimitMinor
        self.remainingMinor = remainingMinor
        self.usageRatio = usageRatio
        self.status = status
    }
}

/// Exact financial health indicator snapshot used on Dashboard and Analytics surfaces.
public struct FinancialHealthMetrics: Sendable, Equatable, Hashable, Codable {
    public let savingsRate: Decimal
    public let emergencyRunwayMonths: Decimal
    public let debtToAssetRatio: Decimal
    public let budgetAdherenceRate: Decimal
    public let overallScore: Int

    public init(
        savingsRate: Decimal,
        emergencyRunwayMonths: Decimal,
        debtToAssetRatio: Decimal,
        budgetAdherenceRate: Decimal,
        overallScore: Int
    ) {
        self.savingsRate = savingsRate
        self.emergencyRunwayMonths = emergencyRunwayMonths
        self.debtToAssetRatio = debtToAssetRatio
        self.budgetAdherenceRate = budgetAdherenceRate
        self.overallScore = overallScore
    }
}

/// Typed domain errors returned by ledger validation, money arithmetic, and posting services.
public enum LedgerError: Error, Sendable, Equatable {
    case insufficientLines
    case nonPositiveAmount
    case invalidFXSnapshot
    case unbalancedEntry(currencyCode: String, debitMinor: Int64, creditMinor: Int64)
    case unknownAccount(UUID)
    case archivedAccount(UUID)
    case currencyMismatch(expected: String, actual: String)
    case entryNotFound(UUID)
    case alreadyReversed(UUID)
    case arithmeticOverflow
    case invalidSplitCount(Int)
    case invalidSplitSpecification(String)
    case invalidCurrency(String)
    case sameAccountTransfer(UUID)
    case invalidAccountType(expected: AccountType, actual: AccountType)
    case invalidDecimalConversion
    case duplicateEntryID(UUID)
    case idempotencyConflict(UUID)
    case ownershipMismatch(expectedUserID: UUID, actualUserID: UUID)
    case invalidReversal(String)
    case invalidDateRange(from: Date, to: Date)
}

/// Write boundary for validating and atomically posting immutable double-entry records.
public protocol LedgerPostingService: Sendable {
    func registerAccount(_ account: AccountDTO) async throws
    func post(_ draft: JournalDraft) async throws -> PostedJournalEntry
    func reverse(entryID: UUID, reason: String, at date: Date) async throws -> PostedJournalEntry
}

public extension LedgerPostingService {
    /// Reverses a posted entry using a default reason and the current timestamp.
    func reverse(
        entryID: UUID,
        reason: String = "Reversal",
        at date: Date = Date()
    ) async throws -> PostedJournalEntry {
        try await reverse(entryID: entryID, reason: reason, at: date)
    }
}

/// Read boundary for querying accounts and immutable journal entries.
public protocol LedgerQueryService: Sendable {
    func allAccounts() async -> [AccountDTO]
    func allEntries() async -> [PostedJournalEntry]
    func account(id: UUID) async -> AccountDTO?
    func entry(id: UUID) async -> PostedJournalEntry?
}
