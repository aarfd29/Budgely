#if canImport(SwiftUI)
import SwiftUI
import CoreContracts
import BudgelyPersistence
import BudgelyDesignSystem

/// Tab 2 — Chronological full ledger view with search, multi-facet filter chips,
/// staging review queue banner, and immutable reversal swipe actions.
public struct TransactionsView: View {
    public let viewModel: TransactionsViewModel
    public let accounts: [AccountDTO]
    public let entries: [PostedJournalEntry]
    public let locale: BudgelyLocaleMode
    public let isBalanceHidden: Bool
    public let stagingViewModel: StagingQueueViewModel?
    public let ledgerStore: LocalFirstLedgerStore?
    public let onEntryReversed: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var searchText: String = ""
    @State private var isStagingSheetPresented: Bool = false
    @State private var refreshRevision: Int = 0

    public init(
        viewModel: TransactionsViewModel,
        accounts: [AccountDTO],
        entries: [PostedJournalEntry],
        locale: BudgelyLocaleMode = .idID,
        isBalanceHidden: Bool = false,
        stagingViewModel: StagingQueueViewModel? = nil,
        ledgerStore: LocalFirstLedgerStore? = nil,
        onEntryReversed: @escaping () -> Void = {}
    ) {
        self.viewModel = viewModel
        self.accounts = accounts
        self.entries = entries
        self.locale = locale
        self.isBalanceHidden = isBalanceHidden
        self.stagingViewModel = stagingViewModel
        self.ledgerStore = ledgerStore
        self.onEntryReversed = onEntryReversed
    }

    private var colors: BudgelyColors {
        BudgelyColors(colorScheme: colorScheme)
    }

    private var displayedEntries: [PostedJournalEntry] {
        viewModel.filteredEntries(accounts: accounts, entries: entries)
    }

    public var body: some View {
        let _ = refreshRevision
        NavigationStack {
            List {
                if stagingCountToDisplay > 0 {
                    stagingBannerRow
                }

                filterChipsRow

                if displayedEntries.isEmpty {
                    emptyStateRow
                } else {
                    ForEach(displayedEntries) { entry in
                        transactionRow(for: entry)
                            .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                                if entry.status == .posted && entry.source != .reversal {
                                    Button {
                                        reverse(entry)
                                    } label: {
                                        Label(locale == .idID ? "Reversal" : "Reverse", systemImage: "arrow.uturn.backward")
                                    }
                                    .tint(colors.semanticCaution)
                                }
                            }
                    }
                }
            }
            .budgelyInsetGroupedListStyle()
            .scrollContentBackground(.hidden)
            .background(colors.surfaceCanvas.ignoresSafeArea())
            .navigationTitle(locale == .idID ? "Transaksi" : "Transactions")
            .searchable(
                text: $searchText,
                prompt: locale == .idID
                    ? "Cari catatan, akun, atau kategori"
                    : "Search notes, accounts, or categories"
            )
            .onChange(of: searchText) { _, newValue in
                viewModel.updateSearchQuery(newValue)
                refreshRevision += 1
            }
            .sheet(isPresented: $isStagingSheetPresented) {
                if let stagingViewModel {
                    StagingReviewSheetView(
                        viewModel: stagingViewModel,
                        accounts: accounts,
                        store: ledgerStore,
                        locale: locale,
                        onPosted: {
                            viewModel.stagingCount = stagingViewModel.pendingDrafts.count
                            onEntryReversed()
                            refreshRevision += 1
                        }
                    )
                }
            }
        }
    }

    private var stagingCountToDisplay: Int {
        if let stagingViewModel, !stagingViewModel.pendingDrafts.isEmpty {
            return stagingViewModel.pendingDrafts.count
        }
        return viewModel.stagingCount
    }

    private var stagingBannerRow: some View {
        Button {
            if stagingViewModel != nil {
                isStagingSheetPresented = true
            }
        } label: {
            HStack(spacing: CGFloat(BudgelySpacing.sm)) {
                Image(systemName: "tray.full.fill")
                    .foregroundStyle(colors.semanticCaution)
                Text(
                    locale == .idID
                        ? "\(stagingCountToDisplay) draf auto-capture menunggu review"
                        : "\(stagingCountToDisplay) auto-capture drafts waiting for review"
                )
                .font(BudgelyTypography.subheadline.weight(.semibold))
                .foregroundStyle(colors.textPrimary)
                Spacer()
                if stagingViewModel != nil {
                    Text(locale == .idID ? "Tinjau" : "Review")
                        .font(BudgelyTypography.caption.weight(.bold))
                        .foregroundStyle(colors.brandAccent)
                }
            }
            .frame(minHeight: CGFloat(BudgelyErgonomics.minTouchTarget))
        }
        .buttonStyle(.plain)
    }

    private var filterChipsRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: CGFloat(BudgelySpacing.sm)) {
                filterChip(title: locale == .idID ? "Semua" : "All", source: nil)
                filterChip(title: "Manual", source: .manual)
                filterChip(title: "OCR", source: .ocr)
                filterChip(title: "Shortcuts", source: .shortcut)
                filterChip(title: "Reversal", source: .reversal)
            }
            .padding(.vertical, 4)
        }
        .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 16))
        .listRowBackground(Color.clear)
    }

    private func filterChip(title: String, source: EntrySource?) -> some View {
        let isActive = viewModel.filter.entryType == source
        return Button {
            viewModel.updateEntryTypeFilter(source)
            refreshRevision += 1
        } label: {
            Text(title)
                .font(BudgelyTypography.caption.weight(.semibold))
                .foregroundStyle(isActive ? colors.brandAccentOnPrimary : colors.textPrimary)
                .padding(.horizontal, CGFloat(BudgelySpacing.md))
                .frame(minHeight: CGFloat(BudgelyErgonomics.minTouchTarget))
                .background(isActive ? colors.brandAccent : colors.surfaceCard, in: Capsule())
                .overlay(Capsule().strokeBorder(colors.borderSubtle, lineWidth: isActive ? 0 : 1))
        }
        .buttonStyle(.plain)
    }

    private func transactionRow(for entry: PostedJournalEntry) -> some View {
        let isTransfer = viewModel.isAssetTransfer(entry, accounts: accounts)
        let amountColor = isTransfer
            ? colors.semanticTransfer
            : (entry.status == .reversed ? colors.textSecondary : colors.textPrimary)

        return HStack(spacing: CGFloat(BudgelySpacing.md)) {
            Image(systemName: isTransfer ? "arrow.left.arrow.right.circle.fill" : "doc.text.fill")
                .foregroundStyle(isTransfer ? colors.semanticTransfer : colors.brandSecondary)
                .font(.title3)

            VStack(alignment: .leading, spacing: 2) {
                Text(entry.memo.isEmpty ? entry.source.rawValue.capitalized : entry.memo)
                    .font(BudgelyTypography.body.weight(.medium))
                    .foregroundStyle(colors.textPrimary)
                    .strikethrough(entry.status == .reversed)
                Text(
                    isTransfer
                        ? (locale == .idID ? "Transfer antar akun" : "Account transfer")
                        : (entry.status == .reversed ? "Reversed (Immutable Audit)" : entry.source.rawValue.capitalized)
                )
                .font(BudgelyTypography.caption)
                .foregroundStyle(colors.textSecondary)
            }

            Spacer()

            if let money = viewModel.primaryAmount(for: entry) {
                Text(
                    BudgelyMoneyFormatter.displayString(
                        for: money,
                        locale: locale,
                        isHidden: isBalanceHidden
                    )
                )
                .font(BudgelyTypography.rowAmount)
                .foregroundStyle(amountColor)
            }
        }
        .frame(minHeight: CGFloat(BudgelyErgonomics.minTouchTarget))
    }

    private var emptyStateRow: some View {
        VStack(spacing: CGFloat(BudgelySpacing.sm)) {
            Image(systemName: "magnifyingglass")
                .font(.title2)
                .foregroundStyle(colors.textSecondary)
            Text(
                locale == .idID
                    ? "Tidak ada transaksi yang cocok."
                    : "No matching transactions."
            )
            .font(BudgelyTypography.subheadline)
            .foregroundStyle(colors.textSecondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, CGFloat(BudgelySpacing.xl))
    }

    private func reverse(_ entry: PostedJournalEntry) {
        Task {
            do {
                _ = try await viewModel.reverseEntry(entryID: entry.id)
                #if canImport(UIKit)
                BudgelyHaptics.warning()
                #endif
                refreshRevision += 1
                onEntryReversed()
            } catch {
                #if canImport(UIKit)
                BudgelyHaptics.error()
                #endif
                refreshRevision += 1
            }
        }
    }
}
#endif
