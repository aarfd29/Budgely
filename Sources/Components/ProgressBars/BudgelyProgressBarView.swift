#if canImport(SwiftUI)
import SwiftUI
import CoreContracts
#if canImport(UIKit)
import UIKit
#endif

/// Staggered progressive horizontal bar with smooth Emerald → Amber → Crimson color interpolation,
/// single pulse when crossing `100%`, Reduce Motion instant fill, and VoiceOver percentage label.
public struct BudgelyProgressBarView: View {
    public let ratio: Decimal
    public let mode: BudgelyColorSchemeMode
    public let rowIndex: Int
    public let height: CGFloat
    public let label: String?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var displayedFill: Double = 0.0
    @State private var lastRatio: Decimal = 0
    @State private var pulseActive: Bool = false

    public init(
        ratio: Decimal,
        mode: BudgelyColorSchemeMode,
        rowIndex: Int = 0,
        height: CGFloat = 10,
        label: String? = nil
    ) {
        self.ratio = ratio
        self.mode = mode
        self.rowIndex = rowIndex
        self.height = height
        self.label = label
    }

    private var palette: BudgelyThemePalette {
        BudgelyThemePalette.palette(for: mode)
    }

    private var zone: ProgressHealthZone {
        ProgressColorInterpolator.zone(for: ratio)
    }

    private var fillColor: Color {
        let rgb = ProgressColorInterpolator.interpolateColor(ratio: ratio, mode: mode)
        return Color(red: rgb.red, green: rgb.green, blue: rgb.blue)
    }

    private var trackColor: Color {
        Color(
            red: Double(palette.borderSubtle.red) / 255.0,
            green: Double(palette.borderSubtle.green) / 255.0,
            blue: Double(palette.borderSubtle.blue) / 255.0
        )
    }

    private var accessibilityPercentageText: String {
        let safeRatio = ratio.isNaN ? 0 : max(0, ratio)
        var scaled = safeRatio * Decimal(100)
        var rounded = Decimal()
        NSDecimalRound(&rounded, &scaled, 0, .plain)
        return "\(NSDecimalString(&rounded, nil))%"
    }

    public var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .leading) {
                Capsule(style: .continuous)
                    .fill(trackColor)

                Capsule(style: .continuous)
                    .fill(fillColor)
                    .frame(width: max(0, geometry.size.width * displayedFill))
            }
        }
        .frame(height: height)
        .scaleEffect(x: 1.0, y: pulseActive ? 1.2 : 1.0, anchor: .center)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label ?? "Budget progress")
        .accessibilityValue("\(accessibilityPercentageText), \(zone.rawValue)")
        .onAppear {
            lastRatio = ratio
            updateFill(animateStagger: true)
        }
        .onChange(of: ratio) { oldValue, newValue in
            let crossedExceeded = ProgressColorInterpolator.shouldPulseOnExceed(
                previousRatio: oldValue,
                newRatio: newValue
            )
            lastRatio = newValue
            updateFill(animateStagger: false)
            if crossedExceeded {
                triggerSingleExceedPulse()
            }
        }
    }

    private func updateFill(animateStagger: Bool) {
        let target = ProgressColorInterpolator.clampedFillVisual(for: ratio)
        if reduceMotion {
            displayedFill = target
            return
        }
        let delaySeconds = animateStagger
            ? Double(ProgressColorInterpolator.staggerDelayMilliseconds(forIndex: rowIndex)) / 1000.0
            : 0.0
        withAnimation(
            .spring(
                response: ProgressColorInterpolator.fillSpringResponse,
                dampingFraction: ProgressColorInterpolator.fillSpringDampingFraction
            )
            .delay(delaySeconds)
        ) {
            displayedFill = target
        }
    }

    private func triggerSingleExceedPulse() {
        #if canImport(UIKit) && !os(watchOS)
        UINotificationFeedbackGenerator().notificationOccurred(.warning)
        #endif
        guard !reduceMotion else { return }
        withAnimation(.easeOut(duration: 0.16)) {
            pulseActive = true
        }
        withAnimation(.easeInOut(duration: 0.24).delay(0.16)) {
            pulseActive = false
        }
    }
}
#endif
