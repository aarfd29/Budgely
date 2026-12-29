#if canImport(SwiftUI) && canImport(WidgetKit)
import SwiftUI
import WidgetKit
import CoreContracts
import BudgelyWidgets

/// Root WidgetKit bundle exposing Budgely's Home Screen and Lock Screen widgets.
///
/// Renders strictly lightweight App Group `WidgetSnapshot` projections with static
/// mood artwork and Lock Screen privacy masking — zero live 3D viewports or heavy queries.
@main
struct BudgelyWidgetBundle: WidgetBundle {
    var body: some Widget {
        BudgelyHomeWidget()
        BudgelyLockScreenWidget()
    }
}

/// Home Screen widget supporting `systemSmall`, `systemMedium`, and `systemLarge`.
struct BudgelyHomeWidget: Widget {
    let kind: String = BudgelyWidgetKinds.homeWidget

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: BudgelyWidgetTimelineProvider()) { entry in
            BudgelyHomeWidgetEntryView(entry: entry)
                .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("Budgely")
        .description("Pantau saldo bersih, pengeluaran hari ini, dan anggaran bulanan Anda.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}

private struct BudgelyHomeWidgetEntryView: View {
    let entry: BudgelyWidgetEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        switch family {
        case .systemSmall:
            BudgelySmallWidgetView(snapshot: entry.snapshot)
        case .systemMedium:
            BudgelyMediumWidgetView(snapshot: entry.snapshot)
        case .systemLarge:
            BudgelyLargeWidgetView(snapshot: entry.snapshot)
        default:
            BudgelySmallWidgetView(snapshot: entry.snapshot)
        }
    }
}

/// Lock Screen accessory widget supporting `accessoryCircular` and `accessoryRectangular`.
struct BudgelyLockScreenWidget: Widget {
    let kind: String = BudgelyWidgetKinds.lockScreenWidget

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: BudgelyWidgetTimelineProvider()) { entry in
            BudgelyLockScreenWidgetEntryView(entry: entry)
                .containerBackground(.clear, for: .widget)
        }
        .configurationDisplayName("Budgely Lock Screen")
        .description("Ringkasan anggaran dan arus kas harian dengan perlindungan privasi.")
        .supportedFamilies([.accessoryCircular, .accessoryRectangular])
    }
}

private struct BudgelyLockScreenWidgetEntryView: View {
    let entry: BudgelyWidgetEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        switch family {
        case .accessoryCircular:
            BudgelyCircularBudgetWidgetView(snapshot: entry.snapshot)
        case .accessoryRectangular:
            BudgelyRectangularCashflowWidgetView(snapshot: entry.snapshot)
        default:
            BudgelyCircularBudgetWidgetView(snapshot: entry.snapshot)
        }
    }
}
#endif
