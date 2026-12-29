#if canImport(SwiftUI) && canImport(Charts)
import SwiftUI
import Charts
import CoreContracts
#if canImport(UIKit)
import UIKit
#endif
#if canImport(Accessibility)
import Accessibility
#endif

/// Interactive `SectorMark` donut chart with press/drag arc expansion (`+8pt`),
/// dimming of unselected slices (`0.55`), haptic selection tick, center rolling readout,
/// VoiceOver chart descriptor, and Reduce Motion fallback.
public struct InteractiveDonutChartView: View {
    public let slices: [CategorySlicePoint]
    public let mode: BudgelyColorSchemeMode
    @Binding public var selectedSliceID: UUID?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var selectedAngleValue: Double?
    @State private var previousCenterMinor: Int64 = 0

    public init(
        slices: [CategorySlicePoint],
        mode: BudgelyColorSchemeMode,
        selectedSliceID: Binding<UUID?>
    ) {
        self.slices = slices
        self.mode = mode
        self._selectedSliceID = selectedSliceID
    }

    private var palette: BudgelyThemePalette {
        BudgelyThemePalette.palette(for: mode)
    }

    private var projections: [DonutSliceProjection] {
        ChartDataTransformer.donutProjections(from: slices, selectedID: selectedSliceID)
    }

    private var activeSlice: CategorySlicePoint? {
        guard let selectedSliceID else { return nil }
        return slices.first(where: { $0.id == selectedSliceID })
    }

    private var totalMinor: Int64 {
        slices.reduce(Int64(0)) { partial, slice in
            let (sum, overflow) = partial.addingReportingOverflow(slice.amountMinor)
            return overflow ? Int64.max : sum
        }
    }

    private var centerMoney: Money? {
        if let active = activeSlice {
            return Money(amountMinor: active.amountMinor, currency: active.currency)
        }
        guard let first = slices.first else { return nil }
        return Money(amountMinor: totalMinor, currency: first.currency)
    }

    private var centerCountsDown: Bool {
        guard let centerMoney else { return false }
        return centerMoney.amountMinor < previousCenterMinor
    }

    public var body: some View {
        VStack(spacing: 16) {
            if slices.isEmpty {
                emptyState
            } else {
                chartSection
                legendSection
            }
        }
        .onAppear {
            previousCenterMinor = centerMoney?.amountMinor ?? 0
        }
        .onChange(of: selectedSliceID) { _, _ in
            fireSelectionHaptic()
            if let current = centerMoney?.amountMinor {
                previousCenterMinor = current
            }
        }
    }

    private var chartSection: some View {
        let baseChart = Chart(projections) { projection in
            SectorMark(
                angle: .value("Amount", projection.amountValue),
                innerRadius: .ratio(0.62),
                outerRadius: .inset(projection.outerRadiusBoostPt > 0 ? 0 : CGFloat(ChartMotionConstants.selectedSliceRadiusBoostPt)),
                angularInset: 1.5
            )
            .cornerRadius(6)
            .foregroundStyle(sliceColor(for: projection.subtype))
            .opacity(projection.isDimmed ? ChartMotionConstants.unselectedSliceOpacity : 1.0)
        }
        .chartAngleSelection(value: $selectedAngleValue)
        .onChange(of: selectedAngleValue) { _, newValue in
            resolveSelection(forAngleValue: newValue)
        }
        .chartBackground { proxy in
            GeometryReader { geometry in
                if let anchor = proxy.plotFrame {
                    let frame = geometry[anchor]
                    centerReadout
                        .frame(width: frame.width * 0.56, height: frame.height * 0.56)
                        .position(x: frame.midX, y: frame.midY)
                }
            }
        }
        .frame(height: 260)
        .animation(
            reduceMotion ? nil : .spring(response: 0.35, dampingFraction: 0.80),
            value: selectedSliceID
        )

        #if canImport(Accessibility)
        return baseChart
            .accessibilityChartDescriptor(DonutChartDescriptorRepresentable(slices: slices))
            .accessibilityValue(
                ChartDataTransformer.donutAccessibilitySummary(slices: slices, selectedID: selectedSliceID)
            )
        #else
        return baseChart
            .accessibilityValue(
                ChartDataTransformer.donutAccessibilitySummary(slices: slices, selectedID: selectedSliceID)
            )
        #endif
    }

    private var centerReadout: some View {
        VStack(spacing: 4) {
            if let active = activeSlice {
                Image(systemName: symbolName(for: active.subtype))
                    .font(.headline)
                    .foregroundStyle(sliceColor(for: active.subtype))
                Text(active.categoryName)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(color(from: palette.textSecondary))
                    .lineLimit(1)
                Text(percentString(for: active.shareRatio))
                    .font(.caption2.weight(.bold))
                    .monospacedDigit()
                    .foregroundStyle(color(from: palette.textPrimary))
            } else {
                Text("Total Spend")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(color(from: palette.textSecondary))
            }

            if let money = centerMoney {
                Text(money.formattedPlain)
                    .font(.system(.headline, design: .rounded).weight(.bold))
                    .monospacedDigit()
                    .foregroundStyle(color(from: palette.textPrimary))
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                    .contentTransition(reduceMotion ? .opacity : .numericText(countsDown: centerCountsDown))
            }
        }
        .multilineTextAlignment(.center)
    }

    private var legendSection: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 140), spacing: 8)], spacing: 8) {
            ForEach(slices) { slice in
                let isSelected = slice.id == selectedSliceID
                Button {
                    if isSelected {
                        selectedSliceID = nil
                    } else {
                        selectedSliceID = slice.id
                    }
                } label: {
                    HStack(spacing: 8) {
                        Circle()
                            .fill(sliceColor(for: slice.subtype))
                            .frame(width: 10, height: 10)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(slice.categoryName)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(color(from: palette.textPrimary))
                                .lineLimit(1)
                            Text(percentString(for: slice.shareRatio))
                                .font(.caption2)
                                .monospacedDigit()
                                .foregroundStyle(color(from: palette.textSecondary))
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .frame(minHeight: 44)
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(color(from: isSelected ? palette.surfaceElevated : palette.surfaceCard))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(
                                isSelected ? sliceColor(for: slice.subtype) : color(from: palette.borderSubtle),
                                lineWidth: isSelected ? 1.5 : 1
                            )
                    )
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(slice.categoryName), \(percentString(for: slice.shareRatio))")
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 8) {
            Image(systemName: "chart.pie")
                .font(.largeTitle)
                .foregroundStyle(color(from: palette.textSecondary))
            Text("No expense data")
                .font(.subheadline.weight(.medium))
                .foregroundStyle(color(from: palette.textSecondary))
        }
        .frame(height: 220)
        .frame(maxWidth: .infinity)
    }

    private func resolveSelection(forAngleValue value: Double?) {
        guard let value, value >= 0 else {
            return
        }
        var cumulative = 0.0
        for projection in projections {
            cumulative += projection.amountValue
            if value <= cumulative {
                if selectedSliceID != projection.id {
                    selectedSliceID = projection.id
                }
                return
            }
        }
    }

    private func fireSelectionHaptic() {
        #if canImport(UIKit) && !os(watchOS)
        let generator = UISelectionFeedbackGenerator()
        generator.selectionChanged()
        #endif
    }

    private func percentString(for ratio: Decimal) -> String {
        var scaled = ratio * Decimal(100)
        var rounded = Decimal()
        NSDecimalRound(&rounded, &scaled, 0, .plain)
        return "\(NSDecimalString(&rounded, nil))%"
    }

    private func sliceColor(for subtype: AccountSubtype) -> Color {
        switch subtype {
        case .food:
            return mode == .dark ? Color(red: 0.96, green: 0.62, blue: 0.04) : Color(red: 0.85, green: 0.47, blue: 0.02)
        case .transport:
            return color(from: palette.semanticTransfer)
        case .bills:
            return color(from: palette.semanticExpense)
        case .shopping:
            return color(from: palette.brandAccent)
        case .health:
            return color(from: palette.semanticIncome)
        case .entertainment:
            return color(from: palette.brandSecondary)
        case .transferFee:
            return color(from: palette.textSecondary)
        default:
            return mode == .dark ? Color(red: 0.58, green: 0.64, blue: 0.72) : Color(red: 0.39, green: 0.45, blue: 0.55)
        }
    }

    private func symbolName(for subtype: AccountSubtype) -> String {
        switch subtype {
        case .food: return "fork.knife"
        case .transport: return "car.fill"
        case .bills: return "doc.text.fill"
        case .shopping: return "bag.fill"
        case .health: return "heart.fill"
        case .entertainment: return "sparkles.tv.fill"
        case .transferFee: return "arrow.left.arrow.right"
        default: return "tag.fill"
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

#if canImport(Accessibility)
private struct DonutChartDescriptorRepresentable: AXChartDescriptorRepresentable {
    let slices: [CategorySlicePoint]

    func makeChartDescriptor() -> AXChartDescriptor {
        let categories = slices.map(\.categoryName)
        let values = slices.map { slice in
            ChartDataTransformer.visualDouble(amountMinor: slice.amountMinor, currency: slice.currency)
        }
        let xAxis = AXCategoricalDataAxisDescriptor(
            title: "Category",
            categoryOrder: categories
        )
        let maxValue = values.max() ?? 1.0
        let yAxis = AXNumericDataAxisDescriptor(
            title: "Expense",
            range: 0...max(maxValue, 1.0),
            gridlinePositions: []
        ) { value in
            "\(Int(value))"
        }
        let dataPoints = zip(slices, values).map { slice, val in
            AXDataPoint(
                x: slice.categoryName,
                y: val,
                label: Money(amountMinor: slice.amountMinor, currency: slice.currency).formattedPlain
            )
        }
        let series = AXDataSeriesDescriptor(name: "Expenses", isContinuous: false, dataPoints: dataPoints)
        return AXChartDescriptor(
            title: "Expense Categories",
            summary: ChartDataTransformer.donutAccessibilitySummary(slices: slices, selectedID: nil),
            xAxis: xAxis,
            yAxis: yAxis,
            additionalAxes: [],
            series: [series]
        )
    }
}
#endif
#endif
