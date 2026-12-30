#if canImport(SwiftUI)
import SwiftUI
import CoreContracts

/// Focused hero viewport host for the interactive 3D mascot ("Budi").
///
/// Renders a sculpted 3D-lit clay piggy-bank mascot with a hovering gold coin in pure SwiftUI
/// vector/gradient craft tailored to Budgely's Hybrid A Light (`mintEmeraldClay`) and
/// Candidate C Dark (`obsidianGoldMetallicClay`) theme.
///
/// - Enforces max `1` active live 3D viewport via `BudiViewportLeaseManager`.
/// - MUST NOT be embedded inside `List` or `LazyVStack` cells.
/// - Automatically falls back to a crisp static render when `accessibilityReduceMotion`,
///   `isLowPowerModeEnabled`, or backgrounded state applies.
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
    @State private var isCoinFloating: Bool = false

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
            ambientHalo
            if renderTier == .live3D {
                sculptedMascotComposition(animated: true)
                    .onAppear {
                        startIdleAnimationsIfAllowed()
                    }
                    .onDisappear {
                        stopIdleAnimations()
                    }
            } else {
                sculptedMascotComposition(animated: false)
            }
        }
        .frame(width: 148, height: 148)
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

    // MARK: - Ambient Glow (No Harsh Square Border)

    private var ambientHalo: some View {
        Circle()
            .fill(
                RadialGradient(
                    colors: haloColors,
                    center: .center,
                    startRadius: 8,
                    endRadius: 72
                )
            )
            .frame(width: 144, height: 144)
            .scaleEffect((renderTier == .live3D && isBreathing) ? 1.07 : 0.96)
    }

    private var haloColors: [Color] {
        switch finish {
        case .mintEmeraldClay:
            return [
                Color(red: 0.43, green: 0.91, blue: 0.72).opacity(0.42), // #6EE7B7
                Color(red: 0.20, green: 0.83, blue: 0.60).opacity(0.16), // #34D399
                Color.clear,
            ]
        case .obsidianGoldMetallicClay:
            return [
                Color(red: 0.96, green: 0.62, blue: 0.04).opacity(0.28), // #F59E0B
                Color(red: 0.71, green: 0.33, blue: 0.04).opacity(0.12), // #B45309
                Color.clear,
            ]
        }
    }

    // MARK: - Sculpted 3D Clay Piggy-Bank Composition

    private func sculptedMascotComposition(animated: Bool) -> some View {
        ZStack {
            // Subtle celebratory sparkles for milestone/thriving moods.
            if state == .celebrate || state == .thriving {
                moodSparkles(animated: animated)
            }

            // Soft ground contact shadow anchored underneath stubby legs.
            Ellipse()
                .fill(groundShadowColor)
                .frame(width: 86, height: 15)
                .blur(radius: 3)
                .scaleEffect(x: (animated && isBreathing) ? 0.95 : 1.0, y: 1.0)
                .offset(x: 0, y: 46)

            // Main sculpted piggy-bank figure.
            piggyBankBody
                .scaleEffect(
                    x: (animated && isBreathing) ? 1.02 : 0.99,
                    y: (animated && isBreathing) ? 1.03 : 0.985
                )
                .offset(y: (animated && isBreathing) ? 1 : 5)

            // Hovering 3D-shaded gold coin directly above the top coin slot.
            floatingGoldCoin(animated: animated)
                .offset(
                    x: -2,
                    y: (animated && isCoinFloating) ? -48 : -40
                )
                .rotationEffect(.degrees((animated && isCoinFloating) ? -6 : 6))

            // Compact mood badge tucked neatly beneath Budi.
            Text(stateBadgeText)
                .font(.caption2.weight(.semibold))
                .padding(.horizontal, 10)
                .padding(.vertical, 3)
                .background(badgeBackground, in: Capsule())
                .overlay(
                    Capsule()
                        .strokeBorder(badgeBorderColor, lineWidth: 0.75)
                )
                .foregroundStyle(badgeForeground)
                .offset(y: 62)
        }
    }

    private var piggyBankBody: some View {
        ZStack {
            // Tiny curly tail peeking on the back-left side.
            tailCurl
                .offset(x: -50, y: 10)

            // Rear recessed legs for depth.
            stubbyLeg(isForeground: false)
                .offset(x: -25, y: 31)
            stubbyLeg(isForeground: false)
                .offset(x: 20, y: 31)

            // Perky sculpted clay ears behind the crown.
            piggyEar(isRight: false)
                .offset(x: -25, y: -30)
            piggyEar(isRight: true)
                .offset(x: 22, y: -29)

            // Foreground stubby clay legs.
            stubbyLeg(isForeground: true)
                .offset(x: -16, y: 34)
            stubbyLeg(isForeground: true)
                .offset(x: 28, y: 33)

            // Plump glossy main body sphere/oval.
            ZStack {
                Ellipse()
                    .fill(bodyRadialGradient)
                    .frame(width: 98, height: 78)
                    .overlay(
                        Ellipse()
                            .strokeBorder(bodyRimStrokeGradient, lineWidth: finish == .obsidianGoldMetallicClay ? 1.8 : 1.1)
                    )
                    .shadow(color: bodyDropShadowColor, radius: 10, x: 0, y: 8)

                // Dark metallic sheen band on Obsidian-Gold Dark mode.
                if finish == .obsidianGoldMetallicClay {
                    Ellipse()
                        .fill(
                            LinearGradient(
                                colors: [
                                    Color.white.opacity(0.14),
                                    Color.clear,
                                    Color(red: 0.96, green: 0.62, blue: 0.04).opacity(0.16),
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .frame(width: 92, height: 72)
                        .mask(
                            Ellipse()
                                .frame(width: 92, height: 72)
                        )
                }

                // Glossy upper-left clay specular highlight oval.
                Ellipse()
                    .fill(
                        LinearGradient(
                            colors: [
                                Color.white.opacity(finish == .mintEmeraldClay ? 0.52 : 0.28),
                                Color.white.opacity(0.0),
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .frame(width: 34, height: 15)
                    .rotationEffect(.degrees(-24))
                    .offset(x: -22, y: -20)

                // Tiny secondary rim glint.
                Capsule()
                    .fill(Color.white.opacity(finish == .mintEmeraldClay ? 0.38 : 0.18))
                    .frame(width: 11, height: 4.5)
                    .rotationEffect(.degrees(-28))
                    .offset(x: -36, y: -6)

                // Subtle bottom bounce-light reflection.
                Ellipse()
                    .fill(bottomBounceHighlight)
                    .frame(width: 58, height: 10)
                    .blur(radius: 3)
                    .offset(x: 4, y: 31)

                // Top coin slot recess.
                coinSlot
                    .offset(x: -2, y: -27)

                // Soft cheek blush / metallic warmth.
                cheekBlush
                    .offset(x: 8, y: 12)
                cheekBlush
                    .offset(x: 37, y: 10)

                // Expressive glossy dark eyes with crisp white catchlights.
                budiEyes
                    .offset(x: 18, y: -7)

                // Optional subtle eyebrow tilt for cautious mood.
                if state == .cautious {
                    cautiousBrows
                        .offset(x: 18, y: -15)
                }

                // Cute rounded clay snout protruding gently on front-right.
                claySnout
                    .offset(x: 26, y: 7)

                // Vault-guard mini gold shield glint on side when locked.
                if state == .vaultGuard {
                    Image(systemName: "shield.fill")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(
                            LinearGradient(
                                colors: [
                                    Color(red: 0.99, green: 0.90, blue: 0.54),
                                    Color(red: 0.96, green: 0.62, blue: 0.04),
                                ],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                        .shadow(color: Color.black.opacity(0.35), radius: 2, y: 1)
                        .offset(x: -26, y: 12)
                }
            }
        }
        .offset(y: 6)
    }

    private func piggyEar(isRight: Bool) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(earOuterGradient)
                .frame(width: 24, height: 24)
                .overlay(
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .strokeBorder(earRimColor, lineWidth: 1)
                )
            RoundedRectangle(cornerRadius: 5, style: .continuous)
                .fill(earInnerColor)
                .frame(width: 11, height: 12)
                .offset(x: isRight ? -1 : 1, y: 2)
        }
        .rotationEffect(.degrees(isRight ? 26 : -24))
    }

    private func stubbyLeg(isForeground: Bool) -> some View {
        RoundedRectangle(cornerRadius: 7, style: .continuous)
            .fill(legGradient(isForeground: isForeground))
            .frame(width: 17, height: 21)
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(
                        finish == .obsidianGoldMetallicClay
                            ? Color(red: 0.96, green: 0.62, blue: 0.04).opacity(isForeground ? 0.35 : 0.16)
                            : Color.white.opacity(isForeground ? 0.25 : 0.08),
                        lineWidth: 0.8
                    )
            )
    }

    private var tailCurl: some View {
        Circle()
            .trim(from: 0.1, to: 0.88)
            .stroke(
                tailColor,
                style: StrokeStyle(lineWidth: 4.5, lineCap: .round)
            )
            .frame(width: 15, height: 15)
            .rotationEffect(.degrees(-35))
    }

    private var coinSlot: some View {
        ZStack {
            Capsule(style: .continuous)
                .fill(
                    finish == .mintEmeraldClay
                        ? Color(red: 0.02, green: 0.28, blue: 0.20)
                        : Color(red: 0.03, green: 0.03, blue: 0.04)
                )
                .frame(width: 28, height: 6.5)
            Capsule(style: .continuous)
                .strokeBorder(
                    finish == .mintEmeraldClay
                        ? Color.white.opacity(0.32)
                        : Color(red: 0.96, green: 0.62, blue: 0.04).opacity(0.62),
                    lineWidth: 0.8
                )
                .frame(width: 29.5, height: 8)
        }
    }

    private var claySnout: some View {
        ZStack {
            Ellipse()
                .fill(snoutGradient)
                .frame(width: 31, height: 21)
                .overlay(
                    Ellipse()
                        .strokeBorder(snoutRimColor, lineWidth: 0.9)
                )
                .shadow(color: Color.black.opacity(0.22), radius: 3, x: -1, y: 2)

            // Tiny glossy highlight along top of snout.
            Capsule()
                .fill(Color.white.opacity(finish == .mintEmeraldClay ? 0.48 : 0.24))
                .frame(width: 12, height: 3)
                .offset(x: -4, y: -6)

            // Two sculpted nostrils.
            HStack(spacing: 7) {
                Capsule(style: .continuous)
                    .fill(nostrilColor)
                    .frame(width: 3.6, height: 7.2)
                Capsule(style: .continuous)
                    .fill(nostrilColor)
                    .frame(width: 3.6, height: 7.2)
            }
            .offset(x: 1, y: 1)
        }
        .rotationEffect(.degrees(3))
    }

    private var budiEyes: some View {
        HStack(spacing: 15) {
            glossyEye
            glossyEye
        }
    }

    private var glossyEye: some View {
        ZStack {
            Circle()
                .fill(
                    RadialGradient(
                        colors: [
                            Color(red: 0.19, green: 0.21, blue: 0.25),
                            Color(red: 0.05, green: 0.06, blue: 0.09),
                        ],
                        center: .init(x: 0.35, y: 0.32),
                        startRadius: 0.5,
                        endRadius: 6.5
                    )
                )
                .frame(width: 10.5, height: 10.5)
                .overlay(
                    Circle()
                        .strokeBorder(
                            finish == .obsidianGoldMetallicClay
                                ? Color(red: 0.96, green: 0.62, blue: 0.04).opacity(0.45)
                                : Color.clear,
                            lineWidth: 0.7
                        )
                )

            // Primary bright specular catchlight.
            Circle()
                .fill(Color.white)
                .frame(width: 3.6, height: 3.6)
                .offset(x: -2.0, y: -2.0)

            // Secondary tiny catchlight.
            Circle()
                .fill(Color.white.opacity(0.75))
                .frame(width: 1.6, height: 1.6)
                .offset(x: 2.0, y: 2.2)
        }
    }

    private var cautiousBrows: some View {
        HStack(spacing: 11) {
            Capsule()
                .fill(Color(red: 0.96, green: 0.62, blue: 0.04).opacity(0.85))
                .frame(width: 9, height: 2.2)
                .rotationEffect(.degrees(18))
            Capsule()
                .fill(Color(red: 0.96, green: 0.62, blue: 0.04).opacity(0.85))
                .frame(width: 9, height: 2.2)
                .rotationEffect(.degrees(-18))
        }
    }

    private var cheekBlush: some View {
        Ellipse()
            .fill(
                finish == .mintEmeraldClay
                    ? Color(red: 0.98, green: 0.66, blue: 0.72).opacity(0.45)
                    : Color(red: 0.96, green: 0.62, blue: 0.04).opacity(0.24)
            )
            .frame(width: 12, height: 6)
            .blur(radius: 1.2)
    }

    // MARK: - 3D-Shaded Floating Gold Coin

    private func floatingGoldCoin(animated: Bool) -> some View {
        ZStack {
            // Soft radiant aura around the coin.
            Circle()
                .fill(Color(red: 0.96, green: 0.62, blue: 0.04).opacity(finish == .obsidianGoldMetallicClay ? 0.34 : 0.24))
                .frame(width: 42, height: 42)
                .blur(radius: 7)

            // Extruded metallic rim edge giving genuine 3D thickness.
            Circle()
                .fill(
                    LinearGradient(
                        colors: [
                            Color(red: 0.71, green: 0.33, blue: 0.04), // #B45309
                            Color(red: 0.47, green: 0.21, blue: 0.06),
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .frame(width: 30, height: 30)
                .offset(x: 2.2, y: 2.2)

            // Primary shiny coin face (#FDE68A -> #F59E0B -> #B45309).
            Circle()
                .fill(
                    RadialGradient(
                        colors: [
                            Color(red: 0.99, green: 0.90, blue: 0.54), // #FDE68A
                            Color(red: 0.96, green: 0.62, blue: 0.04), // #F59E0B
                            Color(red: 0.71, green: 0.33, blue: 0.04), // #B45309
                        ],
                        center: .init(x: 0.32, y: 0.28),
                        startRadius: 2,
                        endRadius: 21
                    )
                )
                .frame(width: 30, height: 30)
                .overlay(
                    Circle()
                        .strokeBorder(Color(red: 1.0, green: 0.96, blue: 0.78).opacity(0.85), lineWidth: 1.1)
                )
                .shadow(
                    color: Color(red: 0.71, green: 0.33, blue: 0.04).opacity(animated ? 0.38 : 0.26),
                    radius: animated ? 6 : 4,
                    y: animated ? 4 : 3
                )

            // Recessed inner rim ring.
            Circle()
                .strokeBorder(
                    LinearGradient(
                        colors: [
                            Color(red: 0.71, green: 0.33, blue: 0.04).opacity(0.65),
                            Color(red: 0.99, green: 0.90, blue: 0.54).opacity(0.75),
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 1.2
                )
                .frame(width: 22, height: 22)

            // Embossed diamond sparkle emblem inside the coin rim.
            Image(systemName: "sparkle")
                .font(.system(size: 11, weight: .black))
                .foregroundStyle(Color(red: 0.64, green: 0.29, blue: 0.03).opacity(0.82))
                .offset(x: 0.4, y: 0.4)
            Image(systemName: "sparkle")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(Color(red: 1.0, green: 0.96, blue: 0.78))

            // Specular diagonal sheen streak.
            Capsule()
                .fill(Color.white.opacity(0.55))
                .frame(width: 10, height: 2.5)
                .rotationEffect(.degrees(-35))
                .offset(x: -5.5, y: -6.5)
        }
        .scaleEffect(x: 1.0, y: 0.94)
    }

    private func moodSparkles(animated: Bool) -> some View {
        ZStack {
            Image(systemName: "sparkle")
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(Color(red: 0.98, green: 0.75, blue: 0.14))
                .opacity((animated && isCoinFloating) ? 1.0 : 0.65)
                .offset(x: 42, y: -36)
            Image(systemName: "sparkle")
                .font(.system(size: 8, weight: .bold))
                .foregroundStyle(
                    finish == .mintEmeraldClay
                        ? Color(red: 0.06, green: 0.73, blue: 0.51)
                        : Color(red: 0.99, green: 0.90, blue: 0.54)
                )
                .opacity((animated && isCoinFloating) ? 0.9 : 0.5)
                .offset(x: -44, y: -28)
        }
    }

    // MARK: - Material Palettes (Hybrid A Light & Candidate C Dark)

    private var bodyRadialGradient: RadialGradient {
        switch finish {
        case .mintEmeraldClay:
            return RadialGradient(
                colors: [
                    Color(red: 0.43, green: 0.91, blue: 0.72), // #6EE7B7
                    Color(red: 0.20, green: 0.83, blue: 0.60), // #34D399
                    Color(red: 0.02, green: 0.59, blue: 0.41), // #059669
                ],
                center: .init(x: 0.34, y: 0.28),
                startRadius: 6,
                endRadius: 64
            )
        case .obsidianGoldMetallicClay:
            return RadialGradient(
                colors: [
                    Color(red: 0.25, green: 0.25, blue: 0.27), // #3F3F46
                    Color(red: 0.09, green: 0.09, blue: 0.11), // #18181B
                    Color(red: 0.04, green: 0.04, blue: 0.04), // #09090B
                ],
                center: .init(x: 0.34, y: 0.26),
                startRadius: 5,
                endRadius: 62
            )
        }
    }

    private var bodyRimStrokeGradient: LinearGradient {
        switch finish {
        case .mintEmeraldClay:
            return LinearGradient(
                colors: [
                    Color.white.opacity(0.45),
                    Color(red: 0.02, green: 0.47, blue: 0.34).opacity(0.35),
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        case .obsidianGoldMetallicClay:
            return LinearGradient(
                colors: [
                    Color(red: 0.99, green: 0.90, blue: 0.54).opacity(0.75), // #FDE68A
                    Color(red: 0.96, green: 0.62, blue: 0.04).opacity(0.45), // #F59E0B
                    Color(red: 0.71, green: 0.33, blue: 0.04).opacity(0.22), // #B45309
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        }
    }

    private var earOuterGradient: LinearGradient {
        switch finish {
        case .mintEmeraldClay:
            return LinearGradient(
                colors: [
                    Color(red: 0.43, green: 0.91, blue: 0.72),
                    Color(red: 0.02, green: 0.59, blue: 0.41),
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        case .obsidianGoldMetallicClay:
            return LinearGradient(
                colors: [
                    Color(red: 0.25, green: 0.25, blue: 0.27),
                    Color(red: 0.06, green: 0.06, blue: 0.07),
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        }
    }

    private var earInnerColor: Color {
        switch finish {
        case .mintEmeraldClay:
            return Color(red: 0.65, green: 0.95, blue: 0.82)
        case .obsidianGoldMetallicClay:
            return Color(red: 0.96, green: 0.62, blue: 0.04).opacity(0.55)
        }
    }

    private var earRimColor: Color {
        switch finish {
        case .mintEmeraldClay:
            return Color.white.opacity(0.28)
        case .obsidianGoldMetallicClay:
            return Color(red: 0.96, green: 0.62, blue: 0.04).opacity(0.52)
        }
    }

    private func legGradient(isForeground: Bool) -> LinearGradient {
        switch finish {
        case .mintEmeraldClay:
            return LinearGradient(
                colors: isForeground
                    ? [Color(red: 0.20, green: 0.83, blue: 0.60), Color(red: 0.02, green: 0.53, blue: 0.37)]
                    : [Color(red: 0.05, green: 0.56, blue: 0.40), Color(red: 0.02, green: 0.39, blue: 0.28)],
                startPoint: .top,
                endPoint: .bottom
            )
        case .obsidianGoldMetallicClay:
            return LinearGradient(
                colors: isForeground
                    ? [Color(red: 0.20, green: 0.20, blue: 0.23), Color(red: 0.05, green: 0.05, blue: 0.06)]
                    : [Color(red: 0.12, green: 0.12, blue: 0.14), Color(red: 0.03, green: 0.03, blue: 0.04)],
                startPoint: .top,
                endPoint: .bottom
            )
        }
    }

    private var tailColor: Color {
        switch finish {
        case .mintEmeraldClay:
            return Color(red: 0.02, green: 0.59, blue: 0.41)
        case .obsidianGoldMetallicClay:
            return Color(red: 0.96, green: 0.62, blue: 0.04).opacity(0.85)
        }
    }

    private var snoutGradient: RadialGradient {
        switch finish {
        case .mintEmeraldClay:
            return RadialGradient(
                colors: [
                    Color(red: 0.65, green: 0.95, blue: 0.82),
                    Color(red: 0.20, green: 0.83, blue: 0.60),
                    Color(red: 0.02, green: 0.59, blue: 0.41),
                ],
                center: .init(x: 0.36, y: 0.28),
                startRadius: 2,
                endRadius: 20
            )
        case .obsidianGoldMetallicClay:
            return RadialGradient(
                colors: [
                    Color(red: 0.28, green: 0.28, blue: 0.31),
                    Color(red: 0.12, green: 0.12, blue: 0.15),
                    Color(red: 0.05, green: 0.05, blue: 0.07),
                ],
                center: .init(x: 0.35, y: 0.28),
                startRadius: 2,
                endRadius: 20
            )
        }
    }

    private var snoutRimColor: Color {
        switch finish {
        case .mintEmeraldClay:
            return Color.white.opacity(0.4)
        case .obsidianGoldMetallicClay:
            return Color(red: 0.96, green: 0.62, blue: 0.04).opacity(0.55)
        }
    }

    private var nostrilColor: Color {
        switch finish {
        case .mintEmeraldClay:
            return Color(red: 0.02, green: 0.31, blue: 0.23)
        case .obsidianGoldMetallicClay:
            return Color(red: 0.98, green: 0.75, blue: 0.14) // Warm gold nostrils
        }
    }

    private var bottomBounceHighlight: Color {
        switch finish {
        case .mintEmeraldClay:
            return Color(red: 0.65, green: 0.95, blue: 0.82).opacity(0.35)
        case .obsidianGoldMetallicClay:
            return Color(red: 0.96, green: 0.62, blue: 0.04).opacity(0.28)
        }
    }

    private var bodyDropShadowColor: Color {
        switch finish {
        case .mintEmeraldClay:
            return Color(red: 0.02, green: 0.47, blue: 0.34).opacity(0.26)
        case .obsidianGoldMetallicClay:
            return Color.black.opacity(0.55)
        }
    }

    private var groundShadowColor: Color {
        switch finish {
        case .mintEmeraldClay:
            return Color(red: 0.02, green: 0.47, blue: 0.34).opacity(0.24)
        case .obsidianGoldMetallicClay:
            return Color(red: 0.96, green: 0.62, blue: 0.04).opacity(0.18)
        }
    }

    private var badgeBackground: Color {
        switch finish {
        case .mintEmeraldClay:
            return Color.white.opacity(0.88)
        case .obsidianGoldMetallicClay:
            return Color(red: 0.17, green: 0.17, blue: 0.18).opacity(0.92)
        }
    }

    private var badgeBorderColor: Color {
        switch finish {
        case .mintEmeraldClay:
            return Color(red: 0.02, green: 0.59, blue: 0.41).opacity(0.22)
        case .obsidianGoldMetallicClay:
            return Color(red: 0.96, green: 0.62, blue: 0.04).opacity(0.42)
        }
    }

    private var badgeForeground: Color {
        color(from: palette.textPrimary)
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

    // MARK: - Lifecycle & Lease Management

    private func startIdleAnimationsIfAllowed() {
        guard !reduceMotion && !isLowPowerMode && scenePhase == .active else {
            stopIdleAnimations()
            return
        }
        withAnimation(.easeInOut(duration: 2.2).repeatForever(autoreverses: true)) {
            isBreathing = true
        }
        withAnimation(.easeInOut(duration: 1.85).repeatForever(autoreverses: true)) {
            isCoinFloating = true
        }
    }

    private func stopIdleAnimations() {
        isBreathing = false
        isCoinFloating = false
    }

    private func acquireLeaseIfActive() {
        guard scenePhase == .active && !reduceMotion && !isLowPowerMode else {
            hasActiveLease = false
            stopIdleAnimations()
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
        stopIdleAnimations()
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
