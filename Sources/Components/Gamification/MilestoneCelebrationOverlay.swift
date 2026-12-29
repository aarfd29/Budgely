#if canImport(SwiftUI)
import SwiftUI
import CoreContracts
#if canImport(UIKit)
import UIKit
#endif

/// Compact 3D trophy/coin celebration badge paired with a short auto-stopping (`2.2s`)
/// confetti burst strictly gated by `accessibilityReduceMotion` and `isLowPowerModeEnabled`.
public struct MilestoneCelebrationOverlay: View {
    public let event: MilestoneEvent
    public let mode: BudgelyColorSchemeMode
    public let onDismiss: (() -> Void)?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var badgeScale: CGFloat = 1.0
    @State private var confettiStartDate: Date?
    @State private var showConfetti: Bool = false

    public init(
        event: MilestoneEvent,
        mode: BudgelyColorSchemeMode,
        onDismiss: (() -> Void)? = nil
    ) {
        self.event = event
        self.mode = mode
        self.onDismiss = onDismiss
    }

    private var isLowPowerMode: Bool {
        #if os(iOS) || os(macOS) || os(tvOS) || os(watchOS) || os(visionOS)
        return ProcessInfo.processInfo.isLowPowerModeEnabled
        #else
        return false
        #endif
    }

    private var palette: BudgelyThemePalette {
        BudgelyThemePalette.palette(for: mode)
    }

    private var allowsConfetti: Bool {
        GamificationMilestoneEngine.shouldPlayConfetti(
            reduceMotion: reduceMotion,
            isLowPowerMode: isLowPowerMode
        )
    }

    private var confettiDurationVisual: TimeInterval {
        let bounded = min(event.confettiDurationSeconds, GamificationMilestoneEngine.maxConfettiDurationSeconds)
        return max(0.0, NSDecimalNumber(decimal: bounded).doubleValue)
    }

    public var body: some View {
        ZStack {
            if showConfetti, allowsConfetti, let start = confettiStartDate {
                confettiBurst(startDate: start, duration: confettiDurationVisual)
                    .allowsHitTesting(false)
            }

            celebrationCard
                .scaleEffect(badgeScale)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Milestone achieved: \(event.title)")
        .onAppear {
            startCelebration()
        }
        .task(id: showConfetti) {
            guard showConfetti else { return }
            let duration = confettiDurationVisual
            guard duration > 0 else {
                showConfetti = false
                return
            }
            let nanos = UInt64(duration * 1_000_000_000)
            do {
                try await Task.sleep(nanoseconds: nanos)
                guard !Task.isCancelled else { return }
                showConfetti = false
            } catch {
                // Cancelled automatically when view disappears or showConfetti changes.
            }
        }
    }

    private var celebrationCard: some View {
        HStack(spacing: 14) {
            ZStack {
                Circle()
                    .fill(
                        LinearGradient(
                            colors: [
                                Color(red: 0.98, green: 0.75, blue: 0.14),
                                Color(red: 0.85, green: 0.47, blue: 0.02),
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: 52, height: 52)
                    .shadow(color: Color(red: 0.96, green: 0.62, blue: 0.04).opacity(0.35), radius: 8, y: 4)

                Image(systemName: iconName(for: event.kind))
                    .font(.title2.weight(.bold))
                    // Obsidian Ink on Warm Gold guarantees WCAG AAA contrast.
                    .foregroundStyle(Color(red: 0.067, green: 0.094, blue: 0.153))
            }

            VStack(alignment: .leading, spacing: 2) {
                Text("Milestone Unlocked")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(color(from: palette.textSecondary))
                Text(event.title)
                    .font(.headline.weight(.bold))
                    .foregroundStyle(color(from: palette.textPrimary))
            }

            Spacer(minLength: 8)

            if let onDismiss {
                Button(action: onDismiss) {
                    Image(systemName: "xmark.circle.fill")
                        .font(.title3)
                        .foregroundStyle(color(from: palette.textSecondary))
                        .frame(minWidth: 44, minHeight: 44)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Dismiss milestone")
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .background(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(color(from: palette.surfaceElevated))
                .shadow(color: Color.black.opacity(mode == .dark ? 0.5 : 0.14), radius: 16, y: 8)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(color(from: palette.brandAccent).opacity(0.4), lineWidth: 1)
        )
        .padding(.horizontal, 16)
    }

    private func confettiBurst(startDate: Date, duration: TimeInterval) -> some View {
        let particleColors: [Color] = [
            color(from: palette.semanticIncome),
            color(from: palette.semanticCaution),
            color(from: palette.brandAccent),
            color(from: palette.brandSecondary),
            color(from: palette.semanticTransfer),
        ]

        return TimelineView(.animation(paused: !showConfetti)) { context in
            Canvas { graphics, size in
                let elapsed = context.date.timeIntervalSince(startDate)
                guard elapsed >= 0, duration > 0, elapsed <= duration else {
                    return
                }
                let progress = elapsed / duration
                let fade = max(0.0, 1.0 - progress)
                let particleCount = 28

                for index in 0..<particleCount {
                    let seed = Double(index)
                    let angle = (seed / Double(particleCount)) * Double.pi * 2.0
                    let speed = 80.0 + Double((index * 37) % 120)
                    let gravity = 160.0 * progress * progress
                    let x = size.width * 0.5 + cos(angle) * speed * progress
                    let y = size.height * 0.45 + sin(angle) * speed * progress + gravity

                    let pieceSize = CGSize(width: 7, height: 4 + Double(index % 4))
                    let rect = CGRect(
                        x: x - pieceSize.width * 0.5,
                        y: y - pieceSize.height * 0.5,
                        width: pieceSize.width,
                        height: pieceSize.height
                    )
                    let color = particleColors[index % particleColors.count].opacity(fade)
                    graphics.fill(Path(roundedRect: rect, cornerRadius: 1.5), with: .color(color))
                }
            }
        }
        .frame(height: 220)
    }

    private func startCelebration() {
        guard allowsConfetti else {
            badgeScale = 1.0
            showConfetti = false
            return
        }

        #if canImport(UIKit) && !os(watchOS)
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        #endif

        badgeScale = 0.88
        withAnimation(.spring(response: 0.42, dampingFraction: 0.68)) {
            badgeScale = 1.0
        }

        let duration = confettiDurationVisual
        guard duration > 0 else { return }
        confettiStartDate = Date()
        showConfetti = true
    }

    private func iconName(for kind: MilestoneKind) -> String {
        switch kind {
        case .streak7d, .streak30d, .streak90d:
            return "flame.fill"
        case .emergency25, .emergency50, .emergency100:
            return "shield.checkered"
        case .goalCompleted:
            return "trophy.fill"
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
