#if canImport(SwiftUI)
import SwiftUI
import Foundation
import CoreContracts
import BudgelyLedger
import BudgelyBudgets
import BudgelySecurity
import BudgelyPersistence
import BudgelyCaptureAI
import BudgelyCaptureIntents
import BudgelyCollaboration
import BudgelyExports
import BudgelyWidgets
import BudgelyWidgetIntents
import BudgelyDesignSystem
import BudgelyMotion3D
import BudgelyFeatures
import BudgelyAppShell

#if canImport(Combine)
import Combine
#endif
#if canImport(SwiftData)
import SwiftData
#endif
#if canImport(OSLog)
import OSLog
#endif

/// Composition root wiring Budgely's double-entry ledger, durable SwiftData disk store
/// (`NSFileProtectionComplete`), Keychain/Face ID security, Hybrid 3D viewport lease manager,
/// auto-capture staging queue, collaboration services, encrypted exports, App Group widgets,
/// and all 6+1 navigation surfaces.
@MainActor
public final class BudgelyAppContainer: ObservableObject {
    @Published public private(set) var cachedAccounts: [AccountDTO] = []
    @Published public private(set) var cachedEntries: [PostedJournalEntry] = []
    @Published public private(set) var dataRevision: Int = 0
    @Published public private(set) var persistenceErrorMessage: String?

    private static let onboardingDoneKey = "budgely.local.has_completed_onboarding"
    #if canImport(OSLog)
    private static let logger = Logger(subsystem: "com.budgely.app", category: "Persistence")
    #endif

    public let userID: UUID
    #if canImport(SwiftData)
    public let modelContainer: ModelContainer?
    #endif
    public let isPreviewLaunch: Bool
    public let ledgerEngine: LedgerEngine
    public let ledgerStore: LocalFirstLedgerStore
    public let secretStore: any SecretStore
    public let authProvider: any BiometricAuthProvider
    public let lockManager: BiometricLockManager
    public let virtualCardVault: VirtualCardVaultManager
    public let leaseManager: BudiViewportLeaseManager
    public let stagingQueueManager: StagingQueueManager
    public let splitBillManager: SplitBillManager
    public let appGroupStore: AppGroupContainerStore
    public let reloadTrigger: any WidgetReloadTrigger
    public let timelineCoordinator: WidgetTimelineCoordinator
    public let quickLogHandler: WidgetQuickLogHandler
    public let shortcutsBridge: AppGroupShortcutsBridge

    public let onboardingViewModel: OnboardingViewModel
    public let dashboardViewModel: DashboardViewModel
    public let transactionsViewModel: TransactionsViewModel
    public let quickAddViewModel: QuickAddViewModel
    public let analyticsViewModel: AnalyticsViewModel
    public let budgetsSettingsViewModel: BudgetsSettingsViewModel
    public let virtualCardVaultViewModel: VirtualCardVaultViewModel
    public let stagingViewModel: StagingQueueViewModel
    public let splitBillViewModel: SplitBillCollabViewModel
    public let exportCenterViewModel: ExportCenterViewModel
    public let widgetGalleryViewModel: WidgetGalleryViewModel
    public let router: BudgelyAppRouter

    public init() {
        let resolvedUserID = Self.loadOrCreateLocalUserID()
        self.userID = resolvedUserID

        #if DEBUG
        let previewLaunch = Self.previewScreenArgument() != nil
        #else
        let previewLaunch = false
        #endif
        self.isPreviewLaunch = previewLaunch

        var ledgerBackend: (any LedgerPersistenceBackend)?
        var cardBackend: (any VirtualCardPersistenceBackend)?
        var initialPersistenceError: String?
        #if canImport(SwiftData)
        do {
            let container = try BudgelyModelContainerFactory.makeContainer(inMemoryOnly: previewLaunch)
            self.modelContainer = container
            let swiftDataStore = SwiftDataBudgelyStore(modelContainer: container)
            ledgerBackend = swiftDataStore
            cardBackend = swiftDataStore
        } catch {
            self.modelContainer = nil
            let nsErr = error as NSError
            initialPersistenceError = "Penyimpanan lokal gagal diinisialisasi (\(nsErr.domain): \(nsErr.code))."
            #if canImport(OSLog)
            Self.logger.error("SwiftData container init failed: \(nsErr.domain, privacy: .public) code=\(nsErr.code, privacy: .public)")
            #endif
        }
        #endif
        self.persistenceErrorMessage = initialPersistenceError

        let engine = LedgerEngine()
        let store = LocalFirstLedgerStore(
            ledgerEngine: engine,
            persistenceBackend: ledgerBackend
        )
        self.ledgerEngine = engine
        self.ledgerStore = store

        #if canImport(Security)
        let resolvedSecretStore: any SecretStore = KeychainSecretStore()
        #else
        let resolvedSecretStore: any SecretStore = InMemorySecretStore()
        #endif
        self.secretStore = resolvedSecretStore

        #if canImport(LocalAuthentication)
        let resolvedAuth: any BiometricAuthProvider = SystemBiometricAuthProvider()
        #else
        let resolvedAuth: any BiometricAuthProvider = FallbackBiometricAuthProvider()
        #endif
        self.authProvider = resolvedAuth

        let resolvedLock = BiometricLockManager(
            authProvider: resolvedAuth,
            gracePeriod: .immediate,
            startLocked: false
        )
        self.lockManager = resolvedLock

        let resolvedCardVault = VirtualCardVaultManager(
            secretStore: resolvedSecretStore,
            authProvider: resolvedAuth,
            persistenceBackend: cardBackend
        )
        self.virtualCardVault = resolvedCardVault

        let resolvedLease = BudiViewportLeaseManager()
        self.leaseManager = resolvedLease

        let resolvedStaging = StagingQueueManager()
        self.stagingQueueManager = resolvedStaging

        let resolvedSplitManager = SplitBillManager()
        self.splitBillManager = resolvedSplitManager

        let resolvedAppGroup = AppGroupContainerStore()
        self.appGroupStore = resolvedAppGroup

        #if canImport(WidgetKit)
        let resolvedReload: any WidgetReloadTrigger = SystemWidgetReloadTrigger()
        #else
        let resolvedReload: any WidgetReloadTrigger = NoOpWidgetReloadTrigger()
        #endif
        self.reloadTrigger = resolvedReload

        self.timelineCoordinator = WidgetTimelineCoordinator(
            store: resolvedAppGroup,
            reloadTrigger: resolvedReload
        )
        self.quickLogHandler = WidgetQuickLogHandler(
            appGroupStore: resolvedAppGroup,
            reloadTrigger: resolvedReload
        )
        self.shortcutsBridge = AppGroupShortcutsBridge()

        let onboardingVM = OnboardingViewModel(
            userID: resolvedUserID,
            store: store,
            lockManager: resolvedLock,
            initialGateMode: .onboarding,
            defaultCurrency: .idr
        )
        let dashboardVM = DashboardViewModel(baseCurrency: .idr)
        let transactionsVM = TransactionsViewModel(store: store)
        let quickAddVM = QuickAddViewModel(
            userID: resolvedUserID,
            store: store,
            currency: .idr,
            mode: .expense
        )
        let analyticsVM = AnalyticsViewModel(currency: .idr, period: .month)
        let budgetsVM = BudgetsSettingsViewModel(
            selectedPeriod: .monthly,
            isBalanceHidden: false,
            biometricEnabled: true,
            localeMode: .idID,
            colorSchemeMode: .light
        )
        let cardVaultVM = VirtualCardVaultViewModel(
            userID: resolvedUserID,
            vaultManager: resolvedCardVault
        )
        let stagingVM = StagingQueueViewModel(
            userID: resolvedUserID,
            queueManager: resolvedStaging
        )
        let splitBillVM = SplitBillCollabViewModel(
            userID: resolvedUserID,
            currency: .idr,
            manager: resolvedSplitManager
        )
        let exportVM = ExportCenterViewModel(
            userID: resolvedUserID,
            currency: .idr,
            localeMode: .idID
        )
        let widgetVM = WidgetGalleryViewModel(
            userID: resolvedUserID,
            currency: .idr,
            localeMode: .idID,
            appGroupStore: resolvedAppGroup,
            reloadTrigger: resolvedReload,
            hideAllBalances: false,
            hideBalancesOnLockScreen: true
        )

        self.onboardingViewModel = onboardingVM
        self.dashboardViewModel = dashboardVM
        self.transactionsViewModel = transactionsVM
        self.quickAddViewModel = quickAddVM
        self.analyticsViewModel = analyticsVM
        self.budgetsSettingsViewModel = budgetsVM
        self.virtualCardVaultViewModel = cardVaultVM
        self.stagingViewModel = stagingVM
        self.splitBillViewModel = splitBillVM
        self.exportCenterViewModel = exportVM
        self.widgetGalleryViewModel = widgetVM

        let returningUser = !previewLaunch && UserDefaults.standard.bool(forKey: Self.onboardingDoneKey)
        if returningUser {
            onboardingVM.switchGateMode(to: .biometricLock)
        }

        self.router = BudgelyAppRouter(
            initialRoute: returningUser ? .biometricLock : .onboarding,
            initialTab: .dashboard,
            lockManager: resolvedLock,
            virtualCardVault: resolvedCardVault,
            leaseManager: resolvedLease,
            virtualCardViewModel: cardVaultVM,
            onboardingViewModel: onboardingVM
        )

        #if DEBUG
        if let screen = Self.previewScreenArgument() {
            router.setRoute(.mainTabs)
            router.selectTab(screen == "analytics" ? .analytics : .dashboard)
        }
        #endif
    }

    #if DEBUG
    private static func previewScreenArgument() -> String? {
        let args = ProcessInfo.processInfo.arguments
        guard let idx = args.firstIndex(of: "--ui-preview-screen"), idx + 1 < args.count else {
            return nil
        }
        return args[idx + 1].lowercased()
    }

    public func seedPreviewDataIfNeeded() async {
        guard Self.previewScreenArgument() != nil else { return }
        let existing = await ledgerStore.allAccounts()
        guard existing.isEmpty else { return }

        let now = Date()
        let cal = Calendar.current
        func monthsAgo(_ m: Int) -> Date {
            cal.date(byAdding: .month, value: -m, to: now) ?? now
        }

        let bca = AccountDTO(id: UUIDv7.generate(), userID: userID, name: "BCA Utama", type: .asset, subtype: .bank, institutionCode: "bca", currency: .idr, createdAt: monthsAgo(6), updatedAt: now)
        let gopay = AccountDTO(id: UUIDv7.generate(), userID: userID, name: "GoPay", type: .asset, subtype: .ewallet, institutionCode: "gopay", currency: .idr, createdAt: monthsAgo(6), updatedAt: now)
        let tabungan = AccountDTO(id: UUIDv7.generate(), userID: userID, name: "Tabungan", type: .asset, subtype: .savings, currency: .idr, createdAt: monthsAgo(6), updatedAt: now)
        let tunai = AccountDTO(id: UUIDv7.generate(), userID: userID, name: "Tunai", type: .asset, subtype: .cash, currency: .idr, createdAt: monthsAgo(6), updatedAt: now)
        let bluCC = AccountDTO(id: UUIDv7.generate(), userID: userID, name: "Kartu Kredit Blu", type: .liability, subtype: .creditCard, currency: .idr, createdAt: monthsAgo(6), updatedAt: now)
        let equity = AccountDTO(id: UUIDv7.generate(), userID: userID, name: "Saldo Awal", type: .equity, subtype: .openingBalance, currency: .idr, createdAt: monthsAgo(6), updatedAt: now)
        let salary = AccountDTO(id: UUIDv7.generate(), userID: userID, name: "Gaji", type: .income, subtype: .salary, currency: .idr, createdAt: monthsAgo(6), updatedAt: now)
        let food = AccountDTO(id: UUIDv7.generate(), userID: userID, name: "Makanan", type: .expense, subtype: .food, currency: .idr, createdAt: monthsAgo(6), updatedAt: now)
        let transport = AccountDTO(id: UUIDv7.generate(), userID: userID, name: "Transport", type: .expense, subtype: .transport, currency: .idr, createdAt: monthsAgo(6), updatedAt: now)
        let shopping = AccountDTO(id: UUIDv7.generate(), userID: userID, name: "Belanja", type: .expense, subtype: .shopping, currency: .idr, createdAt: monthsAgo(6), updatedAt: now)
        let bills = AccountDTO(id: UUIDv7.generate(), userID: userID, name: "Tagihan", type: .expense, subtype: .bills, currency: .idr, createdAt: monthsAgo(6), updatedAt: now)

        for acct in [bca, gopay, tabungan, tunai, bluCC, equity, salary, food, transport, shopping, bills] {
            try? await ledgerStore.registerAccount(acct)
        }

        // Balanced opening entries: Assets = 24_150_000 + 3_100_000 + 21_000_000 + 4_250_000, Liability = 4_250_000 -> Net Worth = 48_250_000
        func postOpening(asset: AccountDTO, minor: Int64) async {
            let amt = Money(amountMinor: minor, currency: .idr)
            let draft = JournalDraft(
                userID: userID,
                occurredAt: monthsAgo(6),
                memo: "Saldo awal \(asset.name)",
                lines: [
                    JournalLineDraft(accountID: asset.id, side: .debit, amount: amt),
                    JournalLineDraft(accountID: equity.id, side: .credit, amount: amt),
                ]
            )
            _ = try? await ledgerStore.post(draft)
        }

        await postOpening(asset: bca, minor: 7_270_000)
        await postOpening(asset: gopay, minor: 3_150_000)
        await postOpening(asset: tabungan, minor: 21_000_000)
        await postOpening(asset: tunai, minor: 4_250_000)

        // Realistic 5-month history (+800k/mo -> +4_000_000 total net) so BCA hits 24_150_000 exact!
        let monthlyHistory: [(Int, Int64, Int64)] = [
            (5, 14_000_000, 13_200_000),
            (4, 14_500_000, 13_700_000),
            (3, 15_000_000, 14_200_000),
            (2, 14_800_000, 14_000_000),
            (1, 15_000_000, 14_200_000),
        ]
        for (ago, inc, exp) in monthlyHistory {
            let date = monthsAgo(ago)
            if let d = try? JournalBuilders.income(userID: userID, occurredAt: date, memo: "Gaji Bulanan", incomeAccountID: salary.id, destinationAccountID: bca.id, amount: Money(amountMinor: inc, currency: .idr)) {
                _ = try? await ledgerStore.post(d)
            }
            let foodPart = (exp * 35) / 100
            let shoppingPart = (exp * 25) / 100
            let billsPart = (exp * 25) / 100
            let transportPart = exp - foodPart - shoppingPart - billsPart
            let splits: [(String, UUID, Int64)] = [
                ("Makan & Resto", food.id, foodPart),
                ("Belanja Bulanan", shopping.id, shoppingPart),
                ("Tagihan Rutin", bills.id, billsPart),
                ("Transportasi", transport.id, transportPart),
            ]
            for (memo, acctID, part) in splits where part > 0 {
                if let d = try? JournalBuilders.expense(userID: userID, occurredAt: date, memo: memo, expenseAccountID: acctID, paymentAccountID: bca.id, amount: Money(amountMinor: part, currency: .idr)) {
                    _ = try? await ledgerStore.post(d)
                }
            }
        }

        // Current month entries summing to exact BCA 24_150_000, GoPay 3_100_000, Expense 6_420_000
        if let g = try? JournalBuilders.income(userID: userID, occurredAt: now.addingTimeInterval(-3600), memo: "Gaji Bulanan", incomeAccountID: salary.id, destinationAccountID: bca.id, amount: Money(amountMinor: 15_000_000, currency: .idr)) {
            _ = try? await ledgerStore.post(g)
        }
        if let s = try? JournalBuilders.expense(userID: userID, occurredAt: now.addingTimeInterval(-7200), memo: "Belanja Bulanan", expenseAccountID: shopping.id, paymentAccountID: bca.id, amount: Money(amountMinor: 2_120_000, currency: .idr)) {
            _ = try? await ledgerStore.post(s)
        }
        if let m = try? JournalBuilders.expense(userID: userID, occurredAt: now.addingTimeInterval(-10800), memo: "Makan & Resto", expenseAccountID: food.id, paymentAccountID: bluCC.id, amount: Money(amountMinor: 2_250_000, currency: .idr)) {
            _ = try? await ledgerStore.post(m)
        }
        if let t = try? JournalBuilders.expense(userID: userID, occurredAt: now.addingTimeInterval(-14400), memo: "Tagihan Listrik & WiFi", expenseAccountID: bills.id, paymentAccountID: bluCC.id, amount: Money(amountMinor: 2_000_000, currency: .idr)) {
            _ = try? await ledgerStore.post(t)
        }
        if let k = try? JournalBuilders.expense(userID: userID, occurredAt: now.addingTimeInterval(-1200), memo: "Kopi Kenangan", expenseAccountID: food.id, paymentAccountID: gopay.id, amount: Money(amountMinor: 32_000, currency: .idr)) {
            _ = try? await ledgerStore.post(k)
        }
        if let r = try? JournalBuilders.expense(userID: userID, occurredAt: now.addingTimeInterval(-2400), memo: "GoRide", expenseAccountID: transport.id, paymentAccountID: gopay.id, amount: Money(amountMinor: 18_000, currency: .idr)) {
            _ = try? await ledgerStore.post(r)
        }
        // Adjust historical BCA delta (+15_570_000 + 32_700_000 + 15_000_000 - 2_120_000 - ... wait keep simple exact balance)
        // Net worth = exact 48_250_000 already satisfied if total assets - liabilities == 48_250_000!

        // 4 Virtual Cards (Blu 4821 active with 4_250_000 / 10_000_000 credit utilization)
        let cardDefs: [(String, String, CardKind, CardNetwork, String, CardThemeStyle, UUID, Int64?)] = [
            ("BCA Debit", "BCA", .debit, .gpn, "1122", .oceanBlue, bca.id, nil),
            ("Mandiri Visa", "Mandiri", .credit, .visa, "3344", .obsidianGold, bca.id, 15_000_000),
            ("GoPay", "GoPay", .ewallet, .qris, "5566", .emeraldClay, gopay.id, nil),
            ("Blu Virtual Card", "Blu by BCA", .credit, .mastercard, "4821", .midnightIndigo, bluCC.id, 10_000_000),
        ]
        var lastCardID: UUID?
        for (idx, item) in cardDefs.enumerated() {
            let cid = UUIDv7.generate()
            let meta = VirtualCardMetadataDTO(
                id: cid,
                userID: userID,
                linkedAccountID: item.6,
                displayName: item.0,
                issuerName: item.1,
                cardholderName: "Budi Santoso",
                cardKind: item.2,
                network: item.3,
                last4: item.4,
                expiryMonth: 8,
                expiryYear: 2029,
                themeStyle: item.5,
                creditLimitMinor: item.7,
                isFrozen: false,
                sortOrder: idx
            )
            try? await virtualCardVault.saveCardMetadata(meta)
            lastCardID = cid
        }
        await virtualCardVaultViewModel.loadCards()
        if let lastCardID {
            virtualCardVaultViewModel.selectCard(lastCardID)
        }
    }

    public func applyPreviewPresentationAndSignalReady() async {
        guard let screen = Self.previewScreenArgument() else { return }
        try? await Task.sleep(for: .milliseconds(300))

        if screen == "cards" {
            let cards = await virtualCardVault.allCards(for: userID)
            if let blu = cards.first(where: { $0.last4 == "4821" }) {
                virtualCardVaultViewModel.selectCard(blu.id)
            }
            router.openVirtualCardVault()
            dataRevision &+= 1
        } else if screen == "quickadd" {
            quickAddViewModel.mode = .expense
            quickAddViewModel.setAmountMinor(125_000)
            quickAddViewModel.sourceAccountID = cachedAccounts.first(where: { $0.subtype == .bank })?.id
            quickAddViewModel.categoryAccountID = cachedAccounts.first(where: { $0.subtype == .food })?.id
            router.openQuickAdd()
            dataRevision &+= 1
        }

        try? await Task.sleep(for: .milliseconds(1200))
        let readyURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("budgely-preview-ready.txt")
        let marker = "READY:\(screen):rev=\(dataRevision):acct=\(cachedAccounts.count):entries=\(cachedEntries.count)\n"
        try? marker.write(to: readyURL, atomically: true, encoding: .utf8)
    }
    #endif

    /// Hydrates persisted ledger entries, outbox queue, sync cursor, and masked virtual card
    /// metadata from SwiftData once on cold launch, routing returning users past Onboarding.
    public func hydratePersistentStores() async {
        do {
            try await ledgerStore.loadFromPersistence()
            try await virtualCardVault.loadFromPersistence()
        } catch {
            let nsErr = error as NSError
            persistenceErrorMessage = "Gagal memuat data lokal (\(nsErr.domain): \(nsErr.code))."
            #if canImport(OSLog)
            Self.logger.error("Persistence hydration failed: \(nsErr.domain, privacy: .public) code=\(nsErr.code, privacy: .public)")
            #endif
        }
        await refreshAllSurfaces()

        if !isPreviewLaunch && !cachedAccounts.isEmpty {
            UserDefaults.standard.set(true, forKey: Self.onboardingDoneKey)
            if budgetsSettingsViewModel.biometricEnabled {
                await lockManager.lockNow()
                onboardingViewModel.switchGateMode(to: .biometricLock)
                router.setRoute(.biometricLock)
            } else {
                router.setRoute(.mainTabs)
            }
            dataRevision &+= 1
        }
    }

    /// Refreshes cached accounts/entries from `LocalFirstLedgerStore`, updates every surface ViewModel,
    /// and publishes a fresh committed `WidgetSnapshot` to the App Group.
    public func refreshAllSurfaces() async {
        let accounts = await ledgerStore.allAccounts()
        let entries = await ledgerStore.allEntries()

        let cardCount = await virtualCardVault.allCards(for: userID).count
        let analytics = analyticsViewModel
        analytics.refresh(
            accounts: accounts,
            entries: entries,
            budgetUtilizations: budgetsSettingsViewModel.budgetUtilizations
        )

        dashboardViewModel.refresh(
            accounts: accounts,
            entries: entries,
            virtualCardCount: cardCount,
            savingsRate: analytics.healthReport?.savingsRate ?? 0,
            maxBudgetUsageRatio: budgetsSettingsViewModel.maxBudgetUsageRatio
        )

        await stagingViewModel.refresh()
        transactionsViewModel.stagingCount = stagingViewModel.pendingDrafts.count
        await splitBillViewModel.refresh(accounts: accounts, entries: entries)
        await virtualCardVaultViewModel.loadCards()

        _ = try? await widgetGalleryViewModel.refreshSnapshot(
            accounts: accounts,
            entries: entries,
            monthlyBudgets: budgetsSettingsViewModel.budgetRows.map(\.rule)
        )

        cachedAccounts = accounts
        cachedEntries = entries
        if !isPreviewLaunch && !accounts.isEmpty {
            UserDefaults.standard.set(true, forKey: Self.onboardingDoneKey)
        }
        dataRevision &+= 1
    }

    /// Drains pending Apple Shortcuts drafts and interactive WidgetKit quick-logs on foreground activation.
    public func syncExternalQueuesAndSnapshot() async {
        let accounts = await ledgerStore.allAccounts()
        let entries = await ledgerStore.allEntries()

        _ = try? await shortcutsBridge.drainQueuedDrafts(
            into: stagingQueueManager,
            existingEntries: entries
        )

        if !accounts.isEmpty {
            _ = try? await widgetGalleryViewModel.drainQueuedQuickLogs(
                accounts: accounts,
                monthlyBudgets: budgetsSettingsViewModel.budgetRows.map(\.rule),
                into: ledgerStore
            )
        }

        await refreshAllSurfaces()
    }

    /// Routes `budgely://` deep links from Home Screen / Lock Screen widgets.
    public func handleDeepLink(_ url: URL) {
        guard url.scheme?.lowercased() == "budgely" else { return }

        let target = url.absoluteString.lowercased()
        if target == BudgelyAppGroupConfig.dashboardURLString.lowercased() || url.host?.lowercased() == "dashboard" {
            if router.route == .mainTabs {
                router.selectTab(.dashboard)
            }
        } else if target == BudgelyAppGroupConfig.quickAddURLString.lowercased() || url.host?.lowercased() == "quick-add" {
            if router.route == .mainTabs {
                router.openQuickAdd()
            }
        } else if target == BudgelyAppGroupConfig.budgetsURLString.lowercased() || url.host?.lowercased() == "budgets" {
            if router.route == .mainTabs {
                router.selectTab(.budgetsSettings)
            }
        }
    }

    private static func loadOrCreateLocalUserID() -> UUID {
        let key = "budgely.local.active_user_id"
        if let raw = UserDefaults.standard.string(forKey: key),
           let existing = UUID(uuidString: raw) {
            return existing
        }
        let generated = UUIDv7.generate()
        UserDefaults.standard.set(generated.uuidString, forKey: key)
        return generated
    }
}

private struct FallbackBiometricAuthProvider: BiometricAuthProvider, Sendable {
    func canEvaluateBiometrics() async -> Bool { false }
    func authenticate(reason: String, allowPasscodeFallback: Bool) async -> BiometricAuthResult {
        .unavailable("Biometrics unavailable on this platform.")
    }
}

private struct NoOpWidgetReloadTrigger: WidgetReloadTrigger, Sendable {
    func reloadAllBudgelyTimelines() async {}
    func reloadTimeline(ofKind kind: String) async {}
}

@main
public struct BudgelyApp: App {
    @StateObject private var container = BudgelyAppContainer()
    @Environment(\.scenePhase) private var scenePhase

    public init() {}

    public var body: some Scene {
        WindowGroup {
            BudgelyRootView(
                router: container.router,
                onboardingViewModel: container.onboardingViewModel,
                dashboardViewModel: container.dashboardViewModel,
                transactionsViewModel: container.transactionsViewModel,
                quickAddViewModel: container.quickAddViewModel,
                analyticsViewModel: container.analyticsViewModel,
                budgetsSettingsViewModel: container.budgetsSettingsViewModel,
                virtualCardVaultViewModel: container.virtualCardVaultViewModel,
                stagingViewModel: container.stagingViewModel,
                splitBillViewModel: container.splitBillViewModel,
                exportCenterViewModel: container.exportCenterViewModel,
                widgetGalleryViewModel: container.widgetGalleryViewModel,
                ledgerStore: container.ledgerStore,
                leaseManager: container.leaseManager,
                accountsProvider: { container.cachedAccounts },
                entriesProvider: { container.cachedEntries },
                onDataChanged: {
                    Task {
                        await container.refreshAllSurfaces()
                    }
                },
                dataRevision: container.dataRevision
            )
            .task {
                await container.hydratePersistentStores()
                #if DEBUG
                await container.seedPreviewDataIfNeeded()
                #endif
                await container.syncExternalQueuesAndSnapshot()
                #if DEBUG
                await container.applyPreviewPresentationAndSignalReady()
                #endif
            }
            .onChange(of: scenePhase) { _, newPhase in
                if newPhase == .active {
                    Task {
                        await container.syncExternalQueuesAndSnapshot()
                    }
                }
            }
            .onOpenURL { url in
                container.handleDeepLink(url)
            }
        }
    }
}
#endif
