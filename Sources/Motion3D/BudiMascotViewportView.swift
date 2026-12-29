#if canImport(SwiftUI)
import SwiftUI
import CoreContracts

/// Focused hero viewport host for the interactive 3D mascot ("Budi").
///
/// - Enforces max `1` active live 3D viewport via `BudiViewportLeaseManager`.
/// - MUST NOT be embedded inside `List` or `LazyVStack` cells.
/// - Automatically falls back to crisp static `@3x` clay/metallic artwork when
///   `accessibilityReduceMotion`, `isLowPowerModeEnabled`, or backgrounded state applies.
public struct BudiMascotViewportView: View {
    public let state: BudiMascotState
    public let mode: BudgelyColorSchemeMode
    public let ownerID: String
    public let leaseManager: BudiViewportLeaseManager
    public let locale: BudgelyLocaleMode

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase

    @State private var hasActiveLease: Bool = false
    @State private var isBreathing: Bool = false

    public init(
        state: BudiMascotState,
        mode: BudgelyColorSchemeMode,
        ownerID: String,
        leaseManager: BudiViewportLeaseManager,
        locale: BudgelyLocaleMode = .idID
    ) {
        self.state = state
        self.mode = mode
        self.ownerID = ownerID
        self.leaseManager = leaseManager
        self.locale = locale
    }

    private var isLowPowerMode: Bool {
        #if os(iOS) || os(macOS) || os(tvOS) || os(watchOS) || os(visionOS)
        return ProcessInfo.processInfo.isLowPowerModeEnabled
        #else
        return false
        #endif
    }

    private var finish: BudiMascotFinish {
        BudiMascotController.mascotFinish(for: mode)
    }

    private var renderTier: BudiRenderTier {
        BudiMascotController.resolveRenderTier(
            reduceMotion: reduceMotion,
            isLowPowerMode: isLowPowerMode,
            hasActiveLease: hasActiveLease && scenePhase == .active
        )
    }

    private var palette: BudgelyThemePalette {
        BudgelyThemePalette.palette(for: mode)
    }

    public var body: some View {
        ZStack {
            heroBackdrop
            if renderTier == .live3D {
                liveViewportArtwork
            } else {
                staticFallbackArtwork
            }
        }
        .frame(width: 148, height: 148)
        .clipShape(.rect(cornerRadius: 28, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 28, style: .continuous)
                .strokeBorder(borderColor, lineWidth: 1)
        )
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(BudiMascotController.accessibilityDescription(for: state, locale: locale))
        .accessibilityValue(renderTier == .live3D ? "Live 3D" : "Static")
        .onAppear {
            acquireLeaseIfActive()
        }
        .onDisappear {
            releaseLease()
        }
        .onChange(of: scenePhase) { _, newPhase in
            if newPhase == .active {
                acquireLeaseIfActive()
            } else {
                releaseLease()
            }
        }
        .onChange(of: reduceMotion) { _, isReduced in
            if isReduced {
                releaseLease()
            } else {
                acquireLeaseIfActive()
            }
        }
    }

    private var heroBackdrop: some View {
        Group {
            switch finish {
            case .mintEmeraldClay:
                LinearGradient(
                    colors: [
                        Color(red: 0.86, green: 0.98, blue: 0.92),
                        Color(red: 0.65, green: 0.94, blue: 0.82),
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            case .obsidianGoldMetallicClay:
                LinearGradient(
                    colors: [
                        Color(red: 0.11, green: 0.11, blue: 0.13),
                        Color(red: 0.22, green: 0.17, blue: 0.08),
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            }
        }
    }

    private var liveViewportArtwork: some View {
        VStack(spacing: 8) {
            mascotGlyph(animated: true)
            Text(stateBadgeText)
                .font(.caption2.weight(.semibold))
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(badgeBackground, in: Capsule())
                .foregroundStyle(badgeForeground)
        }
        .scaleEffect(isBreathing ? 1.03 : 0.99)
        .offset(y: isBreathing ? -3 : 2)
        .onAppear {
            guard !reduceMotion && !isLowPowerMode && scenePhase == .active else {
                isBreathing = false
                return
            }
            withAnimation(.easeInOut(duration: 2.2).repeatForever(autoreverses: true)) {
                isBreathing = true
            }
        }
        .onDisappear {
            isBreathing = false
        }
    }

    private var staticFallbackArtwork: some View {
        VStack(spacing: 8) {
            mascotGlyph(animated: false)
            Text(stateBadgeText)
                .font(.caption2.weight(.semibold))
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(badgeBackground, in: Capsule())
                .foregroundStyle(badgeForeground)
        }
    }

    private func mascotGlyph(animated: Bool) -> some View {
        ZStack {
            Circle()
                .fill(sphereGradient)
                .frame(width: 82, height: 82)
                .shadow(color: sphereShadowColor, radius: animated ? 12 : 6, x: 0, y: animated ? 8 : 4)

            Image(systemName: symbolName(for: state))
                .font(.system(size: 36, weight: .semibold, design: .rounded))
                .foregroundStyle(glyphForeground)
        }
    }

    private var sphereGradient: LinearGradient {
        switch finish {
        case .mintEmeraldClay:
            return LinearGradient(
                colors: [
                    Color(red: 0.20, green: 0.83, blue: 0.60),
                    Color(red: 0.09, green: 0.64, blue: 0.29),
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        case .obsidianGoldMetallicClay:
            return LinearGradient(
                colors: [
                    Color(red: 0.98, green: 0.75, blue: 0.14),
                    Color(red: 0.71, green: 0.45, blue: 0.04),
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        }
    }

    private var glyphForeground: Color {
        switch finish {
        case .mintEmeraldClay:
            return .white
        case .obsidianGoldMetallicClay:
            // Obsidian Ink (#111827) on Warm Gold for WCAG AAA legibility.
            return color(from: palette.brandAccentOnPrimary)
        }
    }

    private var badgeBackground: Color {
        switch finish {
        case .mintEmeraldClay:
            return Color.white.opacity(0.82)
        case .obsidianGoldMetallicClay:
            return Color(red: 0.17, green: 0.17, blue: 0.18).opacity(0.92)
        }
    }

    private var badgeForeground: Color {
        color(from: palette.textPrimary)
    }

    private var borderColor: Color {
        switch finish {
        case .mintEmeraldClay:
            return Color(red: 0.09, green: 0.64, blue: 0.29).opacity(0.22)
        case .obsidianGoldMetallicClay:
            return Color(red: 0.96, green: 0.62, blue: 0.04).opacity(0.36)
        }
    }

    private var sphereShadowColor: Color {
        switch finish {
        case .mintEmeraldClay:
            return Color(red: 0.09, green: 0.64, blue: 0.29).opacity(0.28)
        case .obsidianGoldMetallicClay:
            return Color(red: 0.96, green: 0.62, blue: 0.04).opacity(0.28)
        }
    }

    private var stateBadgeText: String {
        switch state {
        case .wave: return "Welcome"
        case .vaultGuard: return "Protected"
        case .thriving: return "Thriving"
        case .neutral: return "Balanced"
        case .cautious: return "Watch"
        case .searchCoin: return "Search"
        case .analyst: return "Insights"
        case .celebrate: return "Milestone"
        }
    }

    private func symbolName(for state: BudiMascotState) -> String {
        switch state {
        case .wave: return "hand.wave.fill"
        case .vaultGuard: return "shield.checkered"
        case .thriving: return "leaf.fill"
        case .neutral: return "face.smiling.fill"
        case .cautious: return "exclamationmark.triangle.fill"
        case .searchCoin: return "magnifyingglass.circle.fill"
        case .analyst: return "chart.line.uptrend.xyaxis"
        case .celebrate: return "trophy.fill"
        }
    }

    private func acquireLeaseIfActive() {
        guard scenePhase == .active && !reduceMotion && !isLowPowerMode else {
            hasActiveLease = false
            return
        }
        let targetOwner = ownerID
        let manager = leaseManager
        Task {
            let granted = await manager.acquireLease(for: targetOwner)
            let shouldKeep = await MainActor.run {
                let active = scenePhase == .active && !reduceMotion && !isLowPowerMode
                hasActiveLease = active && granted
                return active && granted
            }
            if granted && !shouldKeep {
                await manager.releaseLease(for: targetOwner)
            }
        }
    }

    private func releaseLease() {
        hasActiveLease = false
        isBreathing = false
        let targetOwner = ownerID
        let manager = leaseManager
        Task {
            await manager.releaseLease(for: targetOwner)
        }
    }

    private func color(from hex: BudgelyHexColor) -> Color {
        Color(
            red: Double(hex.red) / 255.0,
            green: Double(hex.green) / 255.0,
            blue: Double(hex.blue) / 255.0
        )
    }
}
#endif
