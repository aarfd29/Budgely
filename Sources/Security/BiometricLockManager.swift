import Foundation
import CoreContracts

/// Actor coordinating Budgely's biometric lock gate, configurable grace period,
/// and app-switcher privacy shield visibility across lifecycle transitions.
public actor BiometricLockManager {
    private let authProvider: any BiometricAuthProvider
    public private(set) var isLocked: Bool
    public private(set) var isPrivacyShieldVisible: Bool
    public private(set) var gracePeriod: BiometricLockGracePeriod
    public private(set) var backgroundedAt: Date?

    public init(
        authProvider: any BiometricAuthProvider,
        gracePeriod: BiometricLockGracePeriod = .immediate,
        startLocked: Bool = true
    ) {
        self.authProvider = authProvider
        self.gracePeriod = gracePeriod
        self.isLocked = startLocked
        self.isPrivacyShieldVisible = startLocked
        self.backgroundedAt = nil
    }

    /// Updates privacy shield visibility and lock state in response to app lifecycle changes.
    public func handleScenePhaseChange(_ phase: AppLifecyclePhase, at now: Date = Date()) {
        switch phase {
        case .inactive:
            isPrivacyShieldVisible = true

        case .background:
            isPrivacyShieldVisible = true
            if backgroundedAt == nil {
                backgroundedAt = now
            }

        case .active:
            if let backgroundedAt {
                let elapsed = now.timeIntervalSince(backgroundedAt)
                if elapsed < 0 || elapsed >= TimeInterval(gracePeriod.rawValue) {
                    isLocked = true
                }
                self.backgroundedAt = nil
            }
            isPrivacyShieldVisible = isLocked
        }
    }

    /// Attempts biometric (or device passcode fallback) authentication to unlock the app.
    /// Keeps the app locked and privacy shield visible on any non-`.authenticated` outcome.
    public func unlock(
        reason: String = "Unlock Budgely to view your finances",
        allowPasscodeFallback: Bool = true
    ) async -> BiometricAuthResult {
        let result = await authProvider.authenticate(
            reason: reason,
            allowPasscodeFallback: allowPasscodeFallback
        )
        if result == .authenticated {
            isLocked = false
            isPrivacyShieldVisible = false
            backgroundedAt = nil
        }
        return result
    }

    /// Immediately locks the app and raises the privacy shield.
    public func lockNow() {
        isLocked = true
        isPrivacyShieldVisible = true
    }

    /// Updates the background grace interval used before requiring re-authentication.
    public func setGracePeriod(_ period: BiometricLockGracePeriod) {
        gracePeriod = period
    }
}

#if canImport(LocalAuthentication)
import LocalAuthentication

/// Production `BiometricAuthProvider` backed by Apple's `LAContext`.
public struct SystemBiometricAuthProvider: BiometricAuthProvider, Sendable {
    public init() {}

    public func canEvaluateBiometrics() async -> Bool {
        let context = LAContext()
        var error: NSError?
        return context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &error)
    }

    public func authenticate(
        reason: String,
        allowPasscodeFallback: Bool
    ) async -> BiometricAuthResult {
        let context = LAContext()
        let policy: LAPolicy = allowPasscodeFallback
            ? .deviceOwnerAuthentication
            : .deviceOwnerAuthenticationWithBiometrics

        var error: NSError?
        guard context.canEvaluatePolicy(policy, error: &error) else {
            return .unavailable(error?.localizedDescription ?? "Biometrics unavailable")
        }

        do {
            let success = try await context.evaluatePolicy(policy, localizedReason: reason)
            return success ? .authenticated : .failed("Authentication was not successful")
        } catch let laError as LAError {
            switch laError.code {
            case .userCancel, .appCancel, .systemCancel:
                return .cancelled
            case .biometryNotAvailable, .biometryNotEnrolled, .passcodeNotSet:
                return .unavailable(laError.localizedDescription)
            default:
                return .failed(laError.localizedDescription)
            }
        } catch {
            return .failed(error.localizedDescription)
        }
    }
}
#endif
