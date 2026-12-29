#if canImport(SwiftUI)
import SwiftUI
import CoreContracts
import BudgelyLedger
import BudgelyPersistence
import BudgelyCollaboration
import BudgelyDesignSystem

/// Split Bill & Utang-Piutang Hub displaying receivable/payable summary cards,
/// open split groups with settlement actions, quick equal-split creator, and
/// WhatsApp-ready share text preview.
public struct SplitBillCollabHubView: View {
    public let viewModel: SplitBillCollabViewModel
    public let accounts: [AccountDTO]
    public let entries: [PostedJournalEntry]
    public let store: LocalFirstLedgerStore?
    public let locale: BudgelyLocaleMode
    public let onLedgerChanged: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dismiss) private var dismiss
    @State private var splitTitle: String = ""
    @State private var splitTotalText: String = ""
    @State private var createErrorMessage: String?
    @State private var sharePreviewText: String = ""
    @State private var isCreateSheetPresented: Bool = false
    @State private var refreshRevision: Int = 0

    public init(
        viewModel: SplitBillCollabViewModel,
        accounts: [AccountDTO] = [],
        entries: [PostedJournalEntry] = [],
        store: LocalFirstLedgerStore? = nil,
        locale: BudgelyLocaleMode = .idID,
        onLedgerChanged: @escaping () -> Void = {}
    ) {
        self.viewModel = viewModel
        self.accounts = accounts
        self.entries = entries
        self.store = store
        self.locale = locale
        self.onLedgerChanged = onLedgerChanged
    }

    private var colors: BudgelyColors {
        BudgelyColors(colorScheme: colorScheme)
    }

    public var body: some View {
        let _ = refreshRevision
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: CGFloat(BudgelySpacing.lg)) {
                    debtSummaryGrid
                    openGroupsSection
                    contactsSection

                    if !sharePreviewText.isEmpty {
                        sharePreviewCard
                    }

                    if let errorMessage = viewModel.lastErrorMessage {
                        Text(errorMessage)
                            .font(BudgelyTypography.caption)
                            .foregroundStyle(colors.semanticExpense)
                    }
                }
                .padding(CGFloat(BudgelySpacing.lg))
            }
            .background(colors.surfaceCanvas.ignoresSafeArea())
            .navigationTitle(locale == .idID ? "Patungan & Utang" : "Split Bill & Debts")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(locale == .idID ? "Tutup" : "Close") {
                        dismiss()
                    }
                    .budgelyMinTouchTarget()
                }
                if store != nil {
                    ToolbarItem(placement: .primaryAction) {
                        Button {
                            isCreateSheetPresented = true
                        } label: {
                            Image(systemName: "plus")
                        }
                        .budgelyMinTouchTarget()
                        .accessibilityLabel(locale == .idID ? "Buat split bill" : "Create split bill")
                    }
                }
            }
            .sheet(isPresented: $isCreateSheetPresented) {
                quickCreateSplitSheet
            }
            .onAppear {
                viewModel.onStateChanged = {
                    refreshRevision = viewModel.stateVersion
                }
            }
            .task {
                await viewModel.refresh(accounts: accounts, entries: entries)
                sharePreviewText = viewModel.lastShareText
                refreshRevision = viewModel.stateVersion
            }
            .onDisappear {
                viewModel.onStateChanged = nil
            }
        }
    }

    private var debtSummaryGrid: some View {
        HStack(spacing: CGFloat(BudgelySpacing.sm)) {
            summaryCard(
                title: locale == .idID ? "Piutang (Aset)" : "Receivable",
                amountMinor: viewModel.totalReceivableMinor,
                accent: colors.semanticIncome
            )
            summaryCard(
                title: locale == .idID ? "Utang (Kewajiban)" : "Payable",
                amountMinor: viewModel.totalPayableMinor,
                accent: colors.semanticExpense
            )
        }
    }

    private func summaryCard(title: String, amountMinor: Int64, accent: Color) -> some View {
        let money = Money(amountMinor: amountMinor, currency: viewModel.currency)
        return VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(BudgelyTypography.caption.weight(.semibold))
                .foregroundStyle(colors.textSecondary)
            Text(BudgelyMoneyFormatter.format(money, locale: locale))
                .font(BudgelyTypography.cardBalance)
                .foregroundStyle(accent)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .budgelyCardStyle(.standard, padding: CGFloat(BudgelySpacing.md))
    }

    private var openGroupsSection: some View {
        VStack(alignment: .leading, spacing: CGFloat(BudgelySpacing.sm)) {
            Text(locale == .idID ? "Grup Patungan Aktif" : "Open Split Groups")
                .font(BudgelyTypography.headline)
                .foregroundStyle(colors.textPrimary)

            if viewModel.openGroups.isEmpty {
                Text(
                    locale == .idID
                        ? "Tidak ada tagihan patungan yang belum lunas."
                        : "No open split bill groups."
                )
                .font(BudgelyTypography.subheadline)
                .foregroundStyle(colors.textSecondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .budgelyCardStyle(.standard)
            } else {
                ForEach(viewModel.openGroups) { group in
                    groupCard(group)
                }
            }
        }
    }

    private func groupCard(_ group: SplitBillGroupDTO) -> some View {
        VStack(alignment: .leading, spacing: CGFloat(BudgelySpacing.sm)) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(group.title)
                        .font(BudgelyTypography.headline)
                        .foregroundStyle(colors.textPrimary)
                    Text(
                        group.paidByCurrentUser
                            ? (locale == .idID ? "Dibayar Saya • \(group.mode.rawValue)" : "Paid by Me • \(group.mode.rawValue)")
                            : (locale == .idID ? "Dibayar \(group.payerDisplayName)" : "Paid by \(group.payerDisplayName)")
                    )
                    .font(BudgelyTypography.caption)
                    .foregroundStyle(colors.textSecondary)
                }
                Spacer()
                Text(BudgelyMoneyFormatter.format(Money(amountMinor: group.outstandingMinor, currency: group.currency), locale: locale))
                    .font(BudgelyTypography.rowAmount)
                    .foregroundStyle(group.paidByCurrentUser ? colors.semanticIncome : colors.semanticExpense)
            }

            ForEach(group.participants.filter { !$0.isCurrentUser }) { participant in
                HStack {
                    Text(participant.displayName)
                        .font(BudgelyTypography.subheadline)
                        .foregroundStyle(colors.textPrimary)
                    Spacer()
                    Text(
                        participant.isSettled
                            ? (locale == .idID ? "Lunas" : "Settled")
                            : BudgelyMoneyFormatter.format(Money(amountMinor: participant.remainingMinor, currency: group.currency), locale: locale)
                    )
                    .font(BudgelyTypography.pillNumber)
                    .foregroundStyle(participant.isSettled ? colors.semanticIncome : colors.textSecondary)

                    if !participant.isSettled, let store {
                        Button {
                            settleFull(group: group, participant: participant, into: store)
                        } label: {
                            Text(locale == .idID ? "Lunasi" : "Settle")
                                .font(BudgelyTypography.caption.weight(.bold))
                                .foregroundStyle(colors.brandAccentOnPrimary)
                                .padding(.horizontal, CGFloat(BudgelySpacing.sm))
                                .frame(minHeight: CGFloat(BudgelyErgonomics.minTouchTarget))
                                .background(
                                    colors.brandAccent,
                                    in: RoundedRectangle(cornerRadius: CGFloat(BudgelyRadius.pill), style: .continuous)
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            Button {
                sharePreviewText = viewModel.formattedShareText(for: group, locale: locale)
                refreshRevision += 1
            } label: {
                Label(
                    locale == .idID ? "Preview Ringkasan WhatsApp" : "Preview WhatsApp Summary",
                    systemImage: "square.and.arrow.up"
                )
                .font(BudgelyTypography.caption.weight(.semibold))
                .foregroundStyle(colors.brandAccent)
                .frame(maxWidth: .infinity, minHeight: CGFloat(BudgelyErgonomics.minTouchTarget))
                .background(colors.surfaceElevated, in: RoundedRectangle(cornerRadius: CGFloat(BudgelyRadius.pill), style: .continuous))
            }
            .buttonStyle(.plain)
        }
        .budgelyCardStyle(.standard)
    }

    private var contactsSection: some View {
        VStack(alignment: .leading, spacing: CGFloat(BudgelySpacing.sm)) {
            Text(locale == .idID ? "Ringkasan Kontak" : "Contact Balances")
                .font(BudgelyTypography.headline)
                .foregroundStyle(colors.textPrimary)

            if viewModel.contactSummaries.isEmpty {
                Text(locale == .idID ? "Belum ada saldo utang atau piutang aktif." : "No active debt or receivable balances.")
                    .font(BudgelyTypography.caption)
                    .foregroundStyle(colors.textSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .budgelyCardStyle(.standard)
            } else {
                ForEach(viewModel.contactSummaries) { contact in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(contact.displayName)
                                .font(BudgelyTypography.subheadline.weight(.semibold))
                                .foregroundStyle(colors.textPrimary)
                            Text(contact.direction == .receivable ? (locale == .idID ? "Piutang" : "Receivable") : (locale == .idID ? "Utang" : "Payable"))
                                .font(BudgelyTypography.caption)
                                .foregroundStyle(colors.textSecondary)
                        }
                        Spacer()
                        Text(BudgelyMoneyFormatter.format(Money(amountMinor: contact.balanceMinor, currency: contact.currency), locale: locale))
                            .font(BudgelyTypography.rowAmount)
                            .foregroundStyle(contact.direction == .receivable ? colors.semanticIncome : colors.semanticExpense)
                    }
                    .budgelyCardStyle(.standard, padding: CGFloat(BudgelySpacing.md))
                }
            }
        }
    }

    private var sharePreviewCard: some View {
        VStack(alignment: .leading, spacing: CGFloat(BudgelySpacing.xs)) {
            Text(locale == .idID ? "Teks Siap Kirim (WhatsApp)" : "WhatsApp Share Preview")
                .font(BudgelyTypography.caption.weight(.bold))
                .foregroundStyle(colors.textSecondary)
            Text(sharePreviewText)
                .font(BudgelyTypography.caption)
                .foregroundStyle(colors.textPrimary)
                .textSelection(.enabled)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .budgelyCardStyle(.elevated)
    }

    private var quickCreateSplitSheet: some View {
        NavigationStack {
            Form {
                Section(locale == .idID ? "Patungan Sama Rata" : "Equal Split") {
                    TextField(locale == .idID ? "Judul (cth. Makan Malam)" : "Title (e.g. Dinner)", text: $splitTitle)
                    TextField(locale == .idID ? "Total (\(viewModel.currency.code))" : "Total (\(viewModel.currency.code))", text: $splitTotalText)
                }

                if let createErrorMessage {
                    Section {
                        Text(createErrorMessage)
                            .font(BudgelyTypography.caption.weight(.semibold))
                            .foregroundStyle(colors.semanticExpense)
                    }
                }
            }
            .navigationTitle(locale == .idID ? "Buat Split Bill" : "New Split Bill")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(locale == .idID ? "Batal" : "Cancel") {
                        createErrorMessage = nil
                        isCreateSheetPresented = false
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(locale == .idID ? "Simpan" : "Save") {
                        createQuickSplit()
                    }
                }
            }
        }
    }

    private func settleFull(group: SplitBillGroupDTO, participant: SplitParticipantDTO, into store: LocalFirstLedgerStore) {
        guard let settlementAccount = accounts.first(where: { $0.type == .asset && $0.subtype != .receivable && $0.currency == group.currency }),
              let counterparty = accounts.first(where: { $0.id == participant.linkedAccountID }) else {
            return
        }
        Task {
            do {
                _ = try await viewModel.settleShare(
                    groupID: group.id,
                    participantID: participant.id,
                    amountMinor: participant.remainingMinor,
                    settlementAccount: settlementAccount,
                    counterpartyAccount: counterparty,
                    into: store
                )
                sharePreviewText = viewModel.lastShareText
                #if canImport(UIKit)
                BudgelyHaptics.success()
                #endif
                onLedgerChanged()
            } catch {
                #if canImport(UIKit)
                BudgelyHaptics.error()
                #endif
            }
            refreshRevision = viewModel.stateVersion
        }
    }

    private func createQuickSplit() {
        guard let store else {
            createErrorMessage = locale == .idID
                ? "Store ledger belum tersedia."
                : "Ledger store is not available."
            return
        }
        guard let totalMinor = BudgelyMoneyFormatter.parseMinorUnits(from: splitTotalText, currency: viewModel.currency),
              totalMinor > 0 else {
            createErrorMessage = locale == .idID
                ? "Masukkan total tagihan lebih dari nol."
                : "Enter a bill total greater than zero."
            return
        }
        guard let payment = accounts.first(where: { $0.type == .asset && $0.subtype != .receivable && $0.currency == viewModel.currency }) else {
            createErrorMessage = locale == .idID
                ? "Akun pembayaran aset (\(viewModel.currency.code)) belum tersedia."
                : "No \(viewModel.currency.code) asset payment account found."
            return
        }
        guard let expense = accounts.first(where: { $0.type == .expense && $0.currency == viewModel.currency }) else {
            createErrorMessage = locale == .idID
                ? "Kategori pengeluaran (\(viewModel.currency.code)) belum tersedia."
                : "No \(viewModel.currency.code) expense category found."
            return
        }
        guard let receivable = accounts.first(where: { $0.type == .asset && $0.subtype == .receivable && $0.currency == viewModel.currency }) else {
            createErrorMessage = locale == .idID
                ? "Akun piutang teman (\(viewModel.currency.code)) belum tersedia."
                : "No \(viewModel.currency.code) receivable account found for friends."
            return
        }
        createErrorMessage = nil
        let title = splitTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        Task {
            do {
                _ = try await viewModel.createEqualSplitPaidByMe(
                    title: title.isEmpty ? "Split Bill" : title,
                    totalMinor: totalMinor,
                    paymentAccount: payment,
                    myExpenseAccount: expense,
                    friendReceivables: [(name: receivable.name, contactHandle: nil, account: receivable)],
                    into: store
                )
                sharePreviewText = viewModel.lastShareText
                splitTitle = ""
                splitTotalText = ""
                createErrorMessage = nil
                isCreateSheetPresented = false
                onLedgerChanged()
            } catch {
                createErrorMessage = viewModel.lastErrorMessage
                    ?? (locale == .idID ? "Gagal membuat split bill." : "Failed to create split bill.")
                #if canImport(UIKit)
                BudgelyHaptics.error()
                #endif
            }
            refreshRevision = viewModel.stateVersion
        }
    }
}
#endif
