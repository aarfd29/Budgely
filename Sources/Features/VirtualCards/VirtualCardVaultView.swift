#if canImport(SwiftUI)
import SwiftUI
import CoreContracts
import BudgelyLedger
import BudgelyDesignSystem
import BudgelyMotion3D
import BudgelyComponents

#if canImport(UIKit)
import UIKit
#endif

/// Virtual Card Vault (`Kartu Virtual`) SwiftUI view with concept-parity layout:
/// - Overlapping Apple Wallet 3D card stack (tapping any peeking card selects it)
/// - `Face ID Verified` / `Detail Terkunci` status card with live circular countdown ring & `Tanpa CVV` badge
/// - `Limit Digunakan` card with monospaced readout + `BudgelyProgressBarView`
/// - Docked bottom 3-action bar (`Salin Nomor`, `Bekukan`, `Atur Limit`)
/// - Add-card sheet strictly filtering `.asset`/`.liability` accounts with zero CVV input
public struct VirtualCardVaultView: View {
    public let viewModel: VirtualCardVaultViewModel
    public let linkedAccounts: [AccountDTO]
    public let entries: [PostedJournalEntry]
    public let locale: BudgelyLocaleMode
    public let dataRevision: Int

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dismiss) private var dismiss
    @State private var isAddSheetPresented: Bool = false
    @State private var selectedLinkedAccountID: UUID?
    @State private var newCardName: String = ""
    @State private var newIssuerName: String = ""
    @State private var newCardholderName: String = ""
    @State private var newLast4: String = ""
    @State private var newExpiryMonth: String = "08"
    @State private var newExpiryYear: String = "2029"
    @State private var newFullNumber: String = ""
    @State private var newVANumber: String = ""
    @State private var addCardErrorMessage: String?
    @State private var toastMessage: String?
    @State private var refreshRevision: Int = 0

    public init(
        viewModel: VirtualCardVaultViewModel,
        linkedAccounts: [AccountDTO] = [],
        entries: [PostedJournalEntry] = [],
        locale: BudgelyLocaleMode = .idID,
        dataRevision: Int = 0
    ) {
        self.viewModel = viewModel
        self.linkedAccounts = linkedAccounts
        self.entries = entries
        self.locale = locale
        self.dataRevision = dataRevision
    }

    private var mode: BudgelyColorSchemeMode {
        colorScheme == .dark ? BudgelyColorSchemeMode.dark : BudgelyColorSchemeMode.light
    }

    private var isDark: Bool {
        mode == BudgelyColorSchemeMode.dark
    }

    private var colors: BudgelyColors {
        BudgelyColors(colorScheme: colorScheme)
    }

    private var eligibleLinkedAccounts: [AccountDTO] {
        linkedAccounts.filter { !$0.isArchived && ($0.type == .asset || $0.type == .liability) }
    }

    public var body: some View {
        let _ = (refreshRevision, dataRevision)
        NavigationStack {
            VStack(spacing: 0) {
                ScrollView(showsIndicators: false) {
                    VStack(alignment: .leading, spacing: CGFloat(BudgelySpacing.lg)) {
                        if let selected = viewModel.selectedCard {
                            walletCardStack(activeCard: selected)
                            revealStatusCard(for: selected)
                            creditLimitCard(for: selected)
                        } else {
                            emptyVaultCard
                        }

                        if let toastMessage {
                            Text(toastMessage)
                                .font(BudgelyTypography.caption.weight(.semibold))
                                .foregroundStyle(colors.semanticIncome)
                                .frame(maxWidth: .infinity, alignment: .center)
                        }

                        if let errorMessage = viewModel.lastErrorMessage {
                            Text(errorMessage)
                                .font(BudgelyTypography.caption)
                                .foregroundStyle(colors.semanticExpense)
                        }
                    }
                    .padding(.horizontal, CGFloat(BudgelySpacing.lg))
                    .padding(.top, CGFloat(BudgelySpacing.sm))
                    .padding(.bottom, CGFloat(BudgelySpacing.lg))
                }

                if let selected = viewModel.selectedCard {
                    bottomActionBar(for: selected)
                }
            }
            .background(colors.surfaceCanvas.ignoresSafeArea())
            .navigationTitle(locale == .idID ? "Kartu Virtual" : "Virtual Cards")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(locale == .idID ? "Tutup" : "Close") {
                        dismiss()
                    }
                    .budgelyMinTouchTarget()
                }
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        if selectedLinkedAccountID == nil {
                            selectedLinkedAccountID = eligibleLinkedAccounts.first?.id
                        }
                        addCardErrorMessage = nil
                        isAddSheetPresented = true
                    } label: {
                        Image(systemName: "plus")
                    }
                    .budgelyMinTouchTarget()
                    .accessibilityLabel(locale == .idID ? "Tambah kartu virtual" : "Add virtual card")
                }
            }
            .sheet(isPresented: $isAddSheetPresented) {
                addCardSheet
            }
            .onAppear {
                viewModel.onRevealStateChanged = {
                    refreshRevision = viewModel.stateVersion
                }
                selectedLinkedAccountID = eligibleLinkedAccounts.first?.id
                refreshRevision = viewModel.stateVersion
            }
            .task {
                await viewModel.loadCards()
                refreshRevision = viewModel.stateVersion
            }
            .task(id: viewModel.activeRevealCardID) {
                guard viewModel.activeRevealCardID != nil else { return }
                while !Task.isCancelled && viewModel.activeRevealCardID != nil {
                    do {
                        try await Task.sleep(for: .seconds(1))
                    } catch {
                        break
                    }
                    guard !Task.isCancelled else { break }
                    await viewModel.tickCountdown()
                    refreshRevision = viewModel.stateVersion
                }
            }
            .onDisappear {
                viewModel.onRevealStateChanged = nil
                Task {
                    await viewModel.hideAllRevealed()
                }
            }
        }
    }

    // MARK: - Overlapping Apple Wallet Card Stack

    private func walletCardStack(activeCard: VirtualCardMetadataDTO) -> some View {
        let inactiveCards = viewModel.cards.filter { $0.id != activeCard.id }
        let peekHeight: CGFloat = 46
        let stackTopOffset = CGFloat(inactiveCards.count) * peekHeight

        return ZStack(alignment: .top) {
            ForEach(Array(inactiveCards.enumerated()), id: \.element.id) { index, card in
                Button {
                    withAnimation(.spring(response: 0.36, dampingFraction: 0.80)) {
                        viewModel.selectCard(card.id)
                    }
                    #if canImport(UIKit)
                    BudgelyHaptics.numpadTap()
                    #endif
                    refreshRevision = viewModel.stateVersion
                } label: {
                    peekingCardHeader(card)
                }
                .buttonStyle(.plain)
                .offset(y: CGFloat(index) * peekHeight)
                .zIndex(Double(index))
                .accessibilityLabel("\(card.displayName) \(card.issuerName) •••• \(card.last4)")
            }

            VirtualCard3DView(
                card: activeCard,
                flipState: Binding(
                    get: { viewModel.flipState(for: activeCard.id) },
                    set: { viewModel.flipStates[activeCard.id] = $0 }
                ),
                mode: mode,
                revealedFullNumber: viewModel.activeRevealCardID == activeCard.id ? viewModel.activeRevealText : nil,
                revealedVirtualAccountNumber: viewModel.activeRevealCardID == activeCard.id ? viewModel.activeRevealVA : nil,
                onFlipRequested: {
                    viewModel.toggleFlip(for: activeCard.id)
                    refreshRevision = viewModel.stateVersion
                }
            )
            .offset(y: stackTopOffset)
            .zIndex(Double(inactiveCards.count + 1))
        }
        .frame(height: 214 + stackTopOffset, alignment: .top)
    }

    private func peekingCardHeader(_ card: VirtualCardMetadataDTO) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(card.displayName)
                    .font(BudgelyTypography.subheadline.weight(.bold))
                    .foregroundStyle(.white)
                Text(card.issuerName)
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(.white.opacity(0.78))
            }
            Spacer()
            Text("•••• \(card.last4)")
                .font(.caption.weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(.white.opacity(0.92))
        }
        .padding(.horizontal, 18)
        .padding(.top, 12)
        .frame(height: 112, alignment: .top)
        .frame(maxWidth: .infinity)
        .background(peekingCardGradient(for: card.themeStyle))
        .clipShape(.rect(cornerRadius: 20, style: .continuous))
        .shadow(color: Color.black.opacity(isDark ? 0.42 : 0.16), radius: 10, x: 0, y: 4)
    }

    private func peekingCardGradient(for style: CardThemeStyle) -> LinearGradient {
        let pair: [Color]
        switch style {
        case .midnightIndigo:
            pair = [Color(budgelyHex: 0x312E81), Color(budgelyHex: 0x4F46E5)]
        case .oceanBlue:
            pair = [Color(budgelyHex: 0x0369A1), Color(budgelyHex: 0x00A3E0)]
        case .emeraldClay:
            pair = [Color(budgelyHex: 0x047857), Color(budgelyHex: 0x16A34A)]
        case .obsidianGold:
            pair = [Color(budgelyHex: 0x1C1C1E), Color(budgelyHex: 0x78500A)]
        case .crimsonMetal:
            pair = [Color(budgelyHex: 0x7F1D1D), Color(budgelyHex: 0xDC2626)]
        case .frostedGlass:
            pair = [Color(budgelyHex: 0x334155), Color(budgelyHex: 0x64748B)]
        }
        return LinearGradient(colors: pair, startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    // MARK: - Face ID Verified / Countdown Ring Status Card

    private func revealStatusCard(for card: VirtualCardMetadataDTO) -> some View {
        let isRevealed = viewModel.activeRevealCardID == card.id && viewModel.activeRevealText != nil
        let flip = viewModel.flipState(for: card.id)
        let remaining = max(0, flip.remainingRevealSeconds)
        let ringColor: Color = isRevealed ? colors.semanticIncome : colors.brandAccent

        return HStack(spacing: CGFloat(BudgelySpacing.md)) {
            ZStack {
                Circle()
                    .stroke(ringColor.opacity(0.20), lineWidth: 4)
                Circle()
                    .trim(from: 0, to: isRevealed ? CGFloat(flip.countdownFractionVisual) : 1.0)
                    .stroke(ringColor, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                if isRevealed {
                    Text("\(remaining)s")
                        .font(.caption.weight(.bold))
                        .monospacedDigit()
                        .foregroundStyle(ringColor)
                } else {
                    Image(systemName: "faceid")
                        .font(.body.weight(.semibold))
                        .foregroundStyle(ringColor)
                }
            }
            .frame(width: 46, height: 46)

            VStack(alignment: .leading, spacing: 4) {
                Text(
                    isRevealed
                        ? (locale == .idID ? "Face ID Verified" : "Face ID Verified")
                        : (locale == .idID ? "Detail Terkunci" : "Details Masked")
                )
                .font(BudgelyTypography.subheadline.weight(.bold))
                .foregroundStyle(colors.textPrimary)

                HStack(spacing: 6) {
                    Label(locale == .idID ? "Tanpa CVV" : "No CVV", systemImage: "lock.shield.fill")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(colors.semanticIncome)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(colors.semanticIncome.opacity(0.14), in: Capsule())

                    Text(isRevealed ? (locale == .idID ? "Auto-hide \(remaining)d" : "Auto-hide \(remaining)s") : "Keychain Lokal")
                        .font(.caption2)
                        .foregroundStyle(colors.textSecondary)
                }
            }

            Spacer(minLength: 4)

            Button {
                toggleReveal(for: card, isCurrentlyRevealed: isRevealed)
            } label: {
                Image(systemName: isRevealed ? "eye.slash.fill" : "faceid")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(colors.brandAccentOnPrimary)
                    .frame(width: 44, height: 44)
                    .background(colors.brandAccent, in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(
                isRevealed
                    ? (locale == .idID ? "Sembunyikan detail kartu" : "Hide card details")
                    : (locale == .idID ? "Tampilkan detail kartu dengan Face ID" : "Reveal card details with Face ID")
            )
        }
        .budgelyCardStyle(.standard, padding: CGFloat(BudgelySpacing.md))
    }

    // MARK: - Credit Limit Card

    @ViewBuilder
    private func creditLimitCard(for card: VirtualCardMetadataDTO) -> some View {
        let usedMinor = linkedBalanceMinor(for: card)
        let limitMinor = card.creditLimitMinor ?? 0

        if limitMinor > 0, let utilization = viewModel.creditUtilization(card: card, currentBalanceMinor: usedMinor) {
            let currency = linkedAccounts.first(where: { $0.id == card.linkedAccountID })?.currency ?? .idr
            let usedText = BudgelyMoneyFormatter.format(amountMinor: usedMinor, currency: currency, locale: locale)
            let limitText = BudgelyMoneyFormatter.format(amountMinor: limitMinor, currency: currency, locale: locale)

            VStack(alignment: .leading, spacing: CGFloat(BudgelySpacing.sm)) {
                HStack {
                    Text(locale == .idID ? "Limit Digunakan" : "Credit Limit Used")
                        .font(BudgelyTypography.subheadline.weight(.semibold))
                        .foregroundStyle(colors.textPrimary)
                    Spacer()
                    Text("\(usedText) / \(limitText)")
                        .font(BudgelyTypography.caption.weight(.bold))
                        .monospacedDigit()
                        .foregroundStyle(colors.textSecondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                }

                BudgelyProgressBarView(
                    ratio: utilization,
                    mode: mode,
                    label: locale == .idID ? "Utilisasi limit kredit" : "Credit utilization"
                )
            }
            .budgelyCardStyle(.standard, padding: CGFloat(BudgelySpacing.md))
        }
    }

    // MARK: - Bottom 3-Action Bar

    private func bottomActionBar(for card: VirtualCardMetadataDTO) -> some View {
        HStack(spacing: CGFloat(BudgelySpacing.sm)) {
            dockActionButton(
                title: locale == .idID ? "Salin Nomor" : "Copy No.",
                systemImage: "doc.on.doc",
                action: { copyCardNumber(for: card) }
            )
            dockActionButton(
                title: card.isFrozen ? (locale == .idID ? "Aktifkan" : "Unfreeze") : (locale == .idID ? "Bekukan" : "Freeze"),
                systemImage: card.isFrozen ? "flame.fill" : "snowflake",
                action: {
                    Task {
                        try? await viewModel.toggleFreeze(cardID: card.id)
                        refreshRevision = viewModel.stateVersion
                    }
                }
            )
            dockActionButton(
                title: locale == .idID ? "Atur Limit" : "Set Limit",
                systemImage: "slider.horizontal.3",
                action: {
                    selectedLinkedAccountID = card.linkedAccountID
                    isAddSheetPresented = true
                }
            )
        }
        .padding(.horizontal, CGFloat(BudgelySpacing.lg))
        .padding(.vertical, CGFloat(BudgelySpacing.md))
        .background(colors.surfaceCard)
        .overlay(alignment: .top) {
            Rectangle().fill(colors.borderSubtle).frame(height: 0.5)
        }
    }

    private func dockActionButton(title: String, systemImage: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: systemImage)
                    .font(.body.weight(.semibold))
                Text(title)
                    .font(BudgelyTypography.caption.weight(.semibold))
            }
            .foregroundStyle(colors.textPrimary)
            .frame(maxWidth: .infinity, minHeight: 52)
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
    }

    private var emptyVaultCard: some View {
        Text(locale == .idID ? "Belum ada kartu virtual yang ditambahkan." : "No virtual cards added yet.")
            .font(BudgelyTypography.subheadline)
            .foregroundStyle(colors.textSecondary)
            .frame(maxWidth: .infinity)
            .budgelyCardStyle(.standard)
    }

    private func toggleReveal(for card: VirtualCardMetadataDTO, isCurrentlyRevealed: Bool) {
        Task {
            if isCurrentlyRevealed {
                await viewModel.hideAllRevealed()
            } else {
                do {
                    _ = try await viewModel.requestReveal(cardID: card.id)
                    #if canImport(UIKit)
                    BudgelyHaptics.success()
                    #endif
                } catch {
                    #if canImport(UIKit)
                    BudgelyHaptics.error()
                    #endif
                }
            }
            refreshRevision = viewModel.stateVersion
        }
    }

    private func copyCardNumber(for card: VirtualCardMetadataDTO) {
        let value = (viewModel.activeRevealCardID == card.id ? viewModel.activeRevealText : nil) ?? card.maskedNumber
        #if canImport(UIKit)
        UIPasteboard.general.string = value
        BudgelyHaptics.success()
        #endif
        toastMessage = viewModel.activeRevealCardID == card.id
            ? (locale == .idID ? "Nomor kartu disalin (sementara)" : "Card number copied")
            : (locale == .idID ? "Nomor tersamar disalin — verifikasi Face ID untuk penuh" : "Masked number copied — use Face ID for full")
    }

    private func linkedBalanceMinor(for card: VirtualCardMetadataDTO) -> Int64 {
        guard let account = linkedAccounts.first(where: { $0.id == card.linkedAccountID }) else {
            return 0
        }
        let balance = (try? AccountBalanceCalculator.balance(for: account, entries: entries))
        return max(0, balance?.amountMinor ?? 0)
    }

    private var addCardSheet: some View {
        NavigationStack {
            Form {
                Section(locale == .idID ? "Akun Terhubung" : "Linked Account") {
                    if eligibleLinkedAccounts.isEmpty {
                        Text(
                            locale == .idID
                                ? "Tambahkan akun aset atau liabilitas terlebih dahulu."
                                : "Add an asset or liability account first."
                        )
                        .font(BudgelyTypography.caption)
                        .foregroundStyle(colors.textSecondary)
                    } else {
                        Picker(
                            locale == .idID ? "Akun" : "Account",
                            selection: $selectedLinkedAccountID
                        ) {
                            Text(locale == .idID ? "Pilih akun..." : "Select account...")
                                .tag(Optional<UUID>.none)
                            ForEach(eligibleLinkedAccounts) { account in
                                Text("\(account.name) (\(account.type.rawValue.capitalized))")
                                    .tag(Optional(account.id))
                            }
                        }
                    }
                }

                Section(locale == .idID ? "Metadata Aman" : "Masked Metadata") {
                    TextField(locale == .idID ? "Nama kartu" : "Card name", text: $newCardName)
                    TextField(locale == .idID ? "Penerbit / Bank" : "Issuer / Bank", text: $newIssuerName)
                    TextField(locale == .idID ? "Nama pemegang kartu" : "Cardholder name", text: $newCardholderName)
                    TextField(locale == .idID ? "4 digit terakhir" : "Last 4 digits", text: $newLast4)
                        .autocorrectionDisabled()
                    HStack {
                        TextField("MM", text: $newExpiryMonth)
                        TextField("YYYY", text: $newExpiryYear)
                    }
                }

                Section(locale == .idID ? "Keychain Lokal (Opsional, Tanpa CVV)" : "Device Keychain (Optional, No CVV)") {
                    sensitiveField(
                        placeholder: locale == .idID ? "Nomor kartu penuh (opsional)" : "Full number (optional)",
                        text: $newFullNumber
                    )
                    sensitiveField(
                        placeholder: locale == .idID ? "Nomor Virtual Account (opsional)" : "Virtual Account number (optional)",
                        text: $newVANumber
                    )
                }

                if let addCardErrorMessage {
                    Section {
                        Text(addCardErrorMessage)
                            .font(BudgelyTypography.caption)
                            .foregroundStyle(colors.semanticExpense)
                    }
                }
            }
            .navigationTitle(locale == .idID ? "Tambah Kartu" : "Add Card")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(locale == .idID ? "Batal" : "Cancel") {
                        isAddSheetPresented = false
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(locale == .idID ? "Simpan" : "Save") {
                        saveNewCard()
                    }
                    .disabled(selectedLinkedAccountID == nil)
                }
            }
        }
    }

    @ViewBuilder
    private func sensitiveField(placeholder: String, text: Binding<String>) -> some View {
        #if os(iOS)
        TextField(placeholder, text: text)
            .autocorrectionDisabled()
            .textInputAutocapitalization(.never)
        #else
        TextField(placeholder, text: text)
            .autocorrectionDisabled()
        #endif
    }

    private func saveNewCard() {
        guard let linkedID = selectedLinkedAccountID else {
            addCardErrorMessage = locale == .idID
                ? "Pilih akun aset atau liabilitas terlebih dahulu."
                : "Please select an asset or liability account."
            return
        }
        let month = Int(newExpiryMonth) ?? 0
        let year = Int(newExpiryYear) ?? 0
        addCardErrorMessage = nil

        Task {
            do {
                _ = try await viewModel.addCard(
                    linkedAccountID: linkedID,
                    displayName: newCardName,
                    issuerName: newIssuerName,
                    cardholderName: newCardholderName.isEmpty ? "Budgely User" : newCardholderName,
                    cardKind: .virtual,
                    network: .visa,
                    last4: newLast4,
                    expiryMonth: month,
                    expiryYear: year,
                    fullNumberDigits: newFullNumber.isEmpty ? nil : newFullNumber,
                    virtualAccountNumber: newVANumber.isEmpty ? nil : newVANumber
                )
                isAddSheetPresented = false
                newCardName = ""
                newIssuerName = ""
                newCardholderName = ""
                newLast4 = ""
                newFullNumber = ""
                newVANumber = ""
                refreshRevision = viewModel.stateVersion
            } catch {
                addCardErrorMessage = viewModel.lastErrorMessage
                refreshRevision = viewModel.stateVersion
            }
        }
    }
}
#endif
