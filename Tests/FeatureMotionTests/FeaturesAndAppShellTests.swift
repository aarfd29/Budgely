import XCTest
import Foundation
@testable import CoreContracts
@testable import BudgelyLedger
@testable import BudgelyBudgets
@testable import BudgelyPersistence
@testable import BudgelySecurity
@testable import BudgelyMotion3D
import BudgelyCaptureAI
import BudgelyCollaboration
import BudgelyExports
import BudgelyWidgets
import BudgelyWidgetIntents
@testable import BudgelyFeatures
@testable import BudgelyAppShell

// MARK: - Test Doubles

private actor MockBiometricAuthProvider: BiometricAuthProvider {
    private var nextResult: BiometricAuthResult
    private(set) var callCount: Int = 0

    init(nextResult: BiometricAuthResult = .authenticated) {
        self.nextResult = nextResult
    }

    func setNextResult(_ result: BiometricAuthResult) {
        nextResult = result
    }

    func canEvaluateBiometrics() async -> Bool {
        true
    }

    func authenticate(reason: String, allowPasscodeFallback: Bool) async -> BiometricAuthResult {
        callCount += 1
        return nextResult
    }
}

private actor InMemorySecretStore: SecretStore {
    private var storage: [String: Data] = [:]

    func save(_ data: Data, forKey key: String) async throws {
        storage[key] = data
    }

    func read(forKey key: String) async throws -> Data? {
        storage[key]
    }

    func delete(forKey key: String) async throws {
        storage.removeValue(forKey: key)
    }

    func clearAll() async throws {
        storage.removeAll()
    }
}

private actor SpyWidgetReloadTrigger: WidgetReloadTrigger {
    private(set) var reloadAllCount: Int = 0
    private(set) var lastKind: String?

    func reloadAllBudgelyTimelines() async {
        reloadAllCount += 1
    }

    func reloadTimeline(ofKind kind: String) async {
        lastKind = kind
    }
}

// MARK: - Tests

@MainActor
final class FeaturesAndAppShellTests: XCTestCase {
    func testOnboardingOpeningBalancesAreZeroSumAndUnlockWorks() async throws {
        let userID = UUIDv7.generate()
        let store = LocalFirstLedgerStore()
        let auth = MockBiometricAuthProvider(nextResult: .authenticated)
        let lockManager = BiometricLockManager(authProvider: auth, startLocked: true)

        let vm = OnboardingViewModel(
            userID: userID,
            store: store,
            lockManager: lockManager
        )
        vm.displayName = "Budi User"
        vm.nextStep()
        XCTAssertEqual(vm.step, 2)
        vm.openingCashMinor = 500_000
        vm.openingBankMinor = 10_000_000
        vm.nextStep()
        XCTAssertEqual(vm.step, 3)

        let setup = try await vm.completeOnboarding()
        XCTAssertTrue(vm.isCompleted)
        XCTAssertEqual(setup.postedEntries.count, 2)

        let allEntries = await store.allEntries()
        try AccountBalanceCalculator.verifyZeroSumTrialBalance(entries: allEntries)

        let unlocked = await vm.unlockWithBiometrics()
        XCTAssertTrue(unlocked)
    }

    func testDashboardTransactionsQuickAddAnalyticsBudgetsEndToEnd() async throws {
        let userID = UUIDv7.generate()
        let store = LocalFirstLedgerStore()
        let now = Date(timeIntervalSince1970: 1_766_000_000)

        let bca = AccountDTO(id: UUIDv7.generate(), userID: userID, name: "BCA Utama", type: .asset, subtype: .bank, currency: .idr, createdAt: now, updatedAt: now)
        let gopay = AccountDTO(id: UUIDv7.generate(), userID: userID, name: "GoPay", type: .asset, subtype: .ewallet, currency: .idr, createdAt: now, updatedAt: now)
        let savings = AccountDTO(id: UUIDv7.generate(), userID: userID, name: "Dana Darurat", type: .asset, subtype: .emergencyFund, currency: .idr, createdAt: now, updatedAt: now)
        let salary = AccountDTO(id: UUIDv7.generate(), userID: userID, name: "Gaji", type: .income, subtype: .salary, currency: .idr, createdAt: now, updatedAt: now)
        let food = AccountDTO(id: UUIDv7.generate(), userID: userID, name: "Makan", type: .expense, subtype: .food, currency: .idr, createdAt: now, updatedAt: now)

        for acct in [bca, gopay, savings, salary, food] {
            try await store.registerAccount(acct)
        }

        // QuickAdd: income 10,000,000 + numpad overflow guard
        let quickAdd = QuickAddViewModel(userID: userID, store: store, currency: .idr, mode: .income, occurredAt: now)
        quickAdd.setAmountMinor(10_000_000)
        quickAdd.sourceAccountID = bca.id
        quickAdd.categoryAccountID = salary.id
        quickAdd.note = "Gaji Desember"
        var accounts = await store.allAccounts()
        _ = try await quickAdd.commitTransaction(accounts: accounts)

        // Numpad overflow safety
        quickAdd.clear()
        quickAdd.setAmountMinor(QuickAddViewModel.maxInputMinor)
        XCTAssertFalse(quickAdd.appendDigit(9))
        XCTAssertFalse(quickAdd.appendDoubleZero())
        quickAdd.backspace()
        XCTAssertEqual(quickAdd.amountMinor, QuickAddViewModel.maxInputMinor / 10)

        // QuickAdd: transfer 2,000,000 BCA -> GoPay (asset-to-asset, net worth unchanged!)
        quickAdd.clear()
        quickAdd.mode = .transfer
        quickAdd.sourceAccountID = bca.id
        quickAdd.destinationAccountID = gopay.id
        XCTAssertTrue(quickAdd.appendDigit(2))
        XCTAssertTrue(quickAdd.appendDoubleZero())
        quickAdd.setAmountMinor(2_000_000)
        quickAdd.note = "Top-up GoPay"
        _ = try await quickAdd.commitTransaction(accounts: accounts)

        // QuickAdd: expense 600,000 food
        quickAdd.mode = .expense
        quickAdd.sourceAccountID = gopay.id
        quickAdd.categoryAccountID = food.id
        quickAdd.setAmountMinor(600_000)
        quickAdd.note = "Kopi & makan"
        let foodEntry = try await quickAdd.commitTransaction(accounts: accounts)

        // Dashboard verification
        accounts = await store.allAccounts()
        var entries = await store.allEntries()
        let dashboard = DashboardViewModel(baseCurrency: .idr)
        dashboard.refresh(
            accounts: accounts,
            entries: entries,
            virtualCardCount: 2,
            savingsRate: Decimal(sign: .plus, exponent: -2, significand: 30),
            maxBudgetUsageRatio: Decimal(sign: .plus, exponent: -2, significand: 60)
        )
        XCTAssertEqual(dashboard.netWorthMinor, 9_400_000)
        XCTAssertEqual(dashboard.virtualCardCount, 2)
        XCTAssertEqual(dashboard.budiState, .thriving)
        dashboard.toggleBalanceVisibility()
        XCTAssertTrue(dashboard.isBalanceHidden)

        // Analytics verification (transfers strictly excluded from expenses!)
        let analytics = AnalyticsViewModel(currency: .idr, period: .month)
        analytics.refresh(accounts: accounts, entries: entries, asOf: now)
        XCTAssertEqual(analytics.incomeTotalMinor, 10_000_000)
        XCTAssertEqual(analytics.expenseTotalMinor, 600_000)
        XCTAssertEqual(analytics.netTotalMinor, 9_400_000)
        XCTAssertEqual(analytics.categorySlices.count, 1)
        XCTAssertEqual(analytics.budiState, .analyst)
        XCTAssertNotNil(analytics.healthReport)

        // BudgetsSettings verification
        let budgets = BudgetsSettingsViewModel(selectedPeriod: .monthly)
        let ruleHealthy = BudgetRuleDTO(id: UUIDv7.generate(), userID: userID, categoryAccountID: food.id, period: .monthly, limit: Money(amountMinor: 1_000_000, currency: .idr))
        let ruleCaution = BudgetRuleDTO(id: UUIDv7.generate(), userID: userID, categoryAccountID: food.id, period: .monthly, limit: Money(amountMinor: 1_000_000, currency: .idr))
        let ruleDanger = BudgetRuleDTO(id: UUIDv7.generate(), userID: userID, categoryAccountID: food.id, period: .monthly, limit: Money(amountMinor: 1_000_000, currency: .idr))
        let ruleExceeded = BudgetRuleDTO(id: UUIDv7.generate(), userID: userID, categoryAccountID: food.id, period: .monthly, limit: Money(amountMinor: 1_000_000, currency: .idr))
        try budgets.evaluateExplicitBudgets(rulesWithSpent: [
            (ruleHealthy, "Healthy", 500_000),
            (ruleCaution, "Caution", 750_000),
            (ruleDanger, "Danger", 950_000),
            (ruleExceeded, "Exceeded", 1_200_000),
        ])
        let statusesByName = Dictionary(uniqueKeysWithValues: budgets.budgetRows.map { ($0.categoryName, $0.utilization.status) })
        XCTAssertEqual(statusesByName["Healthy"], .healthy)
        XCTAssertEqual(statusesByName["Caution"], .caution)
        XCTAssertEqual(statusesByName["Danger"], .danger)
        XCTAssertEqual(statusesByName["Exceeded"], .exceeded)

        // Transactions search + immutable reversal (never deletes original!)
        let txVM = TransactionsViewModel(store: store, stagingCount: 2)
        txVM.updateSearchQuery("kopi")
        let searchHits = txVM.filteredEntries(accounts: accounts, entries: entries)
        XCTAssertEqual(searchHits.count, 1)
        XCTAssertEqual(searchHits[0].id, foodEntry.id)

        let reversal = try await txVM.reverseEntry(entryID: foodEntry.id, reason: "Test reversal", at: now)
        XCTAssertEqual(reversal.reversalOfID, foodEntry.id)
        entries = await store.allEntries()
        XCTAssertEqual(entries.count, 4) // Original preserved + reversal appended
        try AccountBalanceCalculator.verifyZeroSumTrialBalance(entries: entries)
    }

    func testVirtualCardVaultAndRouterBackgroundPrivacyFlow() async throws {
        let userID = UUIDv7.generate()
        let linkedAccountID = UUIDv7.generate()
        let auth = MockBiometricAuthProvider(nextResult: .authenticated)
        let secretStore = InMemorySecretStore()
        let vaultManager = VirtualCardVaultManager(secretStore: secretStore, authProvider: auth)
        let lockManager = BiometricLockManager(authProvider: auth, startLocked: false)
        let leaseManager = BudiViewportLeaseManager()
        _ = await leaseManager.acquireLease(for: "dashboard_hero")

        let cardVM = VirtualCardVaultViewModel(userID: userID, vaultManager: vaultManager)
        let router = BudgelyAppRouter(
            initialRoute: .mainTabs,
            lockManager: lockManager,
            virtualCardVault: vaultManager,
            leaseManager: leaseManager,
            virtualCardViewModel: cardVM
        )

        // Invalid last4 rejected
        do {
            try await cardVM.addCard(
                linkedAccountID: linkedAccountID,
                displayName: "Bad Card",
                issuerName: "BCA",
                cardholderName: "User",
                cardKind: .virtual,
                network: .visa,
                last4: "12ab",
                expiryMonth: 8,
                expiryYear: 2029
            )
            XCTFail("Expected invalid last4 error")
        } catch {
            XCTAssertEqual(error as? VirtualCardError, .invalidLast4)
        }

        // Invalid expiry rejected
        do {
            try await cardVM.addCard(
                linkedAccountID: linkedAccountID,
                displayName: "Bad Expiry",
                issuerName: "BCA",
                cardholderName: "User",
                cardKind: .virtual,
                network: .visa,
                last4: "4821",
                expiryMonth: 13,
                expiryYear: 2029
            )
            XCTFail("Expected invalid expiry error")
        } catch {
            XCTAssertEqual(error as? VirtualCardError, .invalidExpiry(month: 13, year: 2029))
        }

        // Valid card with Keychain-only number & VA
        let t0 = Date(timeIntervalSince1970: 1_766_000_000)
        let card = try await cardVM.addCard(
            linkedAccountID: linkedAccountID,
            displayName: "Mandiri Visa Credit",
            issuerName: "Mandiri",
            cardholderName: "Aaraf",
            cardKind: .credit,
            network: .visa,
            last4: "9104",
            expiryMonth: 8,
            expiryYear: 2029,
            themeStyle: .obsidianGold,
            creditLimitMinor: 10_000_000,
            fullNumberDigits: "4532100977429104",
            virtualAccountNumber: "700122489104",
            at: t0
        )

        // Credit utilization ratio exact Decimal
        XCTAssertEqual(
            cardVM.creditUtilization(card: card, currentBalanceMinor: 2_400_000),
            Decimal(sign: .plus, exponent: -2, significand: 24)
        )

        // Reveal requires fresh FaceID and auto-hides after 30s
        _ = try await cardVM.requestReveal(cardID: card.id, at: t0)
        XCTAssertEqual(cardVM.activeRevealText, "4532100977429104")
        XCTAssertEqual(cardVM.activeRevealVA, "700122489104")
        XCTAssertEqual(cardVM.flipState(for: card.id).face, .back)

        await cardVM.tickCountdown(now: t0.addingTimeInterval(10))
        XCTAssertEqual(cardVM.flipState(for: card.id).remainingRevealSeconds, 20)

        await cardVM.tickCountdown(now: t0.addingTimeInterval(31))
        XCTAssertNil(cardVM.activeRevealText)
        XCTAssertEqual(cardVM.flipState(for: card.id).face, .front)

        // Freeze toggle
        try await cardVM.toggleFreeze(cardID: card.id, at: t0)
        XCTAssertTrue(cardVM.selectedCard?.isFrozen ?? false)
        XCTAssertTrue(cardVM.flipState(for: card.id).isFrozen)

        // Re-reveal then send app to background via BudgelyAppRouter (immediate grace period)
        _ = try await cardVM.requestReveal(cardID: card.id, at: t0.addingTimeInterval(40))
        XCTAssertNotNil(cardVM.activeRevealText)

        var callbackCount = 0
        cardVM.onRevealStateChanged = {
            callbackCount += 1
        }
        let versionBeforeHide = cardVM.stateVersion

        await router.handleLifecyclePhase(.background, at: t0.addingTimeInterval(45))
        XCTAssertTrue(router.isPrivacyShieldActive)
        XCTAssertNil(cardVM.activeRevealText)
        XCTAssertEqual(cardVM.flipState(for: card.id).face, .front)
        XCTAssertGreaterThan(cardVM.stateVersion, versionBeforeHide)
        XCTAssertEqual(callbackCount, 1)
        let activeOwner = await leaseManager.activeOwnerID
        XCTAssertNil(activeOwner)
        let vaultSession = await vaultManager.activeRevealSession(forCardID: card.id, at: t0.addingTimeInterval(45))
        XCTAssertNil(vaultSession)
    }

    func testLifecycleBackgroundLocksImmediateAndInactiveRespectsOneMinuteGrace() async throws {
        let userID = UUIDv7.generate()
        let linkedAccountID = UUIDv7.generate()
        let store = LocalFirstLedgerStore()
        let auth = MockBiometricAuthProvider(nextResult: .authenticated)
        let secretStore = InMemorySecretStore()
        let vaultManager = VirtualCardVaultManager(secretStore: secretStore, authProvider: auth)
        let leaseManager = BudiViewportLeaseManager()

        // Case 1: .immediate grace period locks on .background -> .active
        let immediateLock = BiometricLockManager(authProvider: auth, gracePeriod: .immediate, startLocked: false)
        let onboardingVM = OnboardingViewModel(userID: userID, store: store, lockManager: immediateLock, initialGateMode: .onboarding)
        let cardVM = VirtualCardVaultViewModel(userID: userID, vaultManager: vaultManager)
        let router = BudgelyAppRouter(
            initialRoute: .mainTabs,
            lockManager: immediateLock,
            virtualCardVault: vaultManager,
            leaseManager: leaseManager,
            virtualCardViewModel: cardVM,
            onboardingViewModel: onboardingVM
        )

        let t0 = Date(timeIntervalSince1970: 1_766_100_000)
        await router.handleLifecyclePhase(.background, at: t0)
        XCTAssertTrue(router.isPrivacyShieldActive)

        await router.handleLifecyclePhase(.active, at: t0.addingTimeInterval(1))
        let isLockedAfterBg = await immediateLock.isLocked
        XCTAssertTrue(isLockedAfterBg)
        XCTAssertEqual(router.route, .biometricLock)
        XCTAssertEqual(onboardingVM.gateMode, .biometricLock)
        // On the dedicated .biometricLock screen while active, shield drops so Face ID unlock button is tappable!
        XCTAssertFalse(router.isPrivacyShieldActive)

        // Unlocking clears lock and lowers shield
        let didUnlock = await onboardingVM.unlockWithBiometrics()
        XCTAssertTrue(didUnlock)
        router.setRoute(.mainTabs)
        await router.handleLifecyclePhase(.active, at: t0.addingTimeInterval(2))
        XCTAssertFalse(router.isPrivacyShieldActive)
        XCTAssertEqual(router.route, .mainTabs)

        // Case 2: .oneMinute grace period: .inactive -> .active hides cards & pauses 3D but does NOT lock
        let graceLock = BiometricLockManager(authProvider: auth, gracePeriod: .oneMinute, startLocked: false)
        let graceCardVM = VirtualCardVaultViewModel(userID: userID, vaultManager: vaultManager)
        let card = try await graceCardVM.addCard(
            linkedAccountID: linkedAccountID,
            displayName: "BCA Virtual",
            issuerName: "BCA",
            cardholderName: "User",
            cardKind: .virtual,
            network: .visa,
            last4: "4821",
            expiryMonth: 5,
            expiryYear: 2028,
            fullNumberDigits: "4532000011114821",
            at: t0
        )
        _ = try await graceCardVM.requestReveal(cardID: card.id, at: t0)
        _ = await leaseManager.acquireLease(for: "dashboard_hero")

        let graceRouter = BudgelyAppRouter(
            initialRoute: .mainTabs,
            lockManager: graceLock,
            virtualCardVault: vaultManager,
            leaseManager: leaseManager,
            virtualCardViewModel: graceCardVM
        )

        await graceRouter.handleLifecyclePhase(.inactive, at: t0.addingTimeInterval(5))
        XCTAssertTrue(graceRouter.isPrivacyShieldActive)
        XCTAssertNil(graceCardVM.activeRevealText)
        let pausedOwner = await leaseManager.activeOwnerID
        XCTAssertNil(pausedOwner)

        await graceRouter.handleLifecyclePhase(.active, at: t0.addingTimeInterval(6))
        let stillUnlocked = await graceLock.isLocked
        XCTAssertFalse(stillUnlocked)
        XCTAssertEqual(graceRouter.route, .mainTabs)
        XCTAssertFalse(graceRouter.isPrivacyShieldActive)
    }

    func testDashboardRecentRowsComputesMultiLegAmountAndDetectsTransfers() async throws {
        let userID = UUIDv7.generate()
        let store = LocalFirstLedgerStore()
        let now = Date(timeIntervalSince1970: 1_766_200_000)

        let bca = AccountDTO(id: UUIDv7.generate(), userID: userID, name: "BCA", type: .asset, subtype: .bank, currency: .idr, createdAt: now, updatedAt: now)
        let gopay = AccountDTO(id: UUIDv7.generate(), userID: userID, name: "GoPay", type: .asset, subtype: .ewallet, currency: .idr, createdAt: now, updatedAt: now)
        let food = AccountDTO(id: UUIDv7.generate(), userID: userID, name: "Makan", type: .expense, subtype: .food, currency: .idr, createdAt: now, updatedAt: now)
        let fee = AccountDTO(id: UUIDv7.generate(), userID: userID, name: "Biaya Admin", type: .expense, subtype: .transferFee, currency: .idr, createdAt: now, updatedAt: now)

        for acct in [bca, gopay, food, fee] {
            try await store.registerAccount(acct)
        }

        // Pure asset transfer
        let transferEntry = try await store.post(try JournalBuilders.transfer(
            userID: userID,
            occurredAt: now,
            memo: "Top-up GoPay",
            fromAccount: bca,
            toAccount: gopay,
            amount: Money(amountMinor: 500_000, currency: .idr)
        ))

        // Multi-leg transfer with admin fee (total debit = 500,000 + 2,500 = 502,500)
        let feeTransfer = try await store.post(try JournalBuilders.transfer(
            userID: userID,
            occurredAt: now.addingTimeInterval(60),
            memo: "Transfer + admin",
            fromAccount: bca,
            toAccount: gopay,
            amount: Money(amountMinor: 500_000, currency: .idr),
            adminFee: Money(amountMinor: 2_500, currency: .idr),
            feeExpenseAccount: fee
        ))

        let accounts = await store.allAccounts()
        let entries = await store.allEntries()
        let vm = DashboardViewModel(baseCurrency: .idr)
        vm.refresh(accounts: accounts, entries: entries)

        let feeRow = try XCTUnwrap(vm.recentRows.first(where: { $0.id == feeTransfer.id }))
        XCTAssertEqual(feeRow.primaryAmount?.amountMinor, 502_500)
        XCTAssertFalse(feeRow.isTransfer) // includes fee expense leg

        let pureTransferRow = try XCTUnwrap(vm.recentRows.first(where: { $0.id == transferEntry.id }))
        XCTAssertEqual(pureTransferRow.primaryAmount?.amountMinor, 500_000)
        XCTAssertTrue(pureTransferRow.isTransfer)
    }

    func testQuickAddLiveIndonesianNLPParsingAndApplyCapturedDraft() async throws {
        let userID = UUIDv7.generate()
        let store = LocalFirstLedgerStore()
        let now = Date(timeIntervalSince1970: 1_766_300_000)

        let bca = AccountDTO(id: UUIDv7.generate(), userID: userID, name: "BCA Utama", type: .asset, subtype: .bank, institutionCode: "bca", currency: .idr, createdAt: now, updatedAt: now)
        let gopay = AccountDTO(id: UUIDv7.generate(), userID: userID, name: "GoPay", type: .asset, subtype: .ewallet, institutionCode: "gopay", currency: .idr, createdAt: now, updatedAt: now)
        let ovo = AccountDTO(id: UUIDv7.generate(), userID: userID, name: "OVO", type: .asset, subtype: .ewallet, institutionCode: "ovo", currency: .idr, createdAt: now, updatedAt: now)
        let food = AccountDTO(id: UUIDv7.generate(), userID: userID, name: "Makan & Kopi", type: .expense, subtype: .food, currency: .idr, createdAt: now, updatedAt: now)
        for acct in [bca, gopay, ovo, food] {
            try await store.registerAccount(acct)
        }
        let accounts = await store.allAccounts()

        let qa = QuickAddViewModel(userID: userID, store: store, currency: .idr, occurredAt: now)

        // Expense: "kopi 35rb pakai gopay"
        let coffeeDraft = try XCTUnwrap(qa.parseNLPText("kopi 35rb pakai gopay", accounts: accounts, referenceDate: now))
        XCTAssertEqual(coffeeDraft.amountMinor, 35_000)
        XCTAssertEqual(coffeeDraft.intentKind, .expense)
        XCTAssertEqual(coffeeDraft.suggestedSourceAccountID, gopay.id)
        XCTAssertEqual(coffeeDraft.suggestedCategoryAccountID, food.id)

        qa.applyCapturedDraft(coffeeDraft, accounts: accounts)
        XCTAssertEqual(qa.amountMinor, 35_000)
        XCTAssertEqual(qa.mode, .expense)
        XCTAssertEqual(qa.sourceAccountID, gopay.id)
        XCTAssertEqual(qa.categoryAccountID, food.id)

        // Transfer: "tf 500k bca ke ovo"
        let transferDraft = try XCTUnwrap(qa.parseNLPText("tf 500k bca ke ovo", accounts: accounts, referenceDate: now))
        XCTAssertEqual(transferDraft.amountMinor, 500_000)
        XCTAssertEqual(transferDraft.intentKind, .transfer)
        XCTAssertEqual(transferDraft.suggestedSourceAccountID, bca.id)
        XCTAssertEqual(transferDraft.suggestedDestinationAccountID, ovo.id)

        qa.applyCapturedDraft(transferDraft, accounts: accounts)
        XCTAssertEqual(qa.amountMinor, 500_000)
        XCTAssertEqual(qa.mode, .transfer)
        XCTAssertEqual(qa.sourceAccountID, bca.id)
        XCTAssertEqual(qa.destinationAccountID, ovo.id)
    }

    func testStagingQueueDuplicateFlagAndBalancedConfirm() async throws {
        let userID = UUIDv7.generate()
        let store = LocalFirstLedgerStore()
        let now = Date(timeIntervalSince1970: 1_766_400_000)

        let gopay = AccountDTO(id: UUIDv7.generate(), userID: userID, name: "GoPay", type: .asset, subtype: .ewallet, institutionCode: "gopay", currency: .idr, createdAt: now, updatedAt: now)
        let food = AccountDTO(id: UUIDv7.generate(), userID: userID, name: "Makan", type: .expense, subtype: .food, currency: .idr, createdAt: now, updatedAt: now)
        try await store.registerAccount(gopay)
        try await store.registerAccount(food)

        let stagingVM = StagingQueueViewModel(userID: userID)
        let parser = VoiceChatNLPParser()
        let first = try parser.parse("kopi kenangan 45rb pakai gopay", userID: userID, channel: .appleShortcut, occurredAt: now, sourceAccountID: gopay.id)
        let second = try parser.parse("kopi kenangan 45rb pakai gopay", userID: userID, channel: .ocrReceipt, occurredAt: now.addingTimeInterval(120), sourceAccountID: gopay.id)

        _ = await stagingVM.enqueue(first)
        let flagged = await stagingVM.enqueue(second)
        XCTAssertEqual(flagged.status, .possibleDuplicate)
        XCTAssertEqual(stagingVM.duplicateCount, 1)
        XCTAssertEqual(stagingVM.pendingDrafts.count, 2)

        _ = try await stagingVM.confirmDraft(
            id: first.id,
            sourceAccount: gopay,
            categoryAccount: food,
            into: store
        )
        XCTAssertEqual(stagingVM.pendingDrafts.count, 1)
        let entries = await store.allEntries()
        XCTAssertEqual(entries.count, 1)
        try AccountBalanceCalculator.verifyZeroSumTrialBalance(entries: entries)
    }

    func testSplitBillCollabViewModelEqualSplitPartialSettlementZeroDoubleCount() async throws {
        let userID = UUIDv7.generate()
        let store = LocalFirstLedgerStore()
        let now = Date(timeIntervalSince1970: 1_766_500_000)

        let bca = AccountDTO(id: UUIDv7.generate(), userID: userID, name: "BCA", type: .asset, subtype: .bank, currency: .idr, createdAt: now, updatedAt: now)
        let food = AccountDTO(id: UUIDv7.generate(), userID: userID, name: "Makan Malam", type: .expense, subtype: .food, currency: .idr, createdAt: now, updatedAt: now)
        let andiRec = AccountDTO(id: UUIDv7.generate(), userID: userID, name: "Andi", type: .asset, subtype: .receivable, currency: .idr, createdAt: now, updatedAt: now)
        let budiRec = AccountDTO(id: UUIDv7.generate(), userID: userID, name: "Budi", type: .asset, subtype: .receivable, currency: .idr, createdAt: now, updatedAt: now)
        for acct in [bca, food, andiRec, budiRec] {
            try await store.registerAccount(acct)
        }

        let collabVM = SplitBillCollabViewModel(userID: userID, currency: .idr)
        let created = try await collabVM.createEqualSplitPaidByMe(
            title: "Makan Malam",
            totalMinor: 100_000,
            paymentAccount: bca,
            myExpenseAccount: food,
            friendReceivables: [
                (name: "Andi", contactHandle: "@andi", account: andiRec),
                (name: "Budi", contactHandle: "@budi", account: budiRec),
            ],
            occurredAt: now,
            into: store
        )

        // Conservation: 33_334 (me) + 33_333 (Andi) + 33_333 (Budi) == 100_000
        XCTAssertEqual(created.group.outstandingMinor, 66_666)
        XCTAssertEqual(collabVM.totalReceivableMinor, 66_666)
        XCTAssertEqual(collabVM.totalPayableMinor, 0)
        XCTAssertTrue(collabVM.lastShareText.contains("Makan Malam"))

        // Partial settlement from Andi (20,000) -> zero double-counted expense!
        let andiParticipant = try XCTUnwrap(created.group.participants.first(where: { $0.displayName == "Andi" }))
        _ = try await collabVM.settleShare(
            groupID: created.group.id,
            participantID: andiParticipant.id,
            amountMinor: 20_000,
            settlementAccount: bca,
            counterpartyAccount: andiRec,
            at: now.addingTimeInterval(3600),
            into: store
        )

        XCTAssertEqual(collabVM.totalReceivableMinor, 46_666)
        let allAccounts = await store.allAccounts()
        let allEntries = await store.allEntries()
        let foodBalance = try AccountBalanceCalculator.balance(for: food, entries: allEntries)
        XCTAssertEqual(foodBalance.amountMinor, 33_334) // Strictly my share — settlement did NOT add expense!
        try AccountBalanceCalculator.verifyZeroSumTrialBalance(entries: allEntries)
        _ = allAccounts
    }

    func testStagingQueueExplicitOverrideTakesPrecedenceOverHeuristic() async throws {
        let userID = UUIDv7.generate()
        let store = LocalFirstLedgerStore()
        let now = Date(timeIntervalSince1970: 1_766_600_000)

        let gopay = AccountDTO(id: UUIDv7.generate(), userID: userID, name: "GoPay", type: .asset, subtype: .ewallet, institutionCode: "gopay", currency: .idr, createdAt: now, updatedAt: now)
        let bca = AccountDTO(id: UUIDv7.generate(), userID: userID, name: "BCA", type: .asset, subtype: .bank, institutionCode: "bca", currency: .idr, createdAt: now, updatedAt: now)
        let food = AccountDTO(id: UUIDv7.generate(), userID: userID, name: "Makan", type: .expense, subtype: .food, currency: .idr, createdAt: now, updatedAt: now)
        let entertainment = AccountDTO(id: UUIDv7.generate(), userID: userID, name: "Hiburan", type: .expense, subtype: .entertainment, currency: .idr, createdAt: now, updatedAt: now)

        for acct in [gopay, bca, food, entertainment] {
            try await store.registerAccount(acct)
        }
        let accounts = await store.allAccounts()

        let stagingVM = StagingQueueViewModel(userID: userID)
        let draft = try VoiceChatNLPParser().parse("kopi 35rb pakai gopay", userID: userID, channel: .chatNLP, occurredAt: now)
        let staged = await stagingVM.enqueue(draft)

        // Override heuristic (gopay + food) -> (bca + entertainment)
        stagingVM.setOverrideSourceAccountID(bca.id, for: staged.id)
        stagingVM.setOverrideCategoryAccountID(entertainment.id, for: staged.id)

        let posted = try await stagingVM.confirmDraft(id: staged.id, accounts: accounts, into: store)
        let debitLine = try XCTUnwrap(posted.lines.first(where: { $0.side == .debit }))
        let creditLine = try XCTUnwrap(posted.lines.first(where: { $0.side == .credit }))
        XCTAssertEqual(debitLine.accountID, entertainment.id)
        XCTAssertEqual(creditLine.accountID, bca.id)
        XCTAssertNil(stagingVM.overrideSourceAccountID[staged.id])
        XCTAssertNil(stagingVM.overrideCategoryAccountID[staged.id])
    }

    func testExportCenterViewModelCSVPDFAESBackupAndErrorHandling() async throws {
        let userID = UUIDv7.generate()
        let store = LocalFirstLedgerStore()
        let now = Date(timeIntervalSince1970: 1_766_700_000)

        let bca = AccountDTO(id: UUIDv7.generate(), userID: userID, name: "BCA", type: .asset, subtype: .bank, currency: .idr, createdAt: now, updatedAt: now)
        let food = AccountDTO(id: UUIDv7.generate(), userID: userID, name: "Makan", type: .expense, subtype: .food, currency: .idr, createdAt: now, updatedAt: now)
        try await store.registerAccount(bca)
        try await store.registerAccount(food)
        _ = try await store.post(try JournalBuilders.expense(
            userID: userID,
            occurredAt: now,
            memo: "=HYPERLINK(\"http://evil\")",
            expenseAccountID: food.id,
            paymentAccountID: bca.id,
            amount: Money(amountMinor: 50_000, currency: .idr)
        ))

        let accounts = await store.allAccounts()
        let entries = await store.allEntries()

        let vm = ExportCenterViewModel(
            userID: userID,
            currency: .idr,
            localeMode: .idID,
            csvMode: .humanFriendly,
            pdfPeriod: .monthly(year: 2026, month: 12),
            kdfIterations: 10_000
        )

        // CSV formula-injection neutralization
        let csvData = vm.generateCSV(accounts: accounts, entries: entries)
        let csvText = try XCTUnwrap(String(data: csvData, encoding: .utf8))
        XCTAssertTrue(csvText.contains("'=HYPERLINK"))

        // PDF vector header
        let pdfData = try vm.generatePDF(accounts: accounts, entries: entries, generatedAt: now)
        XCTAssertTrue(pdfData.starts(with: Data("%PDF-1.4".utf8)))

        // Passphrase mismatch rejected
        vm.passphrase = "SuperSecret123!"
        vm.confirmPassphrase = "DifferentPassword!"
        XCTAssertThrowsError(try vm.encryptBackup(accounts: accounts, entries: entries))

        // Valid AES-256-GCM round-trip
        vm.passphrase = "SuperSecret123!"
        vm.confirmPassphrase = "SuperSecret123!"
        let envelope = try vm.encryptBackup(accounts: accounts, entries: entries, exportedAt: now)
        XCTAssertTrue(vm.passphrase.isEmpty) // cleared immediately after encrypt

        // Wrong passphrase fails cleanly
        XCTAssertThrowsError(try vm.restoreBackup(envelope: envelope, passphrase: "WrongPassword!"))

        // Correct passphrase restores exact payload
        let restored = try vm.restoreBackup(envelope: envelope, passphrase: "SuperSecret123!")
        XCTAssertEqual(restored.accounts.count, 2)
        XCTAssertEqual(restored.entries.count, 1)
        XCTAssertNotNil(vm.lastRestoredSummary)
    }

    func testWidgetGalleryViewModelLockScreenPrivacyAndQueueDrain() async throws {
        let userID = UUIDv7.generate()
        let store = LocalFirstLedgerStore()
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("budgely-widget-vm-test-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let appGroupStore = AppGroupContainerStore(containerURL: tempDir)
        let spy = SpyWidgetReloadTrigger()
        let now = Date(timeIntervalSince1970: 1_766_800_000)

        let bca = AccountDTO(id: UUIDv7.generate(), userID: userID, name: "BCA", type: .asset, subtype: .bank, currency: .idr, createdAt: now, updatedAt: now)
        let equity = AccountDTO(id: UUIDv7.generate(), userID: userID, name: "Opening", type: .equity, subtype: .openingBalance, currency: .idr, createdAt: now, updatedAt: now)
        let coffee = AccountDTO(id: UUIDv7.generate(), userID: userID, name: "Kopi", type: .expense, subtype: .food, currency: .idr, createdAt: now, updatedAt: now)
        for acct in [bca, equity, coffee] {
            try await store.registerAccount(acct)
        }
        _ = try await store.post(JournalDraft(
            userID: userID,
            occurredAt: now,
            memo: "Saldo awal",
            lines: [
                JournalLineDraft(accountID: bca.id, side: .debit, amount: Money(amountMinor: 2_000_000, currency: .idr)),
                JournalLineDraft(accountID: equity.id, side: .credit, amount: Money(amountMinor: 2_000_000, currency: .idr)),
            ]
        ))

        let preset = WidgetQuickLogPreset(
            title: "Kopi Susu",
            emojiOrSymbol: "cup.and.saucer.fill",
            amountMinor: 25_000,
            currency: .idr,
            sourceAccountID: bca.id,
            categoryAccountID: coffee.id
        )

        let vm = WidgetGalleryViewModel(
            userID: userID,
            currency: .idr,
            localeMode: .idID,
            appGroupStore: appGroupStore,
            reloadTrigger: spy,
            hideAllBalances: false,
            hideBalancesOnLockScreen: true,
            presets: [preset]
        )

        let accounts = await store.allAccounts()
        let entries = await store.allEntries()
        let snapshot = try await vm.refreshSnapshot(accounts: accounts, entries: entries, now: now)
        XCTAssertEqual(WidgetSnapshotBuilder.formattedNetWorth(for: snapshot, isLockScreen: true), "Rp •••••••")
        XCTAssertEqual(WidgetSnapshotBuilder.formattedNetWorth(for: snapshot, isLockScreen: false), "Rp 2.000.000")
        let reloadsAfterRefresh = await spy.reloadAllCount
        XCTAssertEqual(reloadsAfterRefresh, 1)

        // Update preset via exponent-aware parser
        XCTAssertTrue(vm.updatePreset(at: 0, title: "Kopi Pagi", amountInput: "Rp 35.000"))
        XCTAssertEqual(vm.presets[0].amountMinor, 35_000)

        // Queue preset & drain into ledger -> balanced entry posted & single reload triggered on commit
        _ = try await vm.queuePreset(vm.presets[0], at: now)
        XCTAssertEqual(vm.queuedQuickLogCount, 1)

        let posted = try await vm.drainQueuedQuickLogs(accounts: accounts, into: store, at: now)
        XCTAssertEqual(posted.count, 1)
        XCTAssertEqual(vm.queuedQuickLogCount, 0)
        let updatedEntries = await store.allEntries()
        try AccountBalanceCalculator.verifyZeroSumTrialBalance(entries: updatedEntries)
        let bcaBal = try AccountBalanceCalculator.balance(for: bca, entries: updatedEntries)
        XCTAssertEqual(bcaBal.amountMinor, 1_965_000)
        XCTAssertEqual(vm.latestSnapshot?.netWorthMinor, 1_965_000)
    }
}
