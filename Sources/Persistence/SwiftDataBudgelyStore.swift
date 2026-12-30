#if canImport(SwiftData)
import Foundation
import SwiftData
import CoreContracts

/// Durable SwiftData-backed `@ModelActor` implementing both `LedgerPersistenceBackend`
/// and `VirtualCardPersistenceBackend`.
///
/// Invariants enforced:
/// - Domain mutations and their matching `SyncOutboxModel` commit in a single `modelContext.save()`.
/// - Zero floating-point money: amounts are stored strictly as `Int64` minor units and FX rates
///   as decimal strings (`fxRateDecimalString`).
/// - Zero PAN/CVV persistence: `VirtualCardModel` stores strictly masked `last4` and expiry metadata.
@ModelActor
public actor SwiftDataBudgelyStore: LedgerPersistenceBackend, VirtualCardPersistenceBackend {
    private static let defaultCursorKey = "default"

    // MARK: - LedgerPersistenceBackend

    public func loadSnapshot() async throws -> PersistedLedgerSnapshot {
        let accountModels = try modelContext.fetch(FetchDescriptor<AccountModel>())
        let accounts = accountModels
            .compactMap(Self.toAccountDTO)
            .sorted { lhs, rhs in
                if lhs.createdAt != rhs.createdAt {
                    return lhs.createdAt < rhs.createdAt
                }
                return lhs.id.uuidString < rhs.id.uuidString
            }

        let entryModels = try modelContext.fetch(FetchDescriptor<JournalEntryModel>())
        let entries = entryModels
            .compactMap(Self.toPostedEntry)
            .sorted { lhs, rhs in
                if lhs.postedAt != rhs.postedAt {
                    return lhs.postedAt < rhs.postedAt
                }
                return lhs.id.uuidString < rhs.id.uuidString
            }

        let outboxModels = try modelContext.fetch(FetchDescriptor<SyncOutboxModel>())
        let outboxItems = outboxModels
            .compactMap(Self.toOutboxDTO)
            .sorted { lhs, rhs in
                if lhs.createdAt != rhs.createdAt {
                    return lhs.createdAt < rhs.createdAt
                }
                return lhs.id.uuidString < rhs.id.uuidString
            }

        let cursorKey = Self.defaultCursorKey
        let cursorDescriptor = FetchDescriptor<SyncCursorModel>(
            predicate: #Predicate { $0.key == cursorKey }
        )
        let cursor = try modelContext.fetch(cursorDescriptor).first.map(Self.toSyncCursor)

        return PersistedLedgerSnapshot(
            accounts: accounts,
            entries: entries,
            outboxItems: outboxItems,
            cursor: cursor
        )
    }

    public func persistAccountAndOutbox(
        _ account: AccountDTO,
        outboxItem: SyncOutboxItemDTO
    ) async throws {
        try upsertAccountModel(account)
        try upsertOutboxModel(outboxItem)
        try modelContext.save()
    }

    public func persistEntryAndOutbox(
        _ entry: PostedJournalEntry,
        reversedOriginalID: UUID?,
        outboxItem: SyncOutboxItemDTO
    ) async throws {
        try insertEntryModelIfNeeded(entry)
        if let originalID = reversedOriginalID {
            try markOriginalEntryReversed(id: originalID, at: entry.postedAt)
        }
        try upsertOutboxModel(outboxItem)
        try modelContext.save()
    }

    public func persistOutboxUpdate(_ item: SyncOutboxItemDTO) async throws {
        try upsertOutboxModel(item)
        try modelContext.save()
    }

    public func persistSyncCursor(_ cursor: SyncCursor) async throws {
        let cursorKey = Self.defaultCursorKey
        let descriptor = FetchDescriptor<SyncCursorModel>(
            predicate: #Predicate { $0.key == cursorKey }
        )
        if let existing = try modelContext.fetch(descriptor).first {
            existing.lastSyncedAt = cursor.lastSyncedAt
            existing.lastEntryID = cursor.lastEntryID
            existing.accountsLastSyncedAt = cursor.accountsLastSyncedAt
            existing.entriesLastSyncedAt = cursor.entriesLastSyncedAt
            existing.accountsCursorRaw = cursor.accountsCursorRaw
            existing.entriesCursorRaw = cursor.entriesCursorRaw
        } else {
            let model = SyncCursorModel(
                key: cursorKey,
                lastSyncedAt: cursor.lastSyncedAt,
                lastEntryID: cursor.lastEntryID,
                accountsLastSyncedAt: cursor.accountsLastSyncedAt,
                entriesLastSyncedAt: cursor.entriesLastSyncedAt,
                accountsCursorRaw: cursor.accountsCursorRaw,
                entriesCursorRaw: cursor.entriesCursorRaw
            )
            modelContext.insert(model)
        }
        try modelContext.save()
    }

    public func persistRemoteDelta(
        accounts: [AccountDTO],
        entries: [PostedJournalEntry],
        reversedOriginalIDs: [UUID]
    ) async throws {
        for account in accounts {
            try upsertAccountModel(account)
        }
        for entry in entries {
            try insertEntryModelIfNeeded(entry)
        }
        let now = Date()
        for originalID in reversedOriginalIDs {
            try markOriginalEntryReversed(id: originalID, at: now)
        }
        try modelContext.save()
    }

    // MARK: - VirtualCardPersistenceBackend

    public func loadAllCards() async throws -> [VirtualCardMetadataDTO] {
        let models = try modelContext.fetch(FetchDescriptor<VirtualCardModel>())
        return models
            .compactMap(Self.toVirtualCardDTO)
            .sorted { lhs, rhs in
                if lhs.sortOrder != rhs.sortOrder {
                    return lhs.sortOrder < rhs.sortOrder
                }
                if lhs.createdAt != rhs.createdAt {
                    return lhs.createdAt < rhs.createdAt
                }
                return lhs.id.uuidString < rhs.id.uuidString
            }
    }

    public func upsertCard(_ card: VirtualCardMetadataDTO) async throws {
        let targetID = card.id
        let descriptor = FetchDescriptor<VirtualCardModel>(
            predicate: #Predicate { $0.id == targetID }
        )
        if let existing = try modelContext.fetch(descriptor).first {
            existing.userID = card.userID
            existing.linkedAccountID = card.linkedAccountID
            existing.displayName = card.displayName
            existing.issuerName = card.issuerName
            existing.cardholderName = card.cardholderName
            existing.cardKindRaw = card.cardKind.rawValue
            existing.networkRaw = card.network.rawValue
            existing.last4 = card.last4
            existing.expiryMonth = card.expiryMonth
            existing.expiryYear = card.expiryYear
            existing.themeStyleRaw = card.themeStyle.rawValue
            existing.creditLimitMinor = card.creditLimitMinor
            existing.billingCycleDay = card.billingCycleDay
            existing.isFrozen = card.isFrozen
            existing.sortOrder = card.sortOrder
            existing.updatedAt = card.updatedAt
        } else {
            let model = VirtualCardModel(
                id: card.id,
                userID: card.userID,
                linkedAccountID: card.linkedAccountID,
                displayName: card.displayName,
                issuerName: card.issuerName,
                cardholderName: card.cardholderName,
                cardKindRaw: card.cardKind.rawValue,
                networkRaw: card.network.rawValue,
                last4: card.last4,
                expiryMonth: card.expiryMonth,
                expiryYear: card.expiryYear,
                themeStyleRaw: card.themeStyle.rawValue,
                creditLimitMinor: card.creditLimitMinor,
                billingCycleDay: card.billingCycleDay,
                isFrozen: card.isFrozen,
                sortOrder: card.sortOrder,
                createdAt: card.createdAt,
                updatedAt: card.updatedAt
            )
            modelContext.insert(model)
        }
        try modelContext.save()
    }

    public func deleteCard(id: UUID) async throws {
        let targetID = id
        let descriptor = FetchDescriptor<VirtualCardModel>(
            predicate: #Predicate { $0.id == targetID }
        )
        if let existing = try modelContext.fetch(descriptor).first {
            modelContext.delete(existing)
            try modelContext.save()
        }
    }

    // MARK: - Private Upsert Helpers (No `save()` Inside Helpers)

    private func upsertAccountModel(_ account: AccountDTO) throws {
        let targetID = account.id
        let descriptor = FetchDescriptor<AccountModel>(
            predicate: #Predicate { $0.id == targetID }
        )
        if let existing = try modelContext.fetch(descriptor).first {
            existing.name = account.name
            existing.typeRaw = account.type.rawValue
            existing.subtypeRaw = account.subtype.rawValue
            existing.institutionCode = account.institutionCode
            existing.currencyCode = account.currency.code
            existing.currencyExponent = account.currency.exponent
            existing.isArchived = account.isArchived
            existing.updatedAt = account.updatedAt
        } else {
            let model = AccountModel(
                id: account.id,
                userID: account.userID,
                name: account.name,
                typeRaw: account.type.rawValue,
                subtypeRaw: account.subtype.rawValue,
                institutionCode: account.institutionCode,
                currencyCode: account.currency.code,
                currencyExponent: account.currency.exponent,
                isArchived: account.isArchived,
                createdAt: account.createdAt,
                updatedAt: account.updatedAt
            )
            modelContext.insert(model)
        }
    }

    private func insertEntryModelIfNeeded(_ entry: PostedJournalEntry) throws {
        let targetID = entry.id
        let targetKey = entry.idempotencyKey
        let descriptor = FetchDescriptor<JournalEntryModel>(
            predicate: #Predicate { $0.id == targetID || $0.idempotencyKey == targetKey }
        )
        if try !modelContext.fetch(descriptor).isEmpty {
            return
        }

        let entryModel = JournalEntryModel(
            id: entry.id,
            userID: entry.userID,
            idempotencyKey: entry.idempotencyKey,
            occurredAt: entry.occurredAt,
            postedAt: entry.postedAt,
            memo: entry.memo,
            sourceRaw: entry.source.rawValue,
            statusRaw: entry.status.rawValue,
            reversalOfID: entry.reversalOfID,
            externalFingerprint: entry.externalFingerprint,
            updatedAt: entry.postedAt
        )
        modelContext.insert(entryModel)

        var lineModels: [JournalLineModel] = []
        lineModels.reserveCapacity(entry.lines.count)
        for line in entry.lines {
            var rate = line.fxSnapshot.fxRate
            let rateString = NSDecimalString(&rate, Locale(identifier: "en_US_POSIX"))
            let lineModel = JournalLineModel(
                id: line.id,
                entryID: entry.id,
                userID: entry.userID,
                accountID: line.accountID,
                sideRaw: line.side.rawValue,
                amountMinor: line.amount.amountMinor,
                currencyCode: line.amount.currency.code,
                currencyExponent: line.amount.currency.exponent,
                baseCurrencyCode: line.fxSnapshot.baseCurrency.code,
                baseCurrencyExponent: line.fxSnapshot.baseCurrency.exponent,
                baseAmountMinor: line.fxSnapshot.baseAmountMinor,
                fxRateDecimalString: rateString,
                entry: entryModel
            )
            modelContext.insert(lineModel)
            lineModels.append(lineModel)
        }
        entryModel.lines = lineModels
    }

    private func markOriginalEntryReversed(id: UUID, at: Date) throws {
        let targetID = id
        let descriptor = FetchDescriptor<JournalEntryModel>(
            predicate: #Predicate { $0.id == targetID }
        )
        if let original = try modelContext.fetch(descriptor).first {
            original.statusRaw = EntryStatus.reversed.rawValue
            original.updatedAt = at
        }
    }

    private func upsertOutboxModel(_ item: SyncOutboxItemDTO) throws {
        let targetID = item.id
        let descriptor = FetchDescriptor<SyncOutboxModel>(
            predicate: #Predicate { $0.id == targetID }
        )
        if let existing = try modelContext.fetch(descriptor).first {
            existing.statusRaw = item.status.rawValue
            existing.attemptCount = item.attemptCount
            existing.nextRetryAt = item.nextRetryAt
            existing.lastError = item.lastError
            existing.updatedAt = item.updatedAt
        } else {
            let model = SyncOutboxModel(
                id: item.id,
                userID: item.userID,
                entityTypeRaw: item.entityType.rawValue,
                entityID: item.entityID,
                operationRaw: item.operation.rawValue,
                payloadJSON: item.payloadJSON,
                idempotencyKey: item.idempotencyKey,
                statusRaw: item.status.rawValue,
                attemptCount: item.attemptCount,
                nextRetryAt: item.nextRetryAt,
                lastError: item.lastError,
                createdAt: item.createdAt,
                updatedAt: item.updatedAt
            )
            modelContext.insert(model)
        }
    }

    // MARK: - Mapping Helpers

    private static func resolveCurrency(code: String, exponent: Int) -> Currency? {
        switch code {
        case "IDR": return .idr
        case "USD": return .usd
        case "SGD": return .sgd
        case "JPY": return .jpy
        case "EUR": return .eur
        case "MYR": return .myr
        default:
            return try? Currency(code: code, exponent: exponent, symbol: code)
        }
    }

    private static func toAccountDTO(_ model: AccountModel) -> AccountDTO? {
        guard let type = AccountType(rawValue: model.typeRaw),
              let subtype = AccountSubtype(rawValue: model.subtypeRaw),
              let currency = resolveCurrency(code: model.currencyCode, exponent: model.currencyExponent)
        else {
            return nil
        }
        return AccountDTO(
            id: model.id,
            userID: model.userID,
            name: model.name,
            type: type,
            subtype: subtype,
            institutionCode: model.institutionCode,
            currency: currency,
            isArchived: model.isArchived,
            createdAt: model.createdAt,
            updatedAt: model.updatedAt
        )
    }

    private static func toPostedEntry(_ model: JournalEntryModel) -> PostedJournalEntry? {
        guard let source = EntrySource(rawValue: model.sourceRaw),
              let status = EntryStatus(rawValue: model.statusRaw)
        else {
            return nil
        }
        var lines: [PostedJournalLine] = []
        lines.reserveCapacity(model.lines.count)
        for lineModel in model.lines {
            guard let side = EntrySide(rawValue: lineModel.sideRaw),
                  let currency = resolveCurrency(
                      code: lineModel.currencyCode,
                      exponent: lineModel.currencyExponent
                  ),
                  let baseCurrency = resolveCurrency(
                      code: lineModel.baseCurrencyCode,
                      exponent: lineModel.baseCurrencyExponent
                  ),
                  let fxRate = Decimal(string: lineModel.fxRateDecimalString, locale: Locale(identifier: "en_US_POSIX"))
            else {
                // Fail closed: never return a partial/unbalanced journal entry.
                return nil
            }
            let money = Money(amountMinor: lineModel.amountMinor, currency: currency)
            let snapshot = FXSnapshot(
                baseCurrency: baseCurrency,
                baseAmountMinor: lineModel.baseAmountMinor,
                fxRate: fxRate
            )
            lines.append(
                PostedJournalLine(
                    id: lineModel.id,
                    entryID: lineModel.entryID,
                    accountID: lineModel.accountID,
                    side: side,
                    amount: money,
                    fxSnapshot: snapshot
                )
            )
        }
        guard lines.count == model.lines.count else {
            return nil
        }
        return PostedJournalEntry(
            id: model.id,
            userID: model.userID,
            idempotencyKey: model.idempotencyKey,
            occurredAt: model.occurredAt,
            postedAt: model.postedAt,
            memo: model.memo,
            source: source,
            status: status,
            reversalOfID: model.reversalOfID,
            externalFingerprint: model.externalFingerprint,
            lines: lines
        )
    }

    private static func toOutboxDTO(_ model: SyncOutboxModel) -> SyncOutboxItemDTO? {
        guard let entityType = SyncEntityType(rawValue: model.entityTypeRaw),
              let operation = SyncOperation(rawValue: model.operationRaw),
              let status = SyncOutboxStatus(rawValue: model.statusRaw)
        else {
            return nil
        }
        return SyncOutboxItemDTO(
            id: model.id,
            userID: model.userID,
            entityType: entityType,
            entityID: model.entityID,
            operation: operation,
            payloadJSON: model.payloadJSON,
            idempotencyKey: model.idempotencyKey,
            status: status,
            attemptCount: model.attemptCount,
            nextRetryAt: model.nextRetryAt,
            lastError: model.lastError,
            createdAt: model.createdAt,
            updatedAt: model.updatedAt
        )
    }

    private static func toSyncCursor(_ model: SyncCursorModel) -> SyncCursor {
        SyncCursor(
            lastSyncedAt: model.lastSyncedAt,
            lastEntryID: model.lastEntryID,
            accountsLastSyncedAt: model.accountsLastSyncedAt,
            entriesLastSyncedAt: model.entriesLastSyncedAt,
            accountsCursorRaw: model.accountsCursorRaw,
            entriesCursorRaw: model.entriesCursorRaw
        )
    }

    private static func toVirtualCardDTO(_ model: VirtualCardModel) -> VirtualCardMetadataDTO? {
        guard let kind = CardKind(rawValue: model.cardKindRaw),
              let network = CardNetwork(rawValue: model.networkRaw),
              let theme = CardThemeStyle(rawValue: model.themeStyleRaw)
        else {
            return nil
        }
        return VirtualCardMetadataDTO(
            id: model.id,
            userID: model.userID,
            linkedAccountID: model.linkedAccountID,
            displayName: model.displayName,
            issuerName: model.issuerName,
            cardholderName: model.cardholderName,
            cardKind: kind,
            network: network,
            last4: model.last4,
            expiryMonth: model.expiryMonth,
            expiryYear: model.expiryYear,
            themeStyle: theme,
            creditLimitMinor: model.creditLimitMinor,
            billingCycleDay: model.billingCycleDay,
            isFrozen: model.isFrozen,
            sortOrder: model.sortOrder,
            createdAt: model.createdAt,
            updatedAt: model.updatedAt
        )
    }
}
#endif
