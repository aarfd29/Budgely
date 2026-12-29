#if canImport(SwiftUI)
import SwiftUI
import CoreContracts

/// Rolling numeric readout for balances, daily spend, and chart totals.
///
/// Uses `.contentTransition(.numericText(countsDown:))`, `.monospacedDigit()`, and `SF Pro Rounded`,
/// automatically switching to instant opacity crossfade when `accessibilityReduceMotion` is enabled.
public struct NumberTickerView: View {
    public let money: Money
    public let fontStyle: Font.TextStyle
    public let fontWeight: Font.Weight
    public let foregroundColor: Color?
    public let accessibilityLabelText: String?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var previousMinor: Int64

    public init(
        money: Money,
        fontStyle: Font.TextStyle = .largeTitle,
        fontWeight: Font.Weight = .bold,
        foregroundColor: Color? = nil,
        accessibilityLabel: String? = nil
    ) {
        self.money = money
        self.fontStyle = fontStyle
        self.fontWeight = fontWeight
        self.foregroundColor = foregroundColor
        self.accessibilityLabelText = accessibilityLabel
        self._previousMinor = State(initialValue: money.amountMinor)
    }

    private var ticker: NumberTickerModel {
        NumberTickerModel(oldMinor: previousMinor, newMinor: money.amountMinor)
    }

    public var body: some View {
        Text(money.formattedPlain)
            .font(.system(fontStyle, design: .rounded).weight(fontWeight))
            .monospacedDigit()
            .foregroundStyle(foregroundColor ?? Color.primary)
            .contentTransition(
                reduceMotion ? .opacity : .numericText(countsDown: ticker.countsDown)
            )
            .animation(
                reduceMotion
                    ? nil
                    : .spring(
                        response: NumberTickerSpring.response,
                        dampingFraction: NumberTickerSpring.dampingFraction
                    ),
                value: money.amountMinor
            )
            .onChange(of: money.amountMinor) { oldValue, _ in
                previousMinor = oldValue
            }
            .accessibilityLabel(accessibilityLabelText ?? "Amount")
            .accessibilityValue(money.formattedPlain)
    }
}
#endif
