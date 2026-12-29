#if canImport(SwiftUI)
import SwiftUI

/// Full-screen `.ultraThinMaterial` privacy shield shown whenever `scenePhase != .active`
/// or the biometric lock gate is engaged, preventing sensitive financial snapshots in the app switcher.
public struct BudgelyPrivacyShieldModifier: ViewModifier {
    private let isObscured: Bool

    public init(isObscured: Bool) {
        self.isObscured = isObscured
    }

    public func body(content: Content) -> some View {
        ZStack {
            content
                .accessibilityHidden(isObscured)

            if isObscured {
                ZStack {
                    Rectangle()
                        .fill(.ultraThinMaterial)
                        .ignoresSafeArea()

                    VStack(spacing: 12) {
                        Image(systemName: "lock.shield.fill")
                            .font(.system(size: 48, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .accessibilityHidden(true)

                        Text("Budgely Locked")
                            .font(.headline)
                            .foregroundStyle(.primary)
                    }
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel("Budgely privacy shield active")
                .transition(.opacity)
            }
        }
    }
}

public extension View {
    /// Overlays Budgely's `.ultraThinMaterial` privacy shield while `isObscured` is `true`.
    func budgelyPrivacyShield(isObscured: Bool) -> some View {
        modifier(BudgelyPrivacyShieldModifier(isObscured: isObscured))
    }
}
#endif
