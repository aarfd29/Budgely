import Foundation
import CoreContracts
import BudgelySecurity
import BudgelyMotion3D
import BudgelyFeatures

/// Pure-`Foundation` root navigation & lifecycle coordinator for Budgely's 6+1 surfaces.
///
/// Enforces security and 3D budgets whenever the app leaves `.active`:
/// - Raises the `.ultraThinMaterial` privacy shield
/// - Immediately clears and hides all revealed Virtual Card secrets
/// - Releases/pauses all active Budi 3D viewport leases
@MainActor
public final class BudgelyAppRouter {
    public private(set) var route: BudgelyRootRoute
    public var selectedTab: BudgelyTab
    public private(set) var isQuickAddPresented: Bool = false
    public private(set) var isVirtualCardVaultPresented: Bool = false
    public private(set) var isPrivacyShieldActive: Bool = false

    private let lockManager: BiometricLockManager?
    private let virtualCardVault: VirtualCardVaultManager?
    private let leaseManager: BudiViewportLeaseManager
    public weak var virtualCardViewModel: VirtualCardVaultViewModel?
    public weak var onboardingViewModel: OnboardingViewModel?

    public init(
        initialRoute: BudgelyRootRoute = .onboarding,
        initialTab: BudgelyTab = .dashboard,
        lockManager: BiometricLockManager? = nil,
        virtualCardVault: VirtualCardVaultManager? = nil,
        leaseManager: BudiViewportLeaseManager = BudiViewportLeaseManager(),
        virtualCardViewModel: VirtualCardVaultViewModel? = nil,
        onboardingViewModel: OnboardingViewModel? = nil
    ) {
        self.route = initialRoute
        self.selectedTab = initialTab
        self.lockManager = lockManager
        self.virtualCardVault = virtualCardVault
        self.leaseManager = leaseManager
        self.virtualCardViewModel = virtualCardViewModel
        self.onboardingViewModel = onboardingViewModel
    }

    public func setRoute(_ newRoute: BudgelyRootRoute) {
        route = newRoute
    }

    public func selectTab(_ tab: BudgelyTab) {
        selectedTab = tab
    }

    public func openQuickAdd() {
        isQuickAddPresented = true
    }

    public func dismissQuickAdd() {
        isQuickAddPresented = false
    }

    public func openVirtualCardVault() {
        isVirtualCardVaultPresented = true
    }

    public func dismissVirtualCardVault() {
        isVirtualCardVaultPresented = false
    }

    /// Processes exact app lifecycle phase transitions (`.active`, `.inactive`, `.background`).
    ///
    /// Guarantees:
    /// - On non-`.active` phases: immediately hides all revealed Virtual Card secrets and pauses Budi 3D leases.
    /// - Always forwards the verbatim `AppLifecyclePhase` to `BiometricLockManager` and reads back authoritative
    ///   `isLocked` & `isPrivacyShieldVisible` states.
    /// - Whenever `lockManager.isLocked == true`, enforces `route = .biometricLock` and switches the gate to biometric lock.
    public func handleLifecyclePhase(_ phase: AppLifecyclePhase, at now: Date = Date()) async {
        if phase != .active {
            if let virtualCardVault {
                await virtualCardVault.hideAllRevealed()
            }
            if let virtualCardViewModel {
                await virtualCardViewModel.hideAllRevealed()
            }
            await leaseManager.pauseAll()
        }

        if let lockManager {
            await lockManager.handleScenePhaseChange(phase, at: now)
            let locked = await lockManager.isLocked
            let shieldVisible = await lockManager.isPrivacyShieldVisible
            if locked {
                route = .biometricLock
                onboardingViewModel?.switchGateMode(to: .biometricLock)
            }
            // Keep .biometricLock directly tappable when active; keep .mainTabs obscured whenever locked or inactive.
            isPrivacyShieldActive = (phase != .active) || (shieldVisible && route == .mainTabs)
        } else {
            isPrivacyShieldActive = (phase != .active)
        }
    }

    /// Convenience wrapper mapping boolean active state to `.active` / `.background`.
    /// Prefer `handleLifecyclePhase(_:at:)` so `.inactive` vs `.background` grace periods remain distinct.
    public func handleScenePhaseChange(isActive: Bool, at now: Date = Date()) async {
        await handleLifecyclePhase(isActive ? .active : .background, at: now)
    }
}
