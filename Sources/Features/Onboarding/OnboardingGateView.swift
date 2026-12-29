#if canImport(SwiftUI)
import SwiftUI
import CoreContracts
import BudgelyDesignSystem
import BudgelyMotion3D

/// Root / Gate SwiftUI view combining 3-step Onboarding and the Biometric Lock screen.
public struct OnboardingGateView: View {
    public let viewModel: OnboardingViewModel
    public let leaseManager: BudiViewportLeaseManager
    public let locale: BudgelyLocaleMode
    public let onUnlocked: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @State private var displayNameInput: String = ""
    @State private var openingCashText: String = ""
    @State private var openingBankText: String = ""
    @State private var refreshRevision: Int = 0

    public init(
        viewModel: OnboardingViewModel,
        leaseManager: BudiViewportLeaseManager,
        locale: BudgelyLocaleMode = .idID,
        onUnlocked: @escaping () -> Void
    ) {
        self.viewModel = viewModel
        self.leaseManager = leaseManager
        self.locale = locale
        self.onUnlocked = onUnlocked
    }

    private var mode: BudgelyColorSchemeMode {
        colorScheme == .dark ? .dark : .light
    }

    private var colors: BudgelyColors {
        BudgelyColors(colorScheme: colorScheme)
    }

    public var body: some View {
        let _ = refreshRevision
        ZStack {
            colors.surfaceCanvas.ignoresSafeArea()

            VStack(spacing: CGFloat(BudgelySpacing.xl)) {
                modePicker

                Spacer(minLength: CGFloat(BudgelySpacing.sm))

                BudiMascotViewportView(
                    state: viewModel.currentMascotState,
                    mode: mode,
                    ownerID: "onboarding_gate",
                    leaseManager: leaseManager,
                    locale: locale
                )

                if viewModel.gateMode == .biometricLock {
                    biometricLockContent
                } else {
                    onboardingStepContent
                }

                if let errorMessage = viewModel.errorMessage {
                    Text(errorMessage)
                        .font(BudgelyTypography.footnote)
                        .foregroundStyle(colors.semanticExpense)
                        .multilineTextAlignment(.center)
                }

                Spacer(minLength: CGFloat(BudgelySpacing.md))

                primaryActionButton
            }
            .padding(CGFloat(BudgelySpacing.xl))
        }
        .onAppear {
            displayNameInput = viewModel.displayName
        }
    }

    private var modePicker: some View {
        HStack(spacing: CGFloat(BudgelySpacing.xs)) {
            gateTogglePill(title: locale == .idID ? "Kunci Biometrik" : "Biometric Lock", target: .biometricLock)
            gateTogglePill(title: "Onboarding", target: .onboarding)
        }
        .padding(4)
        .background(colors.surfaceCard, in: Capsule())
        .overlay(Capsule().strokeBorder(colors.borderSubtle, lineWidth: 1))
    }

    private func gateTogglePill(title: String, target: OnboardingViewModel.GateMode) -> some View {
        let isActive = viewModel.gateMode == target
        return Button {
            viewModel.switchGateMode(to: target)
            refreshRevision += 1
        } label: {
            Text(title)
                .font(BudgelyTypography.caption.weight(.semibold))
                .foregroundStyle(isActive ? colors.brandAccentOnPrimary : colors.textSecondary)
                .padding(.horizontal, CGFloat(BudgelySpacing.md))
                .padding(.vertical, CGFloat(BudgelySpacing.sm))
                .frame(minHeight: CGFloat(BudgelyErgonomics.minTouchTarget))
                .background(isActive ? colors.brandAccent : Color.clear, in: Capsule())
        }
        .buttonStyle(.plain)
    }

    private var biometricLockContent: some View {
        VStack(spacing: CGFloat(BudgelySpacing.sm)) {
            Text(locale == .idID ? "Brankas Budgely" : "Budgely Vault")
                .font(BudgelyTypography.caption.weight(.semibold))
                .foregroundStyle(colors.brandAccent)
            Text(locale == .idID ? "Keuangan Terlindungi" : "Your Finances Are Protected")
                .font(BudgelyTypography.title)
                .foregroundStyle(colors.textPrimary)
                .multilineTextAlignment(.center)
            Text(
                locale == .idID
                    ? "Verifikasi identitas untuk membuka saldo dan kartu virtual Anda."
                    : "Authenticate to view your balances and virtual cards."
            )
            .font(BudgelyTypography.subheadline)
            .foregroundStyle(colors.textSecondary)
            .multilineTextAlignment(.center)
        }
    }

    private var onboardingStepContent: some View {
        VStack(spacing: CGFloat(BudgelySpacing.md)) {
            HStack(spacing: CGFloat(BudgelySpacing.xs)) {
                ForEach(1...3, id: \.self) { index in
                    Capsule()
                        .fill(index == viewModel.step ? colors.brandAccent : colors.borderSubtle)
                        .frame(width: index == viewModel.step ? 24 : 8, height: 6)
                }
            }

            switch viewModel.step {
            case 1:
                VStack(spacing: CGFloat(BudgelySpacing.sm)) {
                    Text(locale == .idID ? "Selamat Datang di Budgely" : "Welcome to Budgely")
                        .font(BudgelyTypography.title)
                        .foregroundStyle(colors.textPrimary)
                    TextField(locale == .idID ? "Nama tampilan" : "Display name", text: $displayNameInput)
                        .textFieldStyle(.roundedBorder)
                        .onChange(of: displayNameInput) { _, newValue in
                            viewModel.displayName = newValue
                        }
                }
            case 2:
                VStack(spacing: CGFloat(BudgelySpacing.sm)) {
                    Text(locale == .idID ? "Saldo Awal Akun" : "Opening Balances")
                        .font(BudgelyTypography.title)
                        .foregroundStyle(colors.textPrimary)
                    TextField(
                        locale == .idID
                            ? "Kas tunai (\(viewModel.defaultCurrency.code))"
                            : "Opening cash (\(viewModel.defaultCurrency.code))",
                        text: $openingCashText
                    )
                        .textFieldStyle(.roundedBorder)
                        .onChange(of: openingCashText) { _, newValue in
                            viewModel.openingCashMinor = BudgelyMoneyFormatter.parseMinorUnits(
                                from: newValue,
                                currency: viewModel.defaultCurrency
                            ) ?? 0
                        }
                    TextField(
                        locale == .idID
                            ? "Bank utama (\(viewModel.defaultCurrency.code))"
                            : "Opening bank (\(viewModel.defaultCurrency.code))",
                        text: $openingBankText
                    )
                        .textFieldStyle(.roundedBorder)
                        .onChange(of: openingBankText) { _, newValue in
                            viewModel.openingBankMinor = BudgelyMoneyFormatter.parseMinorUnits(
                                from: newValue,
                                currency: viewModel.defaultCurrency
                            ) ?? 0
                        }
                }
            default:
                VStack(spacing: CGFloat(BudgelySpacing.sm)) {
                    Text(locale == .idID ? "Siap Dimulai" : "Ready to Start")
                        .font(BudgelyTypography.title)
                        .foregroundStyle(colors.textPrimary)
                    Text(
                        locale == .idID
                            ? "Saldo awal akan dicatat sebagai jurnal double-entry seimbang."
                            : "Opening balances will be posted as balanced double-entry journals."
                    )
                    .font(BudgelyTypography.subheadline)
                    .foregroundStyle(colors.textSecondary)
                    .multilineTextAlignment(.center)
                }
            }
        }
        .budgelyCardStyle(.standard)
    }

    private var primaryActionButton: some View {
        VStack(spacing: CGFloat(BudgelySpacing.sm)) {
            Button {
                handlePrimaryAction()
            } label: {
                HStack(spacing: CGFloat(BudgelySpacing.sm)) {
                    if viewModel.gateMode == .biometricLock {
                        Image(systemName: "faceid")
                    }
                    Text(primaryButtonTitle)
                        .font(BudgelyTypography.headline)
                }
                .foregroundStyle(colors.brandAccentOnPrimary)
                .frame(maxWidth: .infinity, minHeight: 50)
                .background(
                    colors.brandAccent,
                    in: RoundedRectangle(cornerRadius: CGFloat(BudgelyRadius.card), style: .continuous)
                )
            }
            .buttonStyle(.plain)
            .disabled(viewModel.isUnlocking || viewModel.isSubmitting)

            if viewModel.gateMode == .onboarding && viewModel.step > 1 {
                Button {
                    viewModel.previousStep()
                    refreshRevision += 1
                } label: {
                    Text(locale == .idID ? "Kembali" : "Back")
                        .font(BudgelyTypography.subheadline)
                        .foregroundStyle(colors.textSecondary)
                        .frame(maxWidth: .infinity, minHeight: CGFloat(BudgelyErgonomics.minTouchTarget))
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var primaryButtonTitle: String {
        if viewModel.gateMode == .biometricLock {
            return locale == .idID ? "Buka dengan Face ID" : "Unlock with Face ID"
        }
        if viewModel.step < 3 {
            return locale == .idID ? "Lanjutkan (\(viewModel.step)/3)" : "Continue (\(viewModel.step)/3)"
        }
        return locale == .idID ? "Mulai Gunakan Budgely" : "Start Using Budgely"
    }

    private func handlePrimaryAction() {
        if viewModel.gateMode == .biometricLock {
            Task {
                let unlocked = await viewModel.unlockWithBiometrics()
                refreshRevision += 1
                if unlocked {
                    #if canImport(UIKit)
                    BudgelyHaptics.success()
                    #endif
                    onUnlocked()
                } else {
                    #if canImport(UIKit)
                    BudgelyHaptics.error()
                    #endif
                }
            }
        } else if viewModel.step < 3 {
            viewModel.displayName = displayNameInput
            viewModel.nextStep()
            refreshRevision += 1
        } else {
            Task {
                do {
                    _ = try await viewModel.completeOnboarding()
                    #if canImport(UIKit)
                    BudgelyHaptics.success()
                    #endif
                    refreshRevision += 1
                    onUnlocked()
                } catch {
                    #if canImport(UIKit)
                    BudgelyHaptics.error()
                    #endif
                    refreshRevision += 1
                }
            }
        }
    }
}
#endif
