#if canImport(SwiftData)
import Foundation
import SwiftData
import CoreContracts

/// Local SwiftData persistence model for a double-entry ledger account.
/// Never stores an authoritative mutable balance column — balances are derived from `JournalLineModel`.
@Model
public final class AccountModel {
    @Attribute(.unique) public var id: UUID
    public var userID: UUID
    public var name: String
    public var typeRaw: String
    public var subtypeRaw: String
    public var institutionCode: String?
    public var currencyCode: String
    public var currencyExponent: Int
    public var iconAssetName: String
    public var colorToken: String
    public var isArchived: Bool
    public var sortOrder: Int
    public var createdAt: Date
    public var updatedAt: Date
    public var syncVersion: Int64

    public init(
        id: UUID,
        userID: UUID,
        name: String,
        typeRaw: String,
        subtypeRaw: String,
        institutionCode: String? = nil,
        currencyCode: String,
        currencyExponent: Int,
        iconAssetName: String = "banknote.fill",
        colorToken: String = "primary",
        isArchived: Bool = false,
        sortOrder: Int = 0,
        createdAt: Date = Date(),
        updatedAt: Date = Date(),
        syncVersion: Int64 = 0
    ) {
        self.id = id
        self.userID = userID
        self.name = name
        self.typeRaw = typeRaw
        self.subtypeRaw = subtypeRaw
        self.institutionCode = institutionCode
        self.currencyCode = currencyCode
        self.currencyExponent = currencyExponent
        self.iconAssetName = iconAssetName
        self.colorToken = colorToken
        self.isArchived = isArchived
        self.sortOrder = sortOrder
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.syncVersion = syncVersion
    }
}

/// Local SwiftData persistence model for an immutable posted journal entry header.
@Model
public final class JournalEntryModel {
    @Attribute(.unique) public var id: UUID
    public var userID: UUID
    @Attribute(.unique) public var idempotencyKey: UUID
    public var occurredAt: Date
    public var postedAt: Date
    public var memo: String
    public var sourceRaw: String
    public var statusRaw: String
    public var reversalOfID: UUID?
    public var externalFingerprint: String?
    public var updatedAt: Date
    @Relationship(deleteRule: .cascade, inverse: \JournalLineModel.entry)
    public var lines: [JournalLineModel]

    public init(
        id: UUID,
        userID: UUID,
        idempotencyKey: UUID,
        occurredAt: Date,
        postedAt: Date,
        memo: String,
        sourceRaw: String,
        statusRaw: String,
        reversalOfID: UUID? = nil,
        externalFingerprint: String? = nil,
        updatedAt: Date = Date(),
        lines: [JournalLineModel] = []
    ) {
        self.id = id
        self.userID = userID
        self.idempotencyKey = idempotencyKey
        self.occurredAt = occurredAt
        self.postedAt = postedAt
        self.memo = memo
        self.sourceRaw = sourceRaw
        self.statusRaw = statusRaw
        self.reversalOfID = reversalOfID
        self.externalFingerprint = externalFingerprint
        self.updatedAt = updatedAt
        self.lines = lines
    }
}

/// Local SwiftData persistence model for an immutable journal line.
/// Money is strictly stored as `Int64` minor units and `fxRateDecimalString` (zero floating-point).
@Model
public final class JournalLineModel {
    @Attribute(.unique) public var id: UUID
    public var entryID: UUID
    public var userID: UUID
    public var accountID: UUID
    public var sideRaw: String
    public var amountMinor: Int64
    public var currencyCode: String
    public var currencyExponent: Int
    public var baseCurrencyCode: String
    public var baseCurrencyExponent: Int
    public var baseAmountMinor: Int64
    public var fxRateDecimalString: String
    public var entry: JournalEntryModel?

    public init(
        id: UUID,
        entryID: UUID,
        userID: UUID,
        accountID: UUID,
        sideRaw: String,
        amountMinor: Int64,
        currencyCode: String,
        currencyExponent: Int,
        baseCurrencyCode: String,
        baseCurrencyExponent: Int? = nil,
        baseAmountMinor: Int64,
        fxRateDecimalString: String,
        entry: JournalEntryModel? = nil
    ) {
        self.id = id
        self.entryID = entryID
        self.userID = userID
        self.accountID = accountID
        self.sideRaw = sideRaw
        self.amountMinor = amountMinor
        self.currencyCode = currencyCode
        self.currencyExponent = currencyExponent
        self.baseCurrencyCode = baseCurrencyCode
        self.baseCurrencyExponent = baseCurrencyExponent ?? currencyExponent
        self.baseAmountMinor = baseAmountMinor
        self.fxRateDecimalString = fxRateDecimalString
        self.entry = entry
    }
}

/// Local SwiftData persistence model for spending budget rules.
@Model
public final class BudgetModel {
    @Attribute(.unique) public var id: UUID
    public var userID: UUID
    public var categoryAccountID: UUID
    public var periodRaw: String
    public var limitMinor: Int64
    public var currencyCode: String
    public var rolloverEnabled: Bool
    public var alertThresholdPct: Int
    public var updatedAt: Date

    public init(
        id: UUID,
        userID: UUID,
        categoryAccountID: UUID,
        periodRaw: String,
        limitMinor: Int64,
        currencyCode: String,
        rolloverEnabled: Bool = false,
        alertThresholdPct: Int = 80,
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.userID = userID
        self.categoryAccountID = categoryAccountID
        self.periodRaw = periodRaw
        self.limitMinor = limitMinor
        self.currencyCode = currencyCode
        self.rolloverEnabled = rolloverEnabled
        self.alertThresholdPct = alertThresholdPct
        self.updatedAt = updatedAt
    }
}

/// Local SwiftData persistence model for savings targets linked to asset accounts.
@Model
public final class SavingsGoalModel {
    @Attribute(.unique) public var id: UUID
    public var userID: UUID
    public var name: String
    public var linkedAccountID: UUID
    public var targetMinor: Int64
    public var targetDate: Date?
    public var currencyCode: String
    public var iconAssetName: String
    public var updatedAt: Date

    public init(
        id: UUID,
        userID: UUID,
        name: String,
        linkedAccountID: UUID,
        targetMinor: Int64,
        targetDate: Date? = nil,
        currencyCode: String,
        iconAssetName: String = "target",
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.userID = userID
        self.name = name
        self.linkedAccountID = linkedAccountID
        self.targetMinor = targetMinor
        self.targetDate = targetDate
        self.currencyCode = currencyCode
        self.iconAssetName = iconAssetName
        self.updatedAt = updatedAt
    }
}

/// Local SwiftData persistence model for recurring bill schedules.
@Model
public final class RecurringBillModel {
    @Attribute(.unique) public var id: UUID
    public var userID: UUID
    public var title: String
    public var amountMinor: Int64
    public var currencyCode: String
    public var categoryAccountID: UUID
    public var sourceAccountID: UUID
    public var rrule: String
    public var nextDueAt: Date
    public var remindDaysBefore: Int
    public var updatedAt: Date

    public init(
        id: UUID,
        userID: UUID,
        title: String,
        amountMinor: Int64,
        currencyCode: String,
        categoryAccountID: UUID,
        sourceAccountID: UUID,
        rrule: String,
        nextDueAt: Date,
        remindDaysBefore: Int = 3,
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.userID = userID
        self.title = title
        self.amountMinor = amountMinor
        self.currencyCode = currencyCode
        self.categoryAccountID = categoryAccountID
        self.sourceAccountID = sourceAccountID
        self.rrule = rrule
        self.nextDueAt = nextDueAt
        self.remindDaysBefore = remindDaysBefore
        self.updatedAt = updatedAt
    }
}

/// Durable local-first sync outbox record paired atomically with domain mutations.
@Model
public final class SyncOutboxModel {
    @Attribute(.unique) public var id: UUID
    public var userID: UUID
    public var entityTypeRaw: String
    public var entityID: UUID
    public var operationRaw: String
    public var payloadJSON: Data
    @Attribute(.unique) public var idempotencyKey: UUID
    public var statusRaw: String
    public var attemptCount: Int
    public var nextRetryAt: Date?
    public var lastError: String?
    public var createdAt: Date
    public var updatedAt: Date

    public init(
        id: UUID,
        userID: UUID,
        entityTypeRaw: String,
        entityID: UUID,
        operationRaw: String,
        payloadJSON: Data,
        idempotencyKey: UUID,
        statusRaw: String,
        attemptCount: Int = 0,
        nextRetryAt: Date? = nil,
        lastError: String? = nil,
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.userID = userID
        self.entityTypeRaw = entityTypeRaw
        self.entityID = entityID
        self.operationRaw = operationRaw
        self.payloadJSON = payloadJSON
        self.idempotencyKey = idempotencyKey
        self.statusRaw = statusRaw
        self.attemptCount = attemptCount
        self.nextRetryAt = nextRetryAt
        self.lastError = lastError
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}

/// Persisted watermark for incremental remote delta synchronization.
@Model
public final class SyncCursorModel {
    @Attribute(.unique) public var key: String
    public var lastSyncedAt: Date
    public var lastEntryID: UUID?
    public var accountsLastSyncedAt: Date?
    public var entriesLastSyncedAt: Date?
    public var accountsCursorRaw: String?
    public var entriesCursorRaw: String?

    public init(
        key: String = "default",
        lastSyncedAt: Date,
        lastEntryID: UUID? = nil,
        accountsLastSyncedAt: Date? = nil,
        entriesLastSyncedAt: Date? = nil,
        accountsCursorRaw: String? = nil,
        entriesCursorRaw: String? = nil
    ) {
        self.key = key
        self.lastSyncedAt = lastSyncedAt
        self.lastEntryID = lastEntryID
        self.accountsLastSyncedAt = accountsLastSyncedAt
        self.entriesLastSyncedAt = entriesLastSyncedAt
        self.accountsCursorRaw = accountsCursorRaw
        self.entriesCursorRaw = entriesCursorRaw
    }
}

/// Local SwiftData persistence model for strictly masked virtual card metadata.
/// Full card numbers (PAN) and CVV/CVC security codes MUST NEVER be stored in SwiftData.
@Model
public final class VirtualCardModel {
    @Attribute(.unique) public var id: UUID
    public var userID: UUID
    public var linkedAccountID: UUID
    public var displayName: String
    public var issuerName: String
    public var cardholderName: String
    public var cardKindRaw: String
    public var networkRaw: String
    public var last4: String
    public var expiryMonth: Int
    public var expiryYear: Int
    public var themeStyleRaw: String
    public var creditLimitMinor: Int64?
    public var billingCycleDay: Int?
    public var isFrozen: Bool
    public var sortOrder: Int
    public var createdAt: Date
    public var updatedAt: Date

    public init(
        id: UUID,
        userID: UUID,
        linkedAccountID: UUID,
        displayName: String,
        issuerName: String,
        cardholderName: String = "",
        cardKindRaw: String,
        networkRaw: String,
        last4: String,
        expiryMonth: Int,
        expiryYear: Int,
        themeStyleRaw: String,
        creditLimitMinor: Int64? = nil,
        billingCycleDay: Int? = nil,
        isFrozen: Bool = false,
        sortOrder: Int = 0,
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.userID = userID
        self.linkedAccountID = linkedAccountID
        self.displayName = displayName
        self.issuerName = issuerName
        self.cardholderName = cardholderName
        self.cardKindRaw = cardKindRaw
        self.networkRaw = networkRaw
        self.last4 = last4
        self.expiryMonth = expiryMonth
        self.expiryYear = expiryYear
        self.themeStyleRaw = themeStyleRaw
        self.creditLimitMinor = creditLimitMinor
        self.billingCycleDay = billingCycleDay
        self.isFrozen = isFrozen
        self.sortOrder = sortOrder
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }
}

/// Factory configuring Budgely's SwiftData `ModelContainer` with strict iOS file protection.
public enum BudgelyModelContainerFactory {
    public static func makeSchema() -> Schema {
        Schema([
            AccountModel.self,
            JournalEntryModel.self,
            JournalLineModel.self,
            BudgetModel.self,
            SavingsGoalModel.self,
            RecurringBillModel.self,
            SyncOutboxModel.self,
            SyncCursorModel.self,
            VirtualCardModel.self,
        ])
    }

    /// Creates a `ModelContainer` applying `NSFileProtectionComplete` to the SQLite store on iOS.
    public static func makeContainer(
        storeURL: URL? = nil,
        inMemoryOnly: Bool = false
    ) throws -> ModelContainer {
        let schema = makeSchema()
        let configuration: ModelConfiguration
        if inMemoryOnly {
            configuration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
        } else if let storeURL {
            configuration = ModelConfiguration(schema: schema, url: storeURL)
        } else {
            configuration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: false)
        }

        let container = try ModelContainer(for: schema, configurations: [configuration])

        if !inMemoryOnly {
            let targetURL = storeURL ?? configuration.url
            try applyCompleteFileProtection(to: targetURL)
        }

        return container
    }

    /// Enforces `NSFileProtectionComplete` on the store parent directory, store file, and SQLite sidecar files (`-wal`, `-shm`).
    public static func applyCompleteFileProtection(to storeURL: URL) throws {
        #if os(iOS) || os(tvOS) || os(watchOS)
        let fileManager = FileManager.default
        let parentDirPath = storeURL.deletingLastPathComponent().path
        if fileManager.fileExists(atPath: parentDirPath) {
            try fileManager.setAttributes(
                [.protectionKey: FileProtectionType.complete],
                ofItemAtPath: parentDirPath
            )
        }
        let candidatePaths = [
            storeURL.path,
            storeURL.path + "-wal",
            storeURL.path + "-shm",
        ]
        for path in candidatePaths where fileManager.fileExists(atPath: path) {
            try fileManager.setAttributes(
                [.protectionKey: FileProtectionType.complete],
                ofItemAtPath: path
            )
        }
        #else
        _ = storeURL
        #endif
    }
}
#endif
