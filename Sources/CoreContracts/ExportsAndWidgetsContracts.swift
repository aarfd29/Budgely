import Foundation

// MARK: - App Group Shared Contracts

/// Shared App Group container identifiers, queue filenames, and deep-link constants.
public enum BudgelyAppGroupConfig {
    public static let suiteIdentifier = "group.com.budgely.app"
    public static let widgetSnapshotFilename = "widget_snapshot.json"
    public static let widgetQuickLogQueueFilename = "widget_quick_log_queue.json"
    public static let shortcutsStagingQueueFilename = "shortcuts_staging_queue.json"
    public static let sessionStateFilename = "app_group_session.json"

    public static let dashboardURLString = "budgely://dashboard"
    public static let quickAddURLString = "budgely://quick-add"
    public static let budgetsURLString = "budgely://budgets"

    public static var dashboardURL: URL? { URL(string: dashboardURLString) }
    public static var quickAddURL: URL? { URL(string: quickAddURLString) }
    public static var budgetsURL: URL? { URL(string: budgetsURLString) }
}

/// Non-secret session preferences mirrored to the App Group for extensions and WidgetKit.
///
/// Auth tokens, refresh tokens, and encryption keys MUST NEVER be stored in this struct.
public struct AppGroupSessionState: Sendable, Equatable, Codable {
    public let activeUserID: UUID
    public let defaultCurrency: Currency
    public let defaultPaymentAccountID: UUID?
    public let defaultExpenseCategoryAccountID: UUID?
    public let hideAllBalances: Bool
    public let hideBalancesOnLockScreen: Bool
    public let localeMode: BudgelyLocaleMode
    public let updatedAt: Date

    public init(
        activeUserID: UUID,
        defaultCurrency: Currency,
        defaultPaymentAccountID: UUID? = nil,
        defaultExpenseCategoryAccountID: UUID? = nil,
        hideAllBalances: Bool = false,
        hideBalancesOnLockScreen: Bool = true,
        localeMode: BudgelyLocaleMode = .idID,
        updatedAt: Date = Date()
    ) {
        self.activeUserID = activeUserID
        self.defaultCurrency = defaultCurrency
        self.defaultPaymentAccountID = defaultPaymentAccountID
        self.defaultExpenseCategoryAccountID = defaultExpenseCategoryAccountID
        self.hideAllBalances = hideAllBalances
        self.hideBalancesOnLockScreen = hideBalancesOnLockScreen
        self.localeMode = localeMode
        self.updatedAt = updatedAt
    }
}

// MARK: - Widget Snapshot & Interactive Intent Contracts

/// Supported Home Screen and Lock Screen WidgetKit families.
public enum WidgetFamilyKind: String, Sendable, Equatable, Hashable, Codable, CaseIterable {
    case systemSmall
    case systemMedium
    case systemLarge
    case accessoryCircular
    case accessoryRectangular
}

/// Lightweight account balance summary projected into `WidgetSnapshot`.
public struct WidgetAccountSnapshot: Sendable, Equatable, Hashable, Codable, Identifiable {
    public let id: UUID
    public let name: String
    public let subtype: AccountSubtype
    public let balanceMinor: Int64
    public let currency: Currency

    public init(
        id: UUID,
        name: String,
        subtype: AccountSubtype,
        balanceMinor: Int64,
        currency: Currency
    ) {
        self.id = id
        self.name = name
        self.subtype = subtype
        self.balanceMinor = balanceMinor
        self.currency = currency
    }
}

/// Lightweight recent transaction summary projected into `WidgetSnapshot`.
public struct WidgetTransactionSnapshot: Sendable, Equatable, Hashable, Codable, Identifiable {
    public let id: UUID
    public let title: String
    public let amountMinor: Int64
    public let currency: Currency
    public let isExpense: Bool
    public let isTransfer: Bool
    public let occurredAt: Date

    public init(
        id: UUID,
        title: String,
        amountMinor: Int64,
        currency: Currency,
        isExpense: Bool,
        isTransfer: Bool,
        occurredAt: Date
    ) {
        self.id = id
        self.title = title
        self.amountMinor = amountMinor
        self.currency = currency
        self.isExpense = isExpense
        self.isTransfer = isTransfer
        self.occurredAt = occurredAt
    }
}

/// One-tap preset definition surfaced on interactive Large/Medium widgets.
public struct WidgetQuickLogPreset: Sendable, Equatable, Hashable, Codable, Identifiable {
    public let id: UUID
    public let title: String
    public let emojiOrSymbol: String
    public let amountMinor: Int64
    public let currency: Currency
    public let sourceAccountID: UUID
    public let categoryAccountID: UUID

    public init(
        id: UUID = UUIDv7.generate(),
        title: String,
        emojiOrSymbol: String,
        amountMinor: Int64,
        currency: Currency,
        sourceAccountID: UUID,
        categoryAccountID: UUID
    ) {
        self.id = id
        self.title = title
        self.emojiOrSymbol = emojiOrSymbol
        self.amountMinor = amountMinor
        self.currency = currency
        self.sourceAccountID = sourceAccountID
        self.categoryAccountID = categoryAccountID
    }
}

/// Read-optimized snapshot written to the App Group whenever committed ledger state changes.
public struct WidgetSnapshot: Sendable, Equatable, Codable {
    public let schemaVersion: Int
    public let generatedAt: Date
    public let currency: Currency
    public let netWorthMinor: Int64
    public let todaySpendMinor: Int64
    public let remainingDailyBudgetMinor: Int64
    public let monthlyBudgetUsedRatio: Decimal
    public let monthlyBudgetStatus: BudgetStatus
    public let budiMoodState: BudiMascotState
    public let topAccounts: [WidgetAccountSnapshot]
    public let recentTransactions: [WidgetTransactionSnapshot]
    public let quickAddPresets: [WidgetQuickLogPreset]
    public let hideAllBalances: Bool
    public let hideBalancesOnLockScreen: Bool
    public let localeMode: BudgelyLocaleMode

    public init(
        schemaVersion: Int = 1,
        generatedAt: Date = Date(),
        currency: Currency,
        netWorthMinor: Int64,
        todaySpendMinor: Int64,
        remainingDailyBudgetMinor: Int64,
        monthlyBudgetUsedRatio: Decimal,
        monthlyBudgetStatus: BudgetStatus,
        budiMoodState: BudiMascotState,
        topAccounts: [WidgetAccountSnapshot],
        recentTransactions: [WidgetTransactionSnapshot],
        quickAddPresets: [WidgetQuickLogPreset],
        hideAllBalances: Bool = false,
        hideBalancesOnLockScreen: Bool = true,
        localeMode: BudgelyLocaleMode = .idID
    ) {
        self.schemaVersion = schemaVersion
        self.generatedAt = generatedAt
        self.currency = currency
        self.netWorthMinor = netWorthMinor
        self.todaySpendMinor = todaySpendMinor
        self.remainingDailyBudgetMinor = remainingDailyBudgetMinor
        self.monthlyBudgetUsedRatio = monthlyBudgetUsedRatio
        self.monthlyBudgetStatus = monthlyBudgetStatus
        self.budiMoodState = budiMoodState
        self.topAccounts = topAccounts
        self.recentTransactions = recentTransactions
        self.quickAddPresets = quickAddPresets
        self.hideAllBalances = hideAllBalances
        self.hideBalancesOnLockScreen = hideBalancesOnLockScreen
        self.localeMode = localeMode
    }
}

/// Idempotent quick-log request queued by an interactive WidgetKit `AppIntent` for main-app commit.
public struct WidgetQuickLogQueueItem: Sendable, Equatable, Codable, Identifiable {
    public let id: UUID
    public let idempotencyKey: UUID
    public let userID: UUID
    public let presetTitle: String
    public let amountMinor: Int64
    public let currency: Currency
    public let sourceAccountID: UUID
    public let categoryAccountID: UUID
    public let createdAt: Date

    public init(
        id: UUID = UUIDv7.generate(),
        idempotencyKey: UUID = UUIDv7.generate(),
        userID: UUID,
        presetTitle: String,
        amountMinor: Int64,
        currency: Currency,
        sourceAccountID: UUID,
        categoryAccountID: UUID,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.idempotencyKey = idempotencyKey
        self.userID = userID
        self.presetTitle = presetTitle
        self.amountMinor = amountMinor
        self.currency = currency
        self.sourceAccountID = sourceAccountID
        self.categoryAccountID = categoryAccountID
        self.createdAt = createdAt
    }
}

/// Abstraction over `WidgetCenter.shared.reloadTimelines` for budget-aware testing and Linux CI.
public protocol WidgetReloadTrigger: Sendable {
    func reloadAllBudgelyTimelines() async
    func reloadTimeline(ofKind kind: String) async
}

/// Typed errors emitted by App Group snapshot storage and interactive widget intents.
public enum WidgetError: Error, Sendable, Equatable {
    case missingSessionUser
    case invalidPresetAmount
    case appGroupUnavailable
    case encodingFailed
    case decodingFailed
    case ledgerError(LedgerError)
}

// MARK: - Export & Encrypted Backup Contracts

/// Layout mode for RFC-4180 CSV ledger exports.
public enum CSVExportMode: String, Sendable, Equatable, Hashable, Codable, CaseIterable {
    case humanFriendly
    case doubleEntryAccountant
}

/// Reporting window encoded into a generated PDF financial report.
public enum PDFReportPeriod: Sendable, Equatable, Hashable, Codable {
    case monthly(year: Int, month: Int)
    case yearly(year: Int)
}

/// Expense category breakdown row inside a PDF summary report.
public struct PDFCategoryRow: Sendable, Equatable, Hashable, Codable, Identifiable {
    public let id: String
    public let categoryName: String
    public let amountMinor: Int64
    public let shareRatio: Decimal

    public init(
        id: String? = nil,
        categoryName: String,
        amountMinor: Int64,
        shareRatio: Decimal
    ) {
        self.id = id ?? categoryName
        self.categoryName = categoryName
        self.amountMinor = amountMinor
        self.shareRatio = shareRatio
    }
}

/// Budget adherence summary row inside a PDF financial report.
public struct PDFBudgetAdherenceRow: Sendable, Equatable, Hashable, Codable, Identifiable {
    public let id: String
    public let categoryName: String
    public let spentMinor: Int64
    public let limitMinor: Int64
    public let usageRatio: Decimal
    public let status: BudgetStatus

    public init(
        id: String? = nil,
        categoryName: String,
        spentMinor: Int64,
        limitMinor: Int64,
        usageRatio: Decimal,
        status: BudgetStatus
    ) {
        self.id = id ?? categoryName
        self.categoryName = categoryName
        self.spentMinor = spentMinor
        self.limitMinor = limitMinor
        self.usageRatio = usageRatio
        self.status = status
    }
}

/// Platform-independent view model rendered to vector PDF on both iOS and Linux CI.
public struct PDFReportModel: Sendable, Equatable, Codable {
    public let title: String
    public let periodLabel: String
    public let generatedAt: Date
    public let currency: Currency
    public let totalIncomeMinor: Int64
    public let totalExpenseMinor: Int64
    public let netCashflowMinor: Int64
    public let categories: [PDFCategoryRow]
    public let budgets: [PDFBudgetAdherenceRow]
    public let localeMode: BudgelyLocaleMode

    public init(
        title: String,
        periodLabel: String,
        generatedAt: Date = Date(),
        currency: Currency,
        totalIncomeMinor: Int64,
        totalExpenseMinor: Int64,
        netCashflowMinor: Int64,
        categories: [PDFCategoryRow],
        budgets: [PDFBudgetAdherenceRow],
        localeMode: BudgelyLocaleMode = .idID
    ) {
        self.title = title
        self.periodLabel = periodLabel
        self.generatedAt = generatedAt
        self.currency = currency
        self.totalIncomeMinor = totalIncomeMinor
        self.totalExpenseMinor = totalExpenseMinor
        self.netCashflowMinor = netCashflowMinor
        self.categories = categories
        self.budgets = budgets
        self.localeMode = localeMode
    }
}

/// Portable version-1 plaintext backup payload prior to AES-256-GCM encryption.
///
/// Includes strictly masked `VirtualCardMetadataDTO` records — zero full PANs or CVVs.
public struct BackupPayloadV1: Sendable, Equatable, Codable {
    public let backupVersion: Int
    public let exportedAt: Date
    public let userID: UUID
    public let accounts: [AccountDTO]
    public let entries: [PostedJournalEntry]
    public let budgets: [BudgetRuleDTO]
    public let virtualCards: [VirtualCardMetadataDTO]
    public let splitGroups: [SplitBillGroupDTO]

    public init(
        backupVersion: Int = 1,
        exportedAt: Date = Date(),
        userID: UUID,
        accounts: [AccountDTO],
        entries: [PostedJournalEntry],
        budgets: [BudgetRuleDTO],
        virtualCards: [VirtualCardMetadataDTO],
        splitGroups: [SplitBillGroupDTO]
    ) {
        self.backupVersion = backupVersion
        self.exportedAt = exportedAt
        self.userID = userID
        self.accounts = accounts
        self.entries = entries
        self.budgets = budgets
        self.virtualCards = virtualCards
        self.splitGroups = splitGroups
    }
}

/// Authenticated encrypted backup envelope using PBKDF2-HMAC-SHA256 + AES-256-GCM.
public struct EncryptedBackupEnvelope: Sendable, Equatable, Codable {
    public let backupVersion: Int
    public let kdf: String
    public let kdfIterations: Int
    public let cipher: String
    public let saltBase64: String
    public let nonceBase64: String
    public let ciphertextBase64: String
    public let tagBase64: String
    public let createdAt: Date

    public init(
        backupVersion: Int = 1,
        kdf: String = "PBKDF2-HMAC-SHA256",
        kdfIterations: Int,
        cipher: String = "AES-256-GCM",
        saltBase64: String,
        nonceBase64: String,
        ciphertextBase64: String,
        tagBase64: String,
        createdAt: Date = Date()
    ) {
        self.backupVersion = backupVersion
        self.kdf = kdf
        self.kdfIterations = kdfIterations
        self.cipher = cipher
        self.saltBase64 = saltBase64
        self.nonceBase64 = nonceBase64
        self.ciphertextBase64 = ciphertextBase64
        self.tagBase64 = tagBase64
        self.createdAt = createdAt
    }
}

/// Typed errors emitted by CSV, PDF, and encrypted JSON backup exporters/importers.
public enum ExportError: Error, Sendable, Equatable {
    case weakPassphrase(minLength: Int)
    case encryptionFailed(String)
    case decryptionAuthenticationFailed
    case unsupportedBackupVersion(Int)
    case corruptedEnvelope(String)
    case emptyDataset
    case invalidDateRange
}
