#if canImport(SwiftUI)
import SwiftUI
import CoreContracts
import BudgelyLedger
import BudgelyPersistence
import BudgelyCaptureAI
import BudgelyDesignSystem

/// Staging Review Queue sheet isolating auto-capture drafts from the immutable ledger.
///
/// Highlights `.possibleDuplicate` warnings with `semanticCaution`, displays confidence badges
/// (`confidenceBps` / `isLowConfidence`), shows redacted snippets only, and offers 1-tap
/// Confirm, Batch Post (high-confidence non-duplicate), and Dismiss actions.
public struct StagingReviewSheetView: View {
    public let viewModel: StagingQueueViewModel
    public let accounts: [AccountDTO]
    public let store: LocalFirstLedgerStore?
    public let locale: BudgelyLocaleMode
    public let onPosted: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dismiss) private var dismiss
    @State private var duplicateToConfirm: CapturedTransactionDraft?
    @State private var refreshRevision: Int = 0

    public init(
        viewModel: StagingQueueViewModel,
        accounts: [AccountDTO],
        store: LocalFirstLedgerStore? = nil,
        locale: BudgelyLocaleMode = .idID,
        onPosted: @escaping () -> Void = {}
    ) {
        self.viewModel = viewModel
        self.accounts = accounts
        self.store = store
        self.locale = locale
        self.onPosted = onPosted
    }

    private var colors: BudgelyColors {
        BudgelyColors(colorScheme: colorScheme)
    }

    public var body: some View {
        let _ = refreshRevision
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: CGFloat(BudgelySpacing.md)) {
                    summaryHeader

                    if viewModel.pendingDrafts.isEmpty {
                        emptyStateCard
                    } else {
                        if let store, viewModel.pendingDrafts.contains(where: { $0.status == .pendingReview && !$0.isLowConfidence }) {
                            batchPostButton(store: store)
                        }

                        ForEach(viewModel.pendingDrafts) { draft in
                            draftCard(draft)
                        }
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
            .navigationTitle(locale == .idID ? "Antrean Review" : "Review Queue")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(locale == .idID ? "Tutup" : "Close") {
                        dismiss()
                    }
                    .budgelyMinTouchTarget()
                }
            }
            .onAppear {
                viewModel.onStateChanged = {
                    refreshRevision = viewModel.stateVersion
                }
            }
            .task {
                await viewModel.refresh()
                refreshRevision = viewModel.stateVersion
            }
            .onDisappear {
                viewModel.onStateChanged = nil
            }
            .alert(
                locale == .idID
                    ? "Kemungkinan Duplikat — Tetap Posting?"
                    : "Possible Duplicate — Post Anyway?",
                isPresented: Binding(
                    get: { duplicateToConfirm != nil },
                    set: { isPresented in
                        if !isPresented {
                            duplicateToConfirm = nil
                        }
                    }
                ),
                presenting: duplicateToConfirm
            ) { draft in
                Button(locale == .idID ? "Batal" : "Cancel", role: .cancel) {
                    duplicateToConfirm = nil
                }
                Button(locale == .idID ? "Tetap Posting" : "Post Anyway") {
                    if let store {
                        confirmSingle(draft, into: store)
                    }
                    duplicateToConfirm = nil
                }
            } message: { draft in
                let moneyText = BudgelyMoneyFormatter.format(
                    Money(amountMinor: draft.amountMinor, currency: draft.currency),
                    locale: locale
                )
                Text(
                    locale == .idID
                        ? "\(draft.merchant) sebesar \(moneyText) mirip dengan transaksi lain (±5 menit / fingerprint cocok)."
                        : "\(draft.merchant) for \(moneyText) matches another transaction (±5 min / matching fingerprint)."
                )
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    private var summaryHeader: some View {
        HStack(spacing: CGFloat(BudgelySpacing.sm)) {
            statusPill(
                title: locale == .idID
                    ? "\(viewModel.pendingDrafts.count) menunggu"
                    : "\(viewModel.pendingDrafts.count) pending",
                tint: colors.brandAccent
            )
            if viewModel.duplicateCount > 0 {
                statusPill(
                    title: locale == .idID
                        ? "\(viewModel.duplicateCount) duplikat"
                        : "\(viewModel.duplicateCount) duplicates",
                    tint: colors.semanticCaution
                )
            }
            if viewModel.lowConfidenceCount > 0 {
                statusPill(
                    title: locale == .idID
                        ? "\(viewModel.lowConfidenceCount) cek ulang"
                        : "\(viewModel.lowConfidenceCount) low conf.",
                    tint: colors.semanticExpense
                )
            }
            Spacer(minLength: 0)
        }
    }

    private func statusPill(title: String, tint: Color) -> some View {
        Text(title)
            .font(BudgelyTypography.caption.weight(.semibold))
            .foregroundStyle(tint)
            .padding(.horizontal, CGFloat(BudgelySpacing.sm))
            .padding(.vertical, 4)
            .background(tint.opacity(0.14), in: Capsule())
    }

    private func batchPostButton(store: LocalFirstLedgerStore) -> some View {
        Button {
            Task {
                _ = await viewModel.confirmAllHighConfidence(accounts: accounts, into: store)
                #if canImport(UIKit)
                BudgelyHaptics.success()
                #endif
                onPosted()
                refreshRevision = viewModel.stateVersion
            }
        } label: {
            Label(
                locale == .idID
                    ? "Post Semua Keyakinan Tinggi"
                    : "Batch Post High Confidence",
                systemImage: "checkmark.circle.fill"
            )
            .font(BudgelyTypography.subheadline.weight(.bold))
            .foregroundStyle(colors.brandAccentOnPrimary)
            .frame(maxWidth: .infinity, minHeight: CGFloat(BudgelyErgonomics.minTouchTarget))
            .background(
                colors.brandAccent,
                in: RoundedRectangle(cornerRadius: CGFloat(BudgelyRadius.card), style: .continuous)
            )
        }
        .buttonStyle(.plain)
        .disabled(viewModel.isProcessing)
    }

    private func draftCard(_ draft: CapturedTransactionDraft) -> some View {
        let isDuplicate = draft.status == .possibleDuplicate
        let confidencePercent = draft.confidenceBps / 100
        let amountMoney = Money(amountMinor: draft.amountMinor, currency: draft.currency)

        return VStack(alignment: .leading, spacing: CGFloat(BudgelySpacing.sm)) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(draft.merchant.isEmpty ? draft.channel.rawValue : draft.merchant)
                        .font(BudgelyTypography.headline)
                        .foregroundStyle(colors.textPrimary)
                    Text("\(draft.channel.rawValue) • \(confidencePercent)%")
                        .font(BudgelyTypography.caption.weight(.medium))
                        .foregroundStyle(draft.isLowConfidence ? colors.semanticCaution : colors.textSecondary)
                }
                Spacer()
                Text(BudgelyMoneyFormatter.format(amountMoney, locale: locale))
                    .font(BudgelyTypography.rowAmount)
                    .foregroundStyle(
                        draft.intentKind == .transfer
                            ? colors.semanticTransfer
                            : (draft.intentKind == .income ? colors.semanticIncome : colors.textPrimary)
                    )
            }

            if isDuplicate {
                HStack(spacing: CGFloat(BudgelySpacing.xs)) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(colors.semanticCaution)
                    Text(
                        locale == .idID
                            ? "Kemungkinan duplikat (±5 menit / fingerprint cocok)"
                            : "Possible duplicate (±5 min / matching fingerprint)"
                    )
                    .font(BudgelyTypography.caption.weight(.semibold))
                    .foregroundStyle(colors.semanticCaution)
                }
            }

            if !draft.redactedSnippet.isEmpty {
                Text(draft.redactedSnippet)
                    .font(BudgelyTypography.caption)
                    .foregroundStyle(colors.textSecondary)
                    .lineLimit(2)
            }

            overridePickers(for: draft)

            HStack(spacing: CGFloat(BudgelySpacing.sm)) {
                if let store {
                    Button {
                        if isDuplicate {
                            duplicateToConfirm = draft
                        } else {
                            confirmSingle(draft, into: store)
                        }
                    } label: {
                        Text(locale == .idID ? "Konfirmasi" : "Confirm")
                            .font(BudgelyTypography.caption.weight(.bold))
                            .foregroundStyle(colors.brandAccentOnPrimary)
                            .frame(maxWidth: .infinity, minHeight: CGFloat(BudgelyErgonomics.minTouchTarget))
                            .background(
                                colors.brandAccent,
                                in: RoundedRectangle(cornerRadius: CGFloat(BudgelyRadius.pill), style: .continuous)
                            )
                    }
                    .buttonStyle(.plain)
                    .disabled(viewModel.isProcessing)
                }

                Button {
                    Task {
                        try? await viewModel.dismissDraft(id: draft.id)
                        refreshRevision = viewModel.stateVersion
                    }
                } label: {
                    Text(locale == .idID ? "Abaikan" : "Dismiss")
                        .font(BudgelyTypography.caption.weight(.semibold))
                        .foregroundStyle(colors.textPrimary)
                        .frame(maxWidth: .infinity, minHeight: CGFloat(BudgelyErgonomics.minTouchTarget))
                        .background(
                            colors.surfaceElevated,
                            in: RoundedRectangle(cornerRadius: CGFloat(BudgelyRadius.pill), style: .continuous)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: CGFloat(BudgelyRadius.pill), style: .continuous)
                                .strokeBorder(colors.borderSubtle, lineWidth: 1)
                        )
                }
                .buttonStyle(.plain)
                .disabled(viewModel.isProcessing)
            }
        }
        .budgelyCardStyle(.standard)
        .overlay(
            RoundedRectangle(cornerRadius: CGFloat(BudgelyErgonomics.cardRadius), style: .continuous)
                .strokeBorder(isDuplicate ? colors.semanticCaution : Color.clear, lineWidth: 1.5)
        )
    }

    private var emptyStateCard: some View {
        VStack(spacing: CGFloat(BudgelySpacing.sm)) {
            Image(systemName: "checkmark.seal.fill")
                .font(.title)
                .foregroundStyle(colors.semanticIncome)
            Text(
                locale == .idID
                    ? "Semua draf auto-capture sudah ditinjau."
                    : "All auto-capture drafts have been reviewed."
            )
            .font(BudgelyTypography.subheadline)
            .foregroundStyle(colors.textSecondary)
            .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .budgelyCardStyle(.standard)
    }

    private func overridePickers(for draft: CapturedTransactionDraft) -> some View {
        let active = accounts.filter { !$0.isArchived && $0.currency == draft.currency }
        let assetAccounts = active.filter { $0.type == .asset || (draft.intentKind == .expense && $0.type == .liability) }
        let transferAssets = active.filter { $0.type == .asset }
        let categoryAccounts = active.filter {
            draft.intentKind == .income ? $0.type == .income : $0.type == .expense
        }
        let defaults = viewModel.effectiveAccounts(for: draft, in: accounts)

        return VStack(spacing: CGFloat(BudgelySpacing.xs)) {
            if draft.intentKind == .expense || draft.intentKind == .transfer {
                compactPickerRow(
                    title: locale == .idID ? "Dari Akun" : "From",
                    options: draft.intentKind == .transfer ? transferAssets : assetAccounts,
                    selection: Binding(
                        get: { viewModel.overrideSourceAccountID[draft.id] ?? defaults.sourceAccount?.id },
                        set: { viewModel.setOverrideSourceAccountID($0, for: draft.id) }
                    )
                )
            }

            if draft.intentKind == .income || draft.intentKind == .transfer {
                compactPickerRow(
                    title: locale == .idID ? "Ke Akun" : "To",
                    options: transferAssets,
                    selection: Binding(
                        get: { viewModel.overrideDestinationAccountID[draft.id] ?? defaults.destinationAccount?.id },
                        set: { viewModel.setOverrideDestinationAccountID($0, for: draft.id) }
                    )
                )
            }

            if draft.intentKind != .transfer {
                compactPickerRow(
                    title: locale == .idID ? "Kategori" : "Category",
                    options: categoryAccounts,
                    selection: Binding(
                        get: { viewModel.overrideCategoryAccountID[draft.id] ?? defaults.categoryAccount?.id },
                        set: { viewModel.setOverrideCategoryAccountID($0, for: draft.id) }
                    )
                )
            }
        }
    }

    private func compactPickerRow(
        title: String,
        options: [AccountDTO],
        selection: Binding<UUID?>
    ) -> some View {
        HStack {
            Text(title)
                .font(BudgelyTypography.caption.weight(.semibold))
                .foregroundStyle(colors.textSecondary)
            Spacer()
            if !options.isEmpty {
                Picker(title, selection: selection) {
                    Text(locale == .idID ? "Pilih..." : "Select...")
                        .tag(Optional<UUID>.none)
                    ForEach(options) { account in
                        Text(account.name).tag(Optional(account.id))
                    }
                }
                .labelsHidden()
                .frame(minHeight: CGFloat(BudgelyErgonomics.minTouchTarget))
            }
        }
    }

    private func confirmSingle(_ draft: CapturedTransactionDraft, into store: LocalFirstLedgerStore) {
        let resolution = viewModel.effectiveAccounts(for: draft, in: accounts)
        Task {
            do {
                try await viewModel.confirmDraft(
                    id: draft.id,
                    sourceAccount: resolution.sourceAccount,
                    destinationAccount: resolution.destinationAccount,
                    categoryAccount: resolution.categoryAccount,
                    feeExpenseAccount: resolution.feeExpenseAccount,
                    adminFeeMinor: resolution.adminFeeMinor,
                    accounts: accounts,
                    into: store
                )
                #if canImport(UIKit)
                BudgelyHaptics.success()
                #endif
                onPosted()
            } catch {
                #if canImport(UIKit)
                BudgelyHaptics.error()
                #endif
            }
            refreshRevision = viewModel.stateVersion
        }
    }
}
#endif
