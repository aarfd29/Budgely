import Foundation
import CoreContracts
import BudgelyLedger
import BudgelyPersistence
import BudgelyWidgets

#if canImport(AppIntents)
import AppIntents
#endif

/// Pure-`Foundation`, actor-isolated coordinator queueing interactive widget quick-log requests
/// into the App Group and draining them atomically through `JournalBuilders` + `LocalFirstLedgerStore`.
public actor WidgetQuickLogHandler {
    private let appGroupStore: AppGroupContainerStore
    private let reloadTrigger: any WidgetReloadTrigger

    public init(
        appGroupStore: AppGroupContainerStore,
        reloadTrigger: any WidgetReloadTrigger
    ) {
        self.appGroupStore = appGroupStore
        self.reloadTrigger = reloadTrigger
    }

    /// Validates a widget preset, persists an idempotent `WidgetQuickLogQueueItem` (`UUIDv7` key)
    /// into the App Group queue, and requests a timeline reload.
    public func queuePresetExpense(
        preset: WidgetQuickLogPreset,
        idempotencyKey: UUID = UUIDv7.generate(),
        at date: Date = Date()
    ) async throws -> WidgetQuickLogQueueItem {
        guard preset.amountMinor > 0 else {
            throw WidgetError.invalidPresetAmount
        }
        guard let session = try await appGroupStore.loadSessionState() else {
            throw WidgetError.missingSessionUser
        }

        let item = WidgetQuickLogQueueItem(
            id: UUIDv7.generate(at: date),
            idempotencyKey: idempotencyKey,
            userID: session.activeUserID,
            presetTitle: preset.title,
            amountMinor: preset.amountMinor,
            currency: preset.currency,
            sourceAccountID: preset.sourceAccountID,
            categoryAccountID: preset.categoryAccountID,
            createdAt: date
        )
        try await appGroupStore.appendQuickLogItem(item)
        await reloadTrigger.reloadAllBudgelyTimelines()
        return item
    }

    /// Drains all queued quick-log items strictly through `JournalBuilders.expense(...)` and
    /// `LocalFirstLedgerStore.post(...)` (preserving each item's `idempotencyKey`), removes only
    /// drained IDs atomically, refreshes `WidgetSnapshot`, and requests a single timeline reload.
    public func drainQueuedQuickLogs(
        accounts: [AccountDTO],
        monthlyBudgets: [BudgetRuleDTO] = [],
        quickAddPresets: [WidgetQuickLogPreset] = [],
        into store: LocalFirstLedgerStore,
        at now: Date = Date()
    ) async throws -> [PostedJournalEntry] {
        let queued = try await appGroupStore.loadQuickLogQueue()
        guard !queued.isEmpty else {
            return []
        }

        let accountsByID = Dictionary(
            accounts.map { ($0.id, $0) },
            uniquingKeysWith: { first, _ in first }
        )

        var postedEntries: [PostedJournalEntry] = []
        postedEntries.reserveCapacity(queued.count)
        var drainedIDs = Set<UUID>()
        drainedIDs.reserveCapacity(queued.count)

        for item in queued {
            guard item.amountMinor > 0 else {
                throw WidgetError.invalidPresetAmount
            }
            guard let sourceAccount = accountsByID[item.sourceAccountID] else {
                throw WidgetError.ledgerError(.unknownAccount(item.sourceAccountID))
            }
            guard let categoryAccount = accountsByID[item.categoryAccountID] else {
                throw WidgetError.ledgerError(.unknownAccount(item.categoryAccountID))
            }
            guard sourceAccount.userID == item.userID else {
                throw WidgetError.ledgerError(
                    .ownershipMismatch(expectedUserID: item.userID, actualUserID: sourceAccount.userID)
                )
            }
            guard categoryAccount.userID == item.userID else {
                throw WidgetError.ledgerError(
                    .ownershipMismatch(expectedUserID: item.userID, actualUserID: categoryAccount.userID)
                )
            }
            guard categoryAccount.type == .expense else {
                throw WidgetError.ledgerError(
                    .invalidAccountType(expected: .expense, actual: categoryAccount.type)
                )
            }
            guard sourceAccount.currency == item.currency else {
                throw WidgetError.ledgerError(
                    .currencyMismatch(expected: item.currency.code, actual: sourceAccount.currency.code)
                )
            }
            guard categoryAccount.currency == item.currency else {
                throw WidgetError.ledgerError(
                    .currencyMismatch(expected: item.currency.code, actual: categoryAccount.currency.code)
                )
            }

            let draft: JournalDraft
            do {
                draft = try JournalBuilders.expense(
                    userID: item.userID,
                    idempotencyKey: item.idempotencyKey,
                    occurredAt: item.createdAt,
                    memo: item.presetTitle,
                    source: .manual,
                    expenseAccountID: item.categoryAccountID,
                    paymentAccountID: item.sourceAccountID,
                    amount: Money(amountMinor: item.amountMinor, currency: item.currency)
                )
            } catch let ledgerError as LedgerError {
                throw WidgetError.ledgerError(ledgerError)
            }

            let posted: PostedJournalEntry
            do {
                posted = try await store.post(draft)
            } catch let ledgerError as LedgerError {
                throw WidgetError.ledgerError(ledgerError)
            }

            postedEntries.append(posted)
            drainedIDs.insert(item.id)
        }

        // Remove only the items successfully committed so concurrent appends remain intact.
        try await appGroupStore.removeQuickLogItems(ids: drainedIDs)

        // Rebuild and publish refreshed snapshot with a single timeline reload.
        if let session = try await appGroupStore.loadSessionState() {
            let allAccounts = await store.allAccounts()
            let allEntries = await store.allEntries()
            let snapshot = try WidgetSnapshotBuilder.buildSnapshot(
                accounts: allAccounts.isEmpty ? accounts : allAccounts,
                entries: allEntries,
                monthlyBudgets: monthlyBudgets,
                currency: session.defaultCurrency,
                quickAddPresets: quickAddPresets,
                hideAllBalances: session.hideAllBalances,
                hideBalancesOnLockScreen: session.hideBalancesOnLockScreen,
                localeMode: session.localeMode,
                now: now
            )
            let coordinator = WidgetTimelineCoordinator(
                store: appGroupStore,
                reloadTrigger: reloadTrigger
            )
            try await coordinator.publishCommittedSnapshot(snapshot)
        } else {
            await reloadTrigger.reloadAllBudgelyTimelines()
        }

        return postedEntries
    }
}

#if canImport(AppIntents)
/// Interactive iOS 17+/18+ `AppIntent` invoked by WidgetKit preset quick-add buttons.
///
/// Writes an idempotent `WidgetQuickLogQueueItem` into the App Group queue without ever
/// storing auth tokens inside the extension process or bypassing `LedgerEngine`.
public struct QuickLogExpenseIntent: AppIntent {
    public static var title: LocalizedStringResource = "Catat Pengeluaran Cepat"
    public static var description = IntentDescription("Mencatat preset pengeluaran dari widget ke antrean Budgely.")
    public static var openAppWhenRun: Bool = false

    @Parameter(title: "Preset ID")
    public var presetID: String

    @Parameter(title: "Nama Preset")
    public var presetTitle: String

    @Parameter(title: "Nominal (Minor Units)")
    public var amountMinor: Int

    @Parameter(title: "Kode Mata Uang")
    public var currencyCode: String

    @Parameter(title: "Sumber Akun ID")
    public var sourceAccountID: String

    @Parameter(title: "Kategori Akun ID")
    public var categoryAccountID: String

    public init() {
        self.presetID = ""
        self.presetTitle = ""
        self.amountMinor = 0
        self.currencyCode = "IDR"
        self.sourceAccountID = ""
        self.categoryAccountID = ""
    }

    public init(preset: WidgetQuickLogPreset) {
        self.presetID = preset.id.uuidString
        self.presetTitle = preset.title
        self.amountMinor = Int(preset.amountMinor)
        self.currencyCode = preset.currency.code
        self.sourceAccountID = preset.sourceAccountID.uuidString
        self.categoryAccountID = preset.categoryAccountID.uuidString
    }

    public func perform() async throws -> some IntentResult {
        guard amountMinor > 0,
              let presetUUID = UUID(uuidString: presetID),
              let sourceUUID = UUID(uuidString: sourceAccountID),
              let categoryUUID = UUID(uuidString: categoryAccountID) else {
            throw WidgetError.invalidPresetAmount
        }

        let currency: Currency
        switch currencyCode.uppercased() {
        case "USD": currency = .usd
        case "SGD": currency = .sgd
        case "EUR": currency = .eur
        case "JPY": currency = .jpy
        case "MYR": currency = .myr
        default: currency = .idr
        }

        let preset = WidgetQuickLogPreset(
            id: presetUUID,
            title: presetTitle,
            emojiOrSymbol: "bolt.fill",
            amountMinor: Int64(amountMinor),
            currency: currency,
            sourceAccountID: sourceUUID,
            categoryAccountID: categoryUUID
        )

        let store = AppGroupContainerStore()
        #if canImport(WidgetKit)
        let trigger: any WidgetReloadTrigger = SystemWidgetReloadTrigger()
        #else
        let trigger: any WidgetReloadTrigger = NoOpWidgetReloadTrigger()
        #endif
        let handler = WidgetQuickLogHandler(appGroupStore: store, reloadTrigger: trigger)
        _ = try await handler.queuePresetExpense(preset: preset)
        return .result()
    }
}

#if !canImport(WidgetKit)
private struct NoOpWidgetReloadTrigger: WidgetReloadTrigger, Sendable {
    func reloadAllBudgelyTimelines() async {}
    func reloadTimeline(ofKind kind: String) async {}
}
#endif
#endif
