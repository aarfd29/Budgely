---
name: budgely-ios-hig-ui
description: >-
  Builds native iOS 17+/18+ SwiftUI views across Budgely's 6 navigation
  surfaces following Apple Human Interface Guidelines (HIG), Dynamic Type,
  VoiceOver, adaptive Light/Dark semantic colors, tabular numerals, and haptics.
  Use when designing or editing screens, navigation, tabs, sheets, cards, or
  accessibility labels.
---

# Budgely iOS HIG UI Skill

Reference blueprints: [`docs/01-PRD-AND-NAVIGATION.md`](../../../docs/01-PRD-AND-NAVIGATION.md) and [`docs/03-DESIGN-MOTION-3D-SPEC.md`](../../../docs/03-DESIGN-MOTION-3D-SPEC.md).

## Six Navigation Surfaces

1. **Root / Gate** — Onboarding (initial accounts, opening balances) & Biometric Lock (`FaceID` / `TouchID` + app-switcher blur).
2. **Tab 1: Dashboard** — Net balance hero (Number Ticker), bank/e-wallet/cash card carousel, savings snapshot, Budi 3D mood badge, recent transactions, sync status pill.
3. **Tab 2: Transactions** — Full chronological ledger, `.searchable`, multi-facet filters, sticky date headers, swipe actions, staging review banner.
4. **Center Action: Quick Add Modal** — Elevated center `+` trigger opening `.medium`/`.large` detent sheet with custom numpad, Expense/Income/Transfer switch, 3D category grid, OCR/Voice/Chat shortcuts.
5. **Tab 3: Analytics** — Period selector, Income vs Expense vs Net, interactive Donut & Bar Swift Charts, Financial Health Score.
6. **Tab 4: Budgets & Settings** — Weekly/monthly/yearly budgets, savings/emergency targets, bill reminders, Sync & Import Center, Shortcuts wizard, Split Bill/Utang-Piutang hub, Export, Security, Widget Gallery.

## Implementation Steps

1. Use native SwiftUI navigation primitives (`NavigationStack`, `TabView` with custom elevated center action, `.sheet` with `.presentationDetents`, `List` with `.insetGrouped` style).
2. Format every financial figure with `SF Pro Rounded` + `.monospacedDigit()` and locale-aware currency formatting (`id-ID` default, multi-currency safe).
3. Use adaptive semantic colors (`surfaceCanvas`, `surfaceCard`, `semanticIncome`, `semanticCaution`, `semanticExpense`, `semanticTransfer`) — never hardcode pure black/white backgrounds that break Dark Mode.
4. Guarantee minimum `44 × 44 pt` hit targets on all controls and support Dynamic Type through `AX3`+ without truncating balances or clipping CTA buttons.
5. Add VoiceOver `.accessibilityLabel`, `.accessibilityValue`, `.accessibilityHint`, and hide-balance privacy masking support on every balance surface.
6. Read domain state strictly through injected protocols/view models — never compute ledger totals directly inside SwiftUI `View` bodies.

## Verification Checklist

- [ ] Both Light Mode and Dark Mode previews look balanced with ≥ 4.5:1 text contrast.
- [ ] All money strings use `.monospacedDigit()` and respect privacy hide toggle.
- [ ] No direct `Double` financial math or Supabase network calls inside View files.
- [ ] Empty, loading, offline, and error states are explicitly designed on every tab.
- [ ] VoiceOver reads amounts naturally (e.g., `"Saldo total dua juta lima ratus ribu rupiah"`).
