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
        .shadow(color: Color.black.opacity(mode == .dark ? 0.45 : 0.14), radius: 14, x: 0, y: 8)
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

    private var frontFace: some View {
        ZStack(alignment: .topLeading) {
            cardBackground

            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(card.issuerName)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(cardPrimaryText.opacity(0.85))
                        Text(card.displayName)
                            .font(.headline.weight(.bold))
                            .foregroundStyle(cardPrimaryText)
                    }
                    Spacer()
                    Text(card.network.rawValue.uppercased())
                        .font(.caption2.weight(.heavy))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(cardPrimaryText.opacity(0.16), in: Capsule())
                        .foregroundStyle(cardPrimaryText)
                }

                Spacer(minLength: 8)

                Text(card.maskedNumber)
                    .font(.system(.title3, design: .rounded).weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(cardPrimaryText)

                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("CARDHOLDER")
                            .font(.caption2)
                            .foregroundStyle(cardPrimaryText.opacity(0.7))
                        Text(card.cardholderName)
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(cardPrimaryText)
                            .lineLimit(1)
                    }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 2) {
                        Text("EXPIRES")
                            .font(.caption2)
                            .foregroundStyle(cardPrimaryText.opacity(0.7))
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
            cardBackground

            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text(card.displayName)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(cardPrimaryText)
                    Spacer()
                    countdownRing
                }

                Divider()
                    .overlay(cardPrimaryText.opacity(0.24))

                VStack(alignment: .leading, spacing: 6) {
                    Text(flipState.remainingRevealSeconds > 0 ? "CARD NUMBER" : "MASKED NUMBER")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(cardPrimaryText.opacity(0.7))

                    Text(displayedBackNumber)
                        .font(.system(.headline, design: .rounded).weight(.bold))
                        .monospacedDigit()
                        .foregroundStyle(cardPrimaryText)
                }

                if let va = revealedVirtualAccountNumber,
                   !va.isEmpty,
                   flipState.remainingRevealSeconds > 0 {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("VIRTUAL ACCOUNT")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(cardPrimaryText.opacity(0.7))
                        Text(va)
                            .font(.system(.subheadline, design: .rounded).weight(.semibold))
                            .monospacedDigit()
                            .foregroundStyle(cardPrimaryText)
                    }
                }

                Spacer(minLength: 0)

                HStack {
                    Text("Expires \(card.formattedExpiry)")
                        .font(.caption.weight(.medium))
                        .monospacedDigit()
                        .foregroundStyle(cardPrimaryText.opacity(0.85))
                    Spacer()
                    Text("No CVV stored")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(cardPrimaryText.opacity(0.7))
                }
            }
            .padding(20)
        }
    }

    private var countdownRing: some View {
        ZStack {
            Circle()
                .stroke(cardPrimaryText.opacity(0.2), lineWidth: 3)
            Circle()
                .trim(from: 0, to: flipState.countdownFractionVisual)
                .stroke(
                    cardPrimaryText,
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

    private func gradientColors(for style: CardThemeStyle) -> [Color] {
        switch style {
        case .midnightIndigo:
            return [Color(red: 0.19, green: 0.18, blue: 0.51), Color(red: 0.31, green: 0.27, blue: 0.90)]
        case .oceanBlue:
            return [Color(red: 0.01, green: 0.32, blue: 0.53), Color(red: 0.01, green: 0.52, blue: 0.78)]
        case .emeraldClay:
            return [Color(red: 0.04, green: 0.44, blue: 0.28), Color(red: 0.09, green: 0.64, blue: 0.29)]
        case .obsidianGold:
            return [Color(red: 0.11, green: 0.11, blue: 0.13), Color(red: 0.38, green: 0.27, blue: 0.07)]
        case .crimsonMetal:
            return [Color(red: 0.45, green: 0.07, blue: 0.12), Color(red: 0.86, green: 0.15, blue: 0.15)]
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
