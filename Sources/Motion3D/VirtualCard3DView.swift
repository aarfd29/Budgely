#if canImport(SwiftUI)
import SwiftUI
import CoreContracts

/// Apple Wallet–style 3D flip card rendering non-sensitive `VirtualCardMetadataDTO`
/// plus optional biometric-revealed full number / Virtual Account text (never CVV/CVC).
public struct VirtualCard3DView: View {
    public let card: VirtualCardMetadataDTO
    @Binding public var flipState: VirtualCard3DFlipState
    public let mode: BudgelyColorSchemeMode
    public let revealedFullNumber: String?
    public let revealedVirtualAccountNumber: String?
    public let onFlipRequested: (() -> Void)?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(
        card: VirtualCardMetadataDTO,
        flipState: Binding<VirtualCard3DFlipState>,
        mode: BudgelyColorSchemeMode,
        revealedFullNumber: String? = nil,
        revealedVirtualAccountNumber: String? = nil,
        onFlipRequested: (() -> Void)? = nil
    ) {
        self.card = card
        self._flipState = flipState
        self.mode = mode
        self.revealedFullNumber = revealedFullNumber
        self.revealedVirtualAccountNumber = revealedVirtualAccountNumber
        self.onFlipRequested = onFlipRequested
    }

    private var effectivelyFrozen: Bool {
        flipState.isFrozen || card.isFrozen
    }

    private var palette: BudgelyThemePalette {
        BudgelyThemePalette.palette(for: mode)
    }

    private var useCrossfade: Bool {
        flipState.shouldUseCrossfade(reduceMotion: reduceMotion)
    }

    public var body: some View {
        ZStack {
            if useCrossfade {
                frontFace
                    .opacity(flipState.face == .front ? 1 : 0)
                backFace
                    .opacity(flipState.face == .back ? 1 : 0)
            } else {
                ZStack {
                    frontFace
                        .opacity(flipState.face == .front ? 1 : 0)
                    backFace
                        .rotation3DEffect(.degrees(180), axis: (x: 0, y: 1, z: 0))
                        .opacity(flipState.face == .back ? 1 : 0)
                }
                .rotation3DEffect(
                    .degrees(flipState.rotationDegreesVisual),
                    axis: (x: 0, y: 1, z: 0),
                    perspective: 0.6
                )
            }
        }
        .frame(height: 210)
        .frame(maxWidth: .infinity)
        .overlay(frozenOverlay)
        .clipShape(.rect(cornerRadius: 20, style: .continuous))
        .overlay(cardRimStroke)
        .shadow(
            color: cardShadowColor,
            radius: mode == .dark ? 18 : 14,
            x: 0,
            y: 8
        )
        .contentShape(.rect(cornerRadius: 20, style: .continuous))
        .onTapGesture {
            triggerFlip()
        }
        .animation(
            useCrossfade ? .easeInOut(duration: 0.15) : .spring(response: 0.42, dampingFraction: 0.82),
            value: flipState.face
        )
        .accessibilityElement(children: .combine)
        .accessibilityLabel(accessibilityLabelText)
        .accessibilityHint("Double-tap to flip card")
        .accessibilityAddTraits(.isButton)
    }

    // MARK: - Card Faces

    private var frontFace: some View {
        ZStack(alignment: .topLeading) {
            cardSurfaceBackdrop(isBack: false)

            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(card.issuerName)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(cardPrimaryText.opacity(0.8))
                        Text(card.displayName)
                            .font(.headline.weight(.bold))
                            .foregroundStyle(cardPrimaryText)
                    }
                    Spacer()
                    HStack(spacing: 8) {
                        Image(systemName: "wave.3.right")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(contactlessColor)
                            .accessibilityHidden(true)

                        Text(card.network.rawValue.uppercased())
                            .font(.caption2.weight(.heavy))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(networkBadgeBackground, in: Capsule())
                            .foregroundStyle(networkBadgeForeground)
                    }
                }

                // Realistic metallic golden EMV chip with contact grid lines.
                emvChipView
                    .padding(.top, 2)

                Spacer(minLength: 4)

                Text(card.maskedNumber)
                    .font(.system(.title3, design: .rounded).weight(.bold))
                    .monospacedDigit()
                    .tracking(1.6)
                    .foregroundStyle(cardPrimaryText)
                    .shadow(color: Color.black.opacity(0.28), radius: 1, x: 0, y: 1)

                HStack(alignment: .bottom) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Virtual Card Vault")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(cardVaultLabelColor)
                        Text(card.cardholderName)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(cardPrimaryText.opacity(0.92))
                            .lineLimit(1)
                    }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 1) {
                        Text("EXPIRES")
                            .font(.system(size: 9, weight: .semibold))
                            .tracking(0.8)
                            .foregroundStyle(cardPrimaryText.opacity(0.65))
                        Text(card.formattedExpiry)
                            .font(.subheadline.weight(.semibold))
                            .monospacedDigit()
                            .foregroundStyle(cardPrimaryText)
                    }
                }
            }
            .padding(20)
        }
    }

    private var backFace: some View {
        ZStack {
            cardSurfaceBackdrop(isBack: true)

            VStack(alignment: .leading, spacing: 0) {
                // Subtle decorative metallic band (no CVV box ever rendered).
                Rectangle()
                    .fill(magneticBandGradient)
                    .frame(height: 30)
                    .overlay(
                        Rectangle()
                            .fill(accentStreakColor.opacity(0.18))
                            .frame(height: 1),
                        alignment: .bottom
                    )
                    .padding(.top, 16)

                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text(card.displayName)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(cardPrimaryText)
                        Spacer()
                        countdownRing
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        Text(flipState.remainingRevealSeconds > 0 ? "CARD NUMBER" : "MASKED NUMBER")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(cardPrimaryText.opacity(0.68))

                        Text(displayedBackNumber)
                            .font(.system(.headline, design: .rounded).weight(.bold))
                            .monospacedDigit()
                            .tracking(1.1)
                            .foregroundStyle(cardPrimaryText)
                    }

                    if let va = revealedVirtualAccountNumber,
                       !va.isEmpty,
                       flipState.remainingRevealSeconds > 0 {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("VIRTUAL ACCOUNT")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(cardPrimaryText.opacity(0.68))
                            Text(va)
                                .font(.system(.subheadline, design: .rounded).weight(.semibold))
                                .monospacedDigit()
                                .foregroundStyle(cardPrimaryText)
                        }
                    }

                    Spacer(minLength: 0)

                    HStack {
                        Text("Virtual Card Vault")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(cardVaultLabelColor)
                        Spacer()
                        Text("Exp \(card.formattedExpiry) · No CVV stored")
                            .font(.caption2.weight(.medium))
                            .monospacedDigit()
                            .foregroundStyle(cardPrimaryText.opacity(0.76))
                    }
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 14)
            }
        }
    }

    // MARK: - Surface Artwork (Wave Arcs + Brushed Sheen + EMV Chip)

    private func cardSurfaceBackdrop(isBack: Bool) -> some View {
        ZStack {
            cardBackground

            // Curved decorative glossy wave arcs and diagonal metallic sheen.
            Canvas { context, size in
                let w = size.width
                let h = size.height

                // Diagonal specular light streak.
                var sheen = Path()
                sheen.move(to: CGPoint(x: w * (isBack ? 0.12 : 0.18), y: 0))
                sheen.addLine(to: CGPoint(x: w * (isBack ? 0.36 : 0.44), y: 0))
                sheen.addLine(to: CGPoint(x: w * (isBack ? 0.14 : 0.22), y: h))
                sheen.addLine(to: CGPoint(x: w * -0.06, y: h))
                sheen.closeSubpath()

                let sheenColors: [Color] = isObsidianGoldStyle
                    ? [
                        Color(red: 0.96, green: 0.62, blue: 0.04).opacity(0.16),
                        Color(red: 0.99, green: 0.90, blue: 0.54).opacity(0.06),
                        Color.clear,
                    ]
                    : [
                        Color.white.opacity(0.14),
                        Color.white.opacity(0.04),
                        Color.clear,
                    ]
                context.fill(
                    sheen,
                    with: .linearGradient(
                        Gradient(colors: sheenColors),
                        startPoint: CGPoint(x: w * 0.2, y: 0),
                        endPoint: CGPoint(x: w * 0.1, y: h)
                    )
                )

                // Large primary curved decorative wave sweeping across right half.
                var wave1 = Path()
                wave1.move(to: CGPoint(x: w * 0.42, y: h))
                wave1.addCurve(
                    to: CGPoint(x: w, y: h * 0.18),
                    control1: CGPoint(x: w * 0.62, y: h * 0.88),
                    control2: CGPoint(x: w * 0.72, y: h * 0.36)
                )
                wave1.addLine(to: CGPoint(x: w, y: h))
                wave1.closeSubpath()
                context.fill(wave1, with: .color(wavePrimaryColor))

                // Secondary tighter translucent wave arc for layered depth.
                var wave2 = Path()
                wave2.move(to: CGPoint(x: w * 0.58, y: h))
                wave2.addCurve(
                    to: CGPoint(x: w, y: h * 0.44),
                    control1: CGPoint(x: w * 0.76, y: h * 0.94),
                    control2: CGPoint(x: w * 0.84, y: h * 0.62)
                )
                wave2.addLine(to: CGPoint(x: w, y: h))
                wave2.closeSubpath()
                context.fill(wave2, with: .color(waveSecondaryColor))

                // Crisp decorative arc stroke along the crest of wave 1.
                var crest = Path()
                crest.move(to: CGPoint(x: w * 0.42, y: h))
                crest.addCurve(
                    to: CGPoint(x: w, y: h * 0.18),
                    control1: CGPoint(x: w * 0.62, y: h * 0.88),
                    control2: CGPoint(x: w * 0.72, y: h * 0.36)
                )
                context.stroke(
                    crest,
                    with: .color(waveCrestColor),
                    style: StrokeStyle(lineWidth: isObsidianGoldStyle ? 1.2 : 1.0)
                )

                // Soft radial top-right glow orb.
                let orbRect = CGRect(x: w * 0.66, y: -h * 0.25, width: w * 0.48, height: w * 0.48)
                context.fill(
                    Path(ellipseIn: orbRect),
                    with: .radialGradient(
                        Gradient(colors: [topRightGlowColor, Color.clear]),
                        center: CGPoint(x: orbRect.midX, y: orbRect.midY),
                        startRadius: 4,
                        endRadius: orbRect.width * 0.5
                    )
                )
            }
            .allowsHitTesting(false)
        }
    }

    private var emvChipView: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [
                            Color(red: 0.99, green: 0.90, blue: 0.54), // #FDE68A
                            Color(red: 0.96, green: 0.62, blue: 0.04), // #F59E0B
                            Color(red: 0.71, green: 0.33, blue: 0.04), // #B45309
                            Color(red: 0.85, green: 0.47, blue: 0.02), // #D97706
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .frame(width: 42, height: 30)
                .overlay(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .strokeBorder(Color(red: 1.0, green: 0.96, blue: 0.78).opacity(0.65), lineWidth: 0.9)
                )
                .shadow(color: Color.black.opacity(0.28), radius: 2, x: 0, y: 1)

            // Crisp metallic EMV contact grid lines.
            Canvas { context, size in
                let w = size.width
                let h = size.height
                let stroke = StrokeStyle(lineWidth: 0.95, lineCap: .round)
                let lineColor = Color(red: 0.47, green: 0.21, blue: 0.06).opacity(0.58)

                // Horizontal contact lines.
                var h1 = Path()
                h1.move(to: CGPoint(x: 0, y: h * 0.34))
                h1.addLine(to: CGPoint(x: w * 0.32, y: h * 0.34))
                h1.move(to: CGPoint(x: w * 0.68, y: h * 0.34))
                h1.addLine(to: CGPoint(x: w, y: h * 0.34))

                h1.move(to: CGPoint(x: 0, y: h * 0.66))
                h1.addLine(to: CGPoint(x: w * 0.32, y: h * 0.66))
                h1.move(to: CGPoint(x: w * 0.68, y: h * 0.66))
                h1.addLine(to: CGPoint(x: w, y: h * 0.66))
                context.stroke(h1, with: .color(lineColor), style: stroke)

                // Vertical contact lines flanking center plate.
                var v1 = Path()
                v1.move(to: CGPoint(x: w * 0.32, y: 0))
                v1.addLine(to: CGPoint(x: w * 0.32, y: h))
                v1.move(to: CGPoint(x: w * 0.68, y: 0))
                v1.addLine(to: CGPoint(x: w * 0.68, y: h))
                context.stroke(v1, with: .color(lineColor), style: stroke)

                // Center rounded contact island.
                let island = CGRect(x: w * 0.32, y: h * 0.24, width: w * 0.36, height: h * 0.52)
                context.stroke(
                    Path(roundedRect: island, cornerRadius: 3.5),
                    with: .color(lineColor),
                    style: stroke
                )
            }
            .frame(width: 42, height: 30)
            .clipShape(.rect(cornerRadius: 7, style: .continuous))
        }
        .accessibilityHidden(true)
    }

    // MARK: - Countdown & Frozen Overlay

    private var countdownRing: some View {
        ZStack {
            Circle()
                .stroke(cardPrimaryText.opacity(0.2), lineWidth: 3)
            Circle()
                .trim(from: 0, to: flipState.countdownFractionVisual)
                .stroke(
                    accentStreakColor,
                    style: StrokeStyle(lineWidth: 3, lineCap: .round)
                )
                .rotationEffect(.degrees(-90))
            Text("\(max(0, flipState.remainingRevealSeconds))")
                .font(.caption2.weight(.bold))
                .monospacedDigit()
                .foregroundStyle(cardPrimaryText)
        }
        .frame(width: 34, height: 34)
        .accessibilityLabel("\(max(0, flipState.remainingRevealSeconds)) seconds remaining")
    }

    @ViewBuilder
    private var frozenOverlay: some View {
        if effectivelyFrozen {
            ZStack {
                Color(red: 0.78, green: 0.87, blue: 0.96)
                    .opacity(flipState.isFrozen ? flipState.frostOverlayOpacityVisual : 0.55)
                HStack(spacing: 6) {
                    Image(systemName: "shield.lefthalf.filled.badge.checkmark")
                        .font(.caption.weight(.bold))
                    Text("Frozen")
                        .font(.caption.weight(.bold))
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(Color.black.opacity(0.58), in: Capsule())
                .foregroundStyle(Color.white)
            }
            .allowsHitTesting(false)
        }
    }

    // MARK: - Theme Tokens & Derived Styling

    private var isObsidianGoldStyle: Bool {
        card.themeStyle == .obsidianGold
    }

    private var displayedBackNumber: String {
        if flipState.remainingRevealSeconds > 0,
           let full = revealedFullNumber,
           !full.isEmpty {
            return full
        }
        return card.maskedNumber
    }

    private var cardBackground: LinearGradient {
        let colors = gradientColors(for: card.themeStyle)
        return LinearGradient(
            colors: colors,
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }

    private var cardPrimaryText: Color {
        switch card.themeStyle {
        case .frostedGlass:
            return color(from: palette.textPrimary)
        default:
            return .white
        }
    }

    private var cardVaultLabelColor: Color {
        isObsidianGoldStyle
            ? Color(red: 0.98, green: 0.75, blue: 0.14).opacity(0.92)
            : cardPrimaryText.opacity(0.72)
    }

    private var contactlessColor: Color {
        isObsidianGoldStyle
            ? Color(red: 0.98, green: 0.75, blue: 0.14).opacity(0.85)
            : cardPrimaryText.opacity(0.78)
    }

    private var accentStreakColor: Color {
        isObsidianGoldStyle
            ? Color(red: 0.96, green: 0.62, blue: 0.04) // #F59E0B
            : cardPrimaryText
    }

    private var networkBadgeBackground: Color {
        isObsidianGoldStyle
            ? Color(red: 0.96, green: 0.62, blue: 0.04).opacity(0.20)
            : cardPrimaryText.opacity(0.16)
    }

    private var networkBadgeForeground: Color {
        isObsidianGoldStyle
            ? Color(red: 0.99, green: 0.90, blue: 0.54)
            : cardPrimaryText
    }

    private var wavePrimaryColor: Color {
        if isObsidianGoldStyle {
            return Color(red: 0.96, green: 0.62, blue: 0.04).opacity(0.12)
        }
        switch card.themeStyle {
        case .frostedGlass:
            return Color(red: 0.31, green: 0.27, blue: 0.90).opacity(mode == .dark ? 0.14 : 0.08)
        default:
            return Color.white.opacity(0.10)
        }
    }

    private var waveSecondaryColor: Color {
        if isObsidianGoldStyle {
            return Color(red: 0.99, green: 0.90, blue: 0.54).opacity(0.08)
        }
        switch card.themeStyle {
        case .frostedGlass:
            return Color(red: 0.01, green: 0.52, blue: 0.78).opacity(mode == .dark ? 0.12 : 0.06)
        default:
            return Color.white.opacity(0.08)
        }
    }

    private var waveCrestColor: Color {
        if isObsidianGoldStyle {
            return Color(red: 0.96, green: 0.62, blue: 0.04).opacity(0.32)
        }
        return Color.white.opacity(card.themeStyle == .frostedGlass ? 0.35 : 0.18)
    }

    private var topRightGlowColor: Color {
        if isObsidianGoldStyle {
            return Color(red: 0.96, green: 0.62, blue: 0.04).opacity(0.22)
        }
        switch card.themeStyle {
        case .midnightIndigo:
            return Color(red: 0.51, green: 0.55, blue: 0.97).opacity(0.35)
        case .frostedGlass:
            return Color.white.opacity(mode == .dark ? 0.08 : 0.45)
        default:
            return Color.white.opacity(0.18)
        }
    }

    private var magneticBandGradient: LinearGradient {
        if isObsidianGoldStyle {
            return LinearGradient(
                colors: [Color(red: 0.05, green: 0.05, blue: 0.06), Color(red: 0.12, green: 0.10, blue: 0.07)],
                startPoint: .leading,
                endPoint: .trailing
            )
        }
        return LinearGradient(
            colors: [Color.black.opacity(0.45), Color.black.opacity(0.28)],
            startPoint: .leading,
            endPoint: .trailing
        )
    }

    private var cardRimStroke: some View {
        RoundedRectangle(cornerRadius: 20, style: .continuous)
            .strokeBorder(
                LinearGradient(
                    colors: isObsidianGoldStyle
                        ? [
                            Color(red: 0.98, green: 0.75, blue: 0.14).opacity(0.42),
                            Color(red: 0.96, green: 0.62, blue: 0.04).opacity(0.16),
                            Color.white.opacity(0.06),
                        ]
                        : [
                            Color.white.opacity(0.30),
                            Color.white.opacity(0.06),
                        ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                ),
                lineWidth: 1
            )
            .allowsHitTesting(false)
    }

    private var cardShadowColor: Color {
        if isObsidianGoldStyle {
            return Color.black.opacity(0.55)
        }
        return mode == .dark
            ? Color.black.opacity(0.45)
            : Color(red: 0.19, green: 0.18, blue: 0.51).opacity(0.24)
    }

    private func gradientColors(for style: CardThemeStyle) -> [Color] {
        switch style {
        case .midnightIndigo:
            // Concept Light hero card (#4338CA -> #3730A3 -> #312E81).
            return [
                Color(red: 0.26, green: 0.22, blue: 0.79), // #4338CA
                Color(red: 0.22, green: 0.19, blue: 0.64), // #3730A3
                Color(red: 0.19, green: 0.18, blue: 0.51), // #312E81
            ]
        case .oceanBlue:
            return [
                Color(red: 0.01, green: 0.32, blue: 0.53),
                Color(red: 0.01, green: 0.44, blue: 0.68),
                Color(red: 0.01, green: 0.52, blue: 0.78),
            ]
        case .emeraldClay:
            return [
                Color(red: 0.02, green: 0.37, blue: 0.27),
                Color(red: 0.02, green: 0.59, blue: 0.41),
                Color(red: 0.09, green: 0.64, blue: 0.29),
            ]
        case .obsidianGold:
            // Concept Dark brushed obsidian-gold sheen (#27272A -> #18181B -> #3B2F18).
            return [
                Color(red: 0.15, green: 0.15, blue: 0.16), // #27272A
                Color(red: 0.09, green: 0.09, blue: 0.11), // #18181B
                Color(red: 0.23, green: 0.18, blue: 0.09), // #3B2F18
            ]
        case .crimsonMetal:
            return [
                Color(red: 0.45, green: 0.07, blue: 0.12),
                Color(red: 0.65, green: 0.11, blue: 0.14),
                Color(red: 0.86, green: 0.15, blue: 0.15),
            ]
        case .frostedGlass:
            if mode == .dark {
                return [Color(red: 0.16, green: 0.16, blue: 0.19), Color(red: 0.24, green: 0.24, blue: 0.27)]
            }
            return [Color(red: 0.95, green: 0.96, blue: 0.98), Color(red: 0.87, green: 0.89, blue: 0.93)]
        }
    }

    private var accessibilityLabelText: String {
        let stateNote = effectivelyFrozen ? ", frozen" : ""
        let faceNote = flipState.face == .front ? "front" : "back"
        return "\(card.displayName) by \(card.issuerName), ending in \(card.last4), expires \(card.formattedExpiry), \(faceNote) side\(stateNote)"
    }

    private func triggerFlip() {
        if let onFlipRequested {
            onFlipRequested()
        } else {
            flipState.toggle()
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
