import XCTest
import Foundation
import CoreContracts
import BudgelyLedger
import BudgelyPersistence
import BudgelyWidgets
import BudgelyWidgetIntents

private actor SpyWidgetReloadTrigger: WidgetReloadTrigger {
    private(set) var reloadAllCount = 0
    private(set) var reloadedKinds: [String] = []

    func reloadAllBudgelyTimelines() async {
        reloadAllCount += 1
    }

    func reloadTimeline(ofKind kind: String) async {
        reloadedKinds.append(kind)
    }
}

final class WidgetsAndAppGroupTests: XCTestCase {
    private let userID = UUIDv7.generate()
    private let t0 = Date(timeIntervalSince1970: 1_735_200_000) // 2024-12-26T08:00:00Z (15:00 WIB)

    private func makeTempContainerURL() -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("budgely-appgroup-\(UUIDv7.generate().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock {
            try? FileManager.default.removeItem(at: dir)
        }
        return dir
    }

    private func makeAccount(
        name: String,
        type: AccountType,
        subtype: AccountSubtype,
        currency: Currency = .idr
    ) -> AccountDTO {
        AccountDTO(
            id: UUIDv7.generate(),
            userID: userID,
            name: name,
            type: type,
            subtype: subtype,
            currency: currency,
            createdAt: t0,
            updatedAt: t0
        )
    }

    // MARK: - AppGroupContainerStore Round-Trip

    func testAppGroupContainerStoreRoundTripAllFiles() async throws {
        let store = AppGroupContainerStore(containerURL: makeTempContainerURL())

        let session = AppGroupSessionState(
            activeUserID: userID,
            defaultCurrency: .idr,
            defaultPaymentAccountID: UUIDv7.generate(),
            defaultExpenseCategoryAccountID: UUIDv7.generate(),
            hideAllBalances: false,
            hideBalancesOnLockScreen: true,
            localeMode: .idID,
            updatedAt: t0
        )
        try await store.saveSessionState(session)
        let loadedSession = try await store.loadSessionState()
        XCTAssertEqual(loadedSession, session)

        let snapshot = WidgetSnapshot(
            generatedAt: t0,
            currency: .idr,
            netWorthMinor: 5_000_000,
            todaySpendMinor: 75_000,
            remainingDailyBudgetMinor: 120_000,
            monthlyBudgetUsedRatio: Decimal(sign: .plus, exponent: -2, significand: 45),
            monthlyBudgetStatus: .healthy,
            budiMoodState: .thriving,
            topAccounts: [],
            recentTransactions: [],
            quickAddPresets: [],
            hideAllBalances: false,
            hideBalancesOnLockScreen: true,
            localeMode: .idID
        )
        try await store.saveWidgetSnapshot(snapshot)
        let loadedSnapshot = try await store.loadWidgetSnapshot()
        XCTAssertEqual(loadedSnapshot, snapshot)

        let queueItem = WidgetQuickLogQueueItem(
            userID: userID,
            presetTitle: "Kopi",
            amountMinor: 25_000,
            currency: .idr,
            sourceAccountID: UUIDv7.generate(),
            categoryAccountID: UUIDv7.generate(),
            createdAt: t0
        )
        try await store.appendQuickLogItem(queueItem)
        try await store.appendQuickLogItem(queueItem) // idempotent duplicate ignored
        let queue = try await store.loadQuickLogQueue()
        XCTAssertEqual(queue.count, 1)
        XCTAssertEqual(queue.first, queueItem)

        let draft = CapturedTransactionDraft(
            userID: userID,
            amountMinor: 40_000,
            currency: .idr,
            intentKind: .expense,
            merchant: "Warung",
            occurredAt: t0,
            channel: .appleShortcut,
            externalFingerprint: "abc123",
            createdAt: t0
        )
        try await store.appendShortcutsStagingDraft(draft)
        let staging = try await store.loadShortcutsStagingQueue()
        XCTAssertEqual(staging, [draft])

        try await store.clearQuickLogQueue()
        try await store.clearShortcutsStagingQueue()
        let emptyQuickLog = try await store.loadQuickLogQueue()
        let emptyStaging = try await store.loadShortcutsStagingQueue()
        XCTAssertTrue(emptyQuickLog.isEmpty)
        XCTAssertTrue(emptyStaging.isEmpty)
    }

    // MARK: - WidgetSnapshotBuilder + Privacy Masking + Reload Budget

    func testWidgetSnapshotBuilderExcludesTransfersAndHonorsLockScreenMasking() async throws {
        let store = LocalFirstLedgerStore()
        let bca = makeAccount(name: "BCA", type: .asset, subtype: .bank)
        let gopay = makeAccount(name: "GoPay", type: .asset, subtype: .ewallet)
        let cash = makeAccount(name: "Cash", type: .asset, subtype: .cash)
        let savings = makeAccount(name: "Tabungan", type: .asset, subtype: .savings)
        let salary = makeAccount(name: "Gaji", type: .income, subtype: .salary)
        let food = makeAccount(name: "Makan", type: .expense, subtype: .food)
        let piutang = makeAccount(name: "Piutang Andi", type: .asset, subtype: .receivable)

        for account in [bca, gopay, cash, savings, salary, food, piutang] {
            try await store.registerAccount(account)
        }

        _ = try await store.post(try JournalBuilders.income(
            userID: userID,
            occurredAt: t0,
            memo: "Gaji",
            incomeAccountID: salary.id,
            destinationAccountID: bca.id,
            amount: Money(amountMinor: 10_000_000, currency: .idr)
        ))
        _ = try await store.post(try JournalBuilders.expense(
            userID: userID,
            occurredAt: t0.addingTimeInterval(60),
            memo: "Kopi",
            expenseAccountID: food.id,
            paymentAccountID: gopay.id,
            amount: Money(amountMinor: 35_000, currency: .idr)
        ))
        // Asset-to-asset transfer MUST NOT count as todaySpendMinor or monthly budget spend!
        _ = try await store.post(try JournalBuilders.transfer(
            userID: userID,
            occurredAt: t0.addingTimeInterval(120),
            memo: "Pindah ke Tabungan",
            fromAccount: bca,
            toAccount: savings,
            amount: Money(amountMinor: 4_000_000, currency: .idr)
        ))
        _ = try await store.post(try JournalBuilders.transfer(
            userID: userID,
            occurredAt: t0.addingTimeInterval(180),
            memo: "Tarik Tunai",
            fromAccount: bca,
            toAccount: cash,
            amount: Money(amountMinor: 500_000, currency: .idr)
        ))

        let foodBudget = BudgetRuleDTO(
            id: UUIDv7.generate(),
            userID: userID,
            categoryAccountID: food.id,
            period: .monthly,
            limit: Money(amountMinor: 2_000_000, currency: .idr)
        )
        let preset = WidgetQuickLogPreset(
            title: "Kopi",
            emojiOrSymbol: "☕",
            amountMinor: 25_000,
            currency: .idr,
            sourceAccountID: gopay.id,
            categoryAccountID: food.id
        )

        let snapshot = try WidgetSnapshotBuilder.buildSnapshot(
            accounts: await store.allAccounts(),
            entries: await store.allEntries(),
            monthlyBudgets: [foodBudget],
            currency: .idr,
            quickAddPresets: [preset],
            hideAllBalances: false,
            hideBalancesOnLockScreen: true,
            localeMode: .idID,
            now: t0.addingTimeInterval(300)
        )

        XCTAssertEqual(snapshot.netWorthMinor, 9_965_000)
        XCTAssertEqual(snapshot.todaySpendMinor, 35_000) // transfer excluded!
        XCTAssertEqual(snapshot.monthlyBudgetStatus, .healthy)
        XCTAssertEqual(snapshot.budiMoodState, .thriving) // high savings rate, low budget usage
        XCTAssertEqual(snapshot.topAccounts.count, 3) // max 3 non-receivable wallets
        XCTAssertEqual(snapshot.recentTransactions.count, 3)
        XCTAssertEqual(snapshot.quickAddPresets.count, 1)
        XCTAssertGreaterThan(snapshot.remainingDailyBudgetMinor, 0)

        // Lock Screen privacy masking
        XCTAssertEqual(WidgetSnapshotBuilder.formattedNetWorth(for: snapshot, isLockScreen: false), "Rp 9.965.000")
        XCTAssertEqual(WidgetSnapshotBuilder.formattedNetWorth(for: snapshot, isLockScreen: true), "Rp •••••••")
        XCTAssertEqual(WidgetSnapshotBuilder.formattedTodaySpend(for: snapshot, isLockScreen: true), "Rp •••••••")
        XCTAssertEqual(WidgetSnapshotBuilder.formattedRemainingDailyBudget(for: snapshot, isLockScreen: true), "Rp •••••••")

        // Reload budget discipline
        let appGroup = AppGroupContainerStore(containerURL: makeTempContainerURL())
        let spy = SpyWidgetReloadTrigger()
        let coordinator = WidgetTimelineCoordinator(store: appGroup, reloadTrigger: spy)

        let initialCount = await coordinator.reloadCallCount
        XCTAssertEqual(initialCount, 0)
        _ = try await coordinator.loadCurrentSnapshot()
        let countAfterRead = await coordinator.reloadCallCount
        XCTAssertEqual(countAfterRead, 0)

        try await coordinator.publishCommittedSnapshot(snapshot)
        let countAfterPublish = await coordinator.reloadCallCount
        let spyCount = await spy.reloadAllCount
        XCTAssertEqual(countAfterPublish, 1)
        XCTAssertEqual(spyCount, 1)
    }

    // MARK: - Interactive Quick Log Queue -> Ledger Drain

    func testWidgetQuickLogQueueAndDrainPostsBalancedIdempotentEntry() async throws {
        let appGroup = AppGroupContainerStore(containerURL: makeTempContainerURL())
        let spy = SpyWidgetReloadTrigger()
        let handler = WidgetQuickLogHandler(appGroupStore: appGroup, reloadTrigger: spy)
        let ledgerStore = LocalFirstLedgerStore()

        let gopay = makeAccount(name: "GoPay", type: .asset, subtype: .ewallet)
        let food = makeAccount(name: "Makan", type: .expense, subtype: .food)
        try await ledgerStore.registerAccount(gopay)
        try await ledgerStore.registerAccount(food)

        try await appGroup.saveSessionState(
            AppGroupSessionState(
                activeUserID: userID,
                defaultCurrency: .idr,
                defaultPaymentAccountID: gopay.id,
                defaultExpenseCategoryAccountID: food.id,
                hideAllBalances: false,
                hideBalancesOnLockScreen: true,
                localeMode: .idID,
                updatedAt: t0
            )
        )

        let preset = WidgetQuickLogPreset(
            title: "Kopi 25rb",
            emojiOrSymbol: "☕",
            amountMinor: 25_000,
            currency: .idr,
            sourceAccountID: gopay.id,
            categoryAccountID: food.id
        )

        // Queue with explicit idempotency key
        let key = UUIDv7.generate()
        let item = try await handler.queuePresetExpense(preset: preset, idempotencyKey: key, at: t0)
        XCTAssertEqual(item.idempotencyKey, key)

        // Re-queueing same key does not duplicate
        _ = try await handler.queuePresetExpense(preset: preset, idempotencyKey: key, at: t0)
        let queued = try await appGroup.loadQuickLogQueue()
        XCTAssertEqual(queued.count, 1)

        // Drain into LocalFirstLedgerStore
        let posted = try await handler.drainQueuedQuickLogs(
            accounts: await ledgerStore.allAccounts(),
            quickAddPresets: [preset],
            into: ledgerStore,
            at: t0.addingTimeInterval(60)
        )
        XCTAssertEqual(posted.count, 1)
        XCTAssertEqual(posted[0].idempotencyKey, key)

        let remainingQueue = try await appGroup.loadQuickLogQueue()
        XCTAssertTrue(remainingQueue.isEmpty)

        let entries = await ledgerStore.allEntries()
        try AccountBalanceCalculator.verifyZeroSumTrialBalance(entries: entries)
        XCTAssertEqual(try AccountBalanceCalculator.balance(for: food, entries: entries).amountMinor, 25_000)
        XCTAssertEqual(try AccountBalanceCalculator.balance(for: gopay, entries: entries).amountMinor, -25_000)

        // Outbox contains the committed journal entry
        let outbox = await ledgerStore.allOutboxItems().filter { $0.entityType == .journalEntry }
        XCTAssertEqual(outbox.count, 1)
        XCTAssertEqual(outbox[0].idempotencyKey, key)

        // Refreshed snapshot persisted automatically
        let updatedSnapshot = try await appGroup.loadWidgetSnapshot()
        XCTAssertEqual(updatedSnapshot?.todaySpendMinor, 25_000)
        XCTAssertEqual(updatedSnapshot?.netWorthMinor, -25_000)
    }
}
