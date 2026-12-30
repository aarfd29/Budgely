#if canImport(SwiftUI)
import SwiftUI
import CoreContracts
import BudgelyDesignSystem
import BudgelySecurity
import BudgelyPersistence
import BudgelyMotion3D
import BudgelyFeatures

/// Root SwiftUI shell switching between Onboarding/Biometric Gate and the 4-Tab chrome
/// with an elevated Center Action (`+`) Quick Add trigger and app-switcher privacy shield.
public struct BudgelyRootView: View {
    public let router: BudgelyAppRouter
    public let onboardingViewModel: OnboardingViewModel
    public let dashboardViewModel: DashboardViewModel
    public let transactionsViewModel: TransactionsViewModel
    public let quickAddViewModel: QuickAddViewModel
    public let analyticsViewModel: AnalyticsViewModel
    public let budgetsSettingsViewModel: BudgetsSettingsViewModel
    public let virtualCardVaultViewModel: VirtualCardVaultViewModel
    public let stagingViewModel: StagingQueueViewModel?
    public let splitBillViewModel: SplitBillCollabViewModel?
    public let exportCenterViewModel: ExportCenterViewModel?
    public let widgetGalleryViewModel: WidgetGalleryViewModel?
    public let ledgerStore: LocalFirstLedgerStore?
    public let leaseManager: BudiViewportLeaseManager
    public let accountsProvider: () -> [AccountDTO]
    public let entriesProvider: () -> [PostedJournalEntry]
    public let onDataChanged: () -> Void
    public let dataRevision: Int

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.scenePhase) private var scenePhase
    @State private var quickAddPressed: Bool = false
    @State private var refreshRevision: Int = 0

    private enum ActiveRootSheet: Int, Identifiable {
        case quickAdd = 1
        case virtualCardVault = 2
        var id: Int { rawValue }
    }

    public init(
        router: BudgelyAppRouter,
        onboardingViewModel: OnboardingViewModel,
        dashboardViewModel: DashboardViewModel,
        transactionsViewModel: TransactionsViewModel,
        quickAddViewModel: QuickAddViewModel,
        analyticsViewModel: AnalyticsViewModel,
        budgetsSettingsViewModel: BudgetsSettingsViewModel,
        virtualCardVaultViewModel: VirtualCardVaultViewModel,
        stagingViewModel: StagingQueueViewModel? = nil,
        splitBillViewModel: SplitBillCollabViewModel? = nil,
        exportCenterViewModel: ExportCenterViewModel? = nil,
        widgetGalleryViewModel: WidgetGalleryViewModel? = nil,
        ledgerStore: LocalFirstLedgerStore? = nil,
        leaseManager: BudiViewportLeaseManager,
        accountsProvider: @escaping () -> [AccountDTO],
        entriesProvider: @escaping () -> [PostedJournalEntry],
        onDataChanged: @escaping () -> Void = {},
        dataRevision: Int = 0
    ) {
        self.router = router
        self.onboardingViewModel = onboardingViewModel
        self.dashboardViewModel = dashboardViewModel
        self.transactionsViewModel = transactionsViewModel
        self.quickAddViewModel = quickAddViewModel
        self.analyticsViewModel = analyticsViewModel
        self.budgetsSettingsViewModel = budgetsSettingsViewModel
        self.virtualCardVaultViewModel = virtualCardVaultViewModel
        self.stagingViewModel = stagingViewModel
        self.splitBillViewModel = splitBillViewModel
        self.exportCenterViewModel = exportCenterViewModel
        self.widgetGalleryViewModel = widgetGalleryViewModel
        self.ledgerStore = ledgerStore
        self.leaseManager = leaseManager
        self.accountsProvider = accountsProvider
        self.entriesProvider = entriesProvider
        self.onDataChanged = onDataChanged
        self.dataRevision = dataRevision
    }

    private var colors: BudgelyColors {
        BudgelyColors(colorScheme: colorScheme)
    }

    private var locale: BudgelyLocaleMode {
        budgetsSettingsViewModel.localeMode
    }

    private var activeSheetBinding: Binding<ActiveRootSheet?> {
        Binding(
            get: {
                if router.isQuickAddPresented {
                    return .quickAdd
                }
                if router.isVirtualCardVaultPresented {
                    return .virtualCardVault
                }
                return nil
            },
            set: { sheet in
                switch sheet {
                case .quickAdd:
                    router.openQuickAdd()
                case .virtualCardVault:
                    router.openVirtualCardVault()
                case nil:
                    if router.isQuickAddPresented {
                        router.dismissQuickAdd()
                    }
                    if router.isVirtualCardVaultPresented {
                        router.dismissVirtualCardVault()
                    }
                }
                refreshRevision += 1
            }
        )
    }

    public var body: some View {
        let _ = (refreshRevision, dataRevision)
        Group {
            switch router.route {
            case .onboarding, .biometricLock:
                OnboardingGateView(
                    viewModel: onboardingViewModel,
                    leaseManager: leaseManager,
                    locale: locale,
                    onUnlocked: {
                        router.setRoute(.mainTabs)
                        Task {
                            await router.handleLifecyclePhase(.active)
                            refreshRevision += 1
                        }
                    }
                )
            case .mainTabs:
                mainTabShell
            }
        }
        .budgelyPrivacyShield(isObscured: router.isPrivacyShieldActive)
        .onAppear {
            router.onboardingViewModel = onboardingViewModel
            router.virtualCardViewModel = virtualCardVaultViewModel
        }
        .onChange(of: scenePhase) { _, newPhase in
            let lifecyclePhase: AppLifecyclePhase
            switch newPhase {
            case .active:
                lifecyclePhase = .active
            case .inactive:
                lifecyclePhase = .inactive
            case .background:
                lifecyclePhase = .background
            @unknown default:
                lifecyclePhase = .inactive
            }
            Task {
                await router.handleLifecyclePhase(lifecyclePhase)
                refreshRevision += 1
            }
        }
    }

    private var mainTabShell: some View {
        ZStack(alignment: .bottom) {
            Group {
                switch router.selectedTab {
                case .dashboard:
                    DashboardView(
                        viewModel: dashboardViewModel,
                        leaseManager: leaseManager,
                        locale: locale,
                        onOpenVirtualCardVault: {
                            router.openVirtualCardVault()
                            refreshRevision += 1
                        },
                        onSeeAllTransactions: {
                            router.selectTab(.transactions)
                            refreshRevision += 1
                        },
                        onOpenQuickTransfer: {
                            quickAddViewModel.mode = .transfer
                            router.openQuickAdd()
                            refreshRevision += 1
                        },
                        onOpenMore: {
                            router.selectTab(.budgetsSettings)
                            refreshRevision += 1
                        },
                        dataRevision: dataRevision
                    )
                case .transactions:
                    TransactionsView(
                        viewModel: transactionsViewModel,
                        accounts: accountsProvider(),
                        entries: entriesProvider(),
                        locale: locale,
                        isBalanceHidden: dashboardViewModel.isBalanceHidden,
                        stagingViewModel: stagingViewModel,
                        ledgerStore: ledgerStore,
                        onEntryReversed: {
                            onDataChanged()
                            refreshRevision += 1
                        }
                    )
                case .analytics:
                    AnalyticsView(
                        viewModel: analyticsViewModel,
                        leaseManager: leaseManager,
                        accounts: accountsProvider(),
                        entries: entriesProvider(),
                        locale: locale,
                        isBalanceHidden: dashboardViewModel.isBalanceHidden,
                        dataRevision: dataRevision
                    )
                case .budgetsSettings:
                    BudgetsSettingsView(
                        viewModel: budgetsSettingsViewModel,
                        stagingViewModel: stagingViewModel,
                        splitBillViewModel: splitBillViewModel,
                        exportCenterViewModel: exportCenterViewModel,
                        widgetGalleryViewModel: widgetGalleryViewModel,
                        accounts: accountsProvider(),
                        entries: entriesProvider(),
                        ledgerStore: ledgerStore,
                        onOpenVirtualCardVault: {
                            router.openVirtualCardVault()
                            refreshRevision += 1
                        },
                        onLedgerChanged: {
                            onDataChanged()
                            refreshRevision += 1
                        }
                    )
                }
            }
            .padding(.bottom, 64)

            customTabBar
        }
        .sheet(item: activeSheetBinding) { sheet in
            switch sheet {
            case .quickAdd:
                QuickAddSheetView(
                    viewModel: quickAddViewModel,
                    accounts: accountsProvider(),
                    locale: locale,
                    onCommitted: { _ in
                        router.dismissQuickAdd()
                        onDataChanged()
                        refreshRevision += 1
                    },
                    onDismiss: {
                        router.dismissQuickAdd()
                        refreshRevision += 1
                    },
                    dataRevision: dataRevision
                )
            case .virtualCardVault:
                VirtualCardVaultView(
                    viewModel: virtualCardVaultViewModel,
                    linkedAccounts: accountsProvider(),
                    entries: entriesProvider(),
                    locale: locale,
                    dataRevision: dataRevision
                )
            }
        }
    }

    private var customTabBar: some View {
        HStack {
            tabItem(.dashboard, title: locale == .idID ? "Beranda" : "Home", systemImage: "house.fill")
            tabItem(.transactions, title: locale == .idID ? "Riwayat" : "History", systemImage: "clock.arrow.circlepath")

            Button {
                triggerQuickAddBounce()
            } label: {
                Image(systemName: "plus")
                    .font(.title2.weight(.bold))
                    .foregroundStyle(colors.brandAccentOnPrimary)
                    .frame(width: 56, height: 56)
                    .background(colors.brandAccent, in: Circle())
                    .overlay(Circle().strokeBorder(colors.surfaceCanvas, lineWidth: 4))
                    .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.5 : 0.16), radius: 8, y: 4)
            }
            .buttonStyle(.plain)
            .scaleEffect(quickAddPressed ? 0.92 : 1.0)
            .offset(y: -14)
            .accessibilityLabel(locale == .idID ? "Tambah transaksi cepat" : "Add transaction quickly")

            tabItem(.analytics, title: "Analytics", systemImage: "chart.bar.fill")
            tabItem(.budgetsSettings, title: locale == .idID ? "Akun" : "Account", systemImage: "person.circle")
        }
        .padding(.horizontal, CGFloat(BudgelySpacing.sm))
        .padding(.top, CGFloat(BudgelySpacing.xs))
        .padding(.bottom, CGFloat(BudgelySpacing.xs))
        .background(.ultraThinMaterial)
        .overlay(alignment: .top) {
            Rectangle().fill(colors.borderSubtle).frame(height: 0.5)
        }
    }

    private func tabItem(_ tab: BudgelyTab, title: String, systemImage: String) -> some View {
        let isActive = router.selectedTab == tab
        return Button {
            router.selectTab(tab)
            refreshRevision += 1
        } label: {
            VStack(spacing: 3) {
                Image(systemName: systemImage)
                    .font(.body.weight(.semibold))
                Text(title)
                    .font(BudgelyTypography.caption.weight(.medium))
            }
            .foregroundStyle(isActive ? colors.brandAccent : colors.textSecondary)
            .frame(maxWidth: .infinity, minHeight: CGFloat(BudgelyErgonomics.minTouchTarget))
        }
        .buttonStyle(.plain)
    }

    private func triggerQuickAddBounce() {
        #if canImport(UIKit)
        BudgelyHaptics.quickAddPress()
        #endif
        withAnimation(.spring(response: 0.30, dampingFraction: 0.62)) {
            quickAddPressed = true
        }
        router.openQuickAdd()
        refreshRevision += 1
        withAnimation(.spring(response: 0.30, dampingFraction: 0.62).delay(0.08)) {
            quickAddPressed = false
        }
    }
}
#endif
