# Budgely — Product Requirements & iOS Navigation Blueprint

> **Platform**: Native iOS 17+ / 18+ · **Language**: Swift 6 (Strict Concurrency) & SwiftUI
> **Design Standard**: 100% [Apple Human Interface Guidelines (HIG)](https://developer.apple.com/design/human-interface-guidelines) + **Hybrid 3D**
> **Data Strategy**: Local-First (SwiftData) + Supabase (PostgreSQL ACID, RLS, Realtime Sync)

---

## 1. Product Vision

**Budgely** is an iOS-native personal finance command center that unifies cash, bank accounts, e-wallets, savings, and shared expenses across multiple financial apps into a single, cryptographically trustworthy **double-entry ledger**. It combines effortless capture (manual, OCR receipt scan, voice/chat NLP, and iOS Shortcuts automation), tactile ProMotion animations, and expressive **Hybrid 3D** companions while keeping financial data private and accurate offline or online.

---

## 2. Core Feature Matrix

| # | Pillar | Capabilities | Primary Agent |
|---|---|---|---|
| 1 | **Transaction Recording (Manual & Auto)** | Manual income/expense/transfer (amount, category, timestamp, notes, tags, attachments); VisionKit OCR receipt scanning; Voice & Chat natural-language input (Indonesian & English); iOS Shortcuts / App Intents ingestion from SMS/Email/Wallet/bank & e-wallet push automation; Share Extension & CSV/OFX/PDF statement import. | `budgely-capture-ai` & `budgely-ios-ui` |
| 2 | **Multi-Account & Double-Entry** | Separate accounts for Cash, Bank (BCA, Mandiri, BRI, BNI, Jago, SeaBank, etc.), E-Wallet (GoPay, OVO, DANA, ShopeePay, LinkAja), Savings, Credit Cards, Receivables, and Payables. Inter-account transfers are strictly **asset-to-asset** journal entries — never expenses or income. | `budgely-ledger-engineer` |
| 3 | **Budgets & Targets** | Weekly, monthly, and yearly category budgets with rollover options; bill & subscription reminders (local notifications + recurring templates); savings & emergency fund goals with projected completion dates and animated progress tracking. | `budgely-ledger-engineer` & `budgely-ios-ui` |
| 4 | **Reports & Analytics** | Cashflow summary (Income vs Expense vs Net); interactive category distribution donut chart; monthly comparison bar chart; financial health score (savings rate, emergency runway, debt-to-income, budget adherence). | `budgely-ios-ui` & `budgely-motion-3d` |
| 5 | **Collaboration & Utilities** | Split Bill (equal, exact, percentage, itemized with tax/service charge); Utang-Piutang (receivables & payables) linked directly to ledger settlement; multi-currency with FX snapshot; export to CSV (RFC-4180), PDF report, and password-encrypted JSON backup. | `budgely-collab-widgets` |
| 6 | **Quick Widgets** | Home Screen widgets (Small, Medium, Large), Lock Screen accessories (`accessoryCircular`, `accessoryRectangular`), and iOS 17+/18+ Interactive AppIntent Quick-Add buttons powered by App Groups. | `budgely-collab-widgets` |
| 7 | **Virtual Card Vault** | Apple Wallet–style 3D card stack for debit, credit, e-wallet, virtual, and e-money cards linked to double-entry ledger accounts. Safe metadata (`last4`, bank, network, expiry, credit limit, billing cycle, freeze status) syncs via RLS; optional full card/VA number lives exclusively in iOS Keychain with fresh FaceID reveal & 30-second auto-hide (CVV/CVC never synced to cloud). | `budgely-sync-security` & `budgely-ios-ui` |

---

## 3. Six-Surface iOS Navigation Architecture

Budgely uses a native iOS tab bar with an elevated **Center Action** button for frictionless capture, gated by a biometric root layer.

```mermaid
flowchart TD
    Launch["App Launch / scenePhase"] --> Gate["Root / Gate:\nOnboarding & Biometric Lock"]
    Gate -->|"Unlocked"| Tabs["Main Tab Shell"]
    Tabs --> T1["Tab 1: Dashboard"]
    Tabs --> T2["Tab 2: Transactions"]
    Tabs --> FAB["Center Action:\nQuick Add Modal (Sheet)"]
    Tabs --> T3["Tab 3: Analytics"]
    Tabs --> T4["Tab 4: Budgets & Settings"]
    FAB -->|"OCR / Voice / Chat / Transfer"| T2
    T4 -->|"Deep Links"| Sub["Sync Center · Shortcuts Setup · Split Bill · Export · Security"]
```

### Surface-by-Surface Specification

| Navigation Level | Surface Name | Primary Functions | Key 3D & Animation Elements | HIG Considerations |
|---|---|---|---|---|
| **Root / Gate** | **Onboarding & Biometric Lock** | First-run welcome, currency & initial account setup (cash/bank/e-wallet opening balances), optional Supabase sign-in, and FaceID / TouchID lock gate on launch & resume. Privacy blur on app switcher. | Interactive **3D Mascot ("Budi")** guiding setup steps; FaceID shield morph & unlock spring; smooth crossfade into Tab 1. | Respect FaceID/TouchID fallback to device passcode; clear permission rationale before Camera/Mic/Notifications; VoiceOver focus order. |
| **Tab 1** | **Dashboard** | Net Worth / Total Balance hero card, horizontal carousel of Bank/E-Wallet/Cash cards, savings & emergency fund snapshot, quick budget alert strip, recent transactions (top 5–8), sync status pill. | **Number Ticker / Rolling Counter** on total balance & daily spend; **3D Mascot mood badge** reflecting financial health; **3D clay account icons**; `matchedGeometryEffect` card expansion. | Hide-balance privacy toggle (eye icon); pull-to-refresh sync; Dynamic Type safe card heights; 44×44pt minimum tap targets. |
| **Tab 2** | **Transactions** | Complete chronological ledger grouped by date, instant search bar (`.searchable`), multi-facet filters (account, category, type, currency, date range, tag, staging/verified), swipe actions (edit via reversal, duplicate, split bill, delete). | Smooth list insertion/removal springs; interactive filter pill horizontal bounce; staging badge shimmer for auto-captured items awaiting review. | Sticky date headers with daily net total; VoiceOver rotor actions for Edit/Delete; empty state with **3D Mascot** searching coin animation. |
| **Center Action** | **Quick Add Modal** | Elevated floating center button (`+`) opening a detent sheet (`.medium` / `.large`) with custom tactile numpad, instant segmented toggle (**Expense / Income / Transfer**), category 3D icon grid, account picker, date/note/tags, and quick launchers for **OCR Receipt Scan**, **Voice**, and **Chat NLP**. | Tactile center button scale + medium haptic impact; detent morph transition; live Number Ticker preview as digits are tapped; celebratory micro-spark on save. | Keyboard-free default numpad for one-handed thumb reach; smart default account (last used); draft autosave on accidental dismiss. |
| **Tab 3** | **Analytics** | Period selector (Week / Month / Year / Custom), Income vs Expense vs Net cashflow summary, category distribution donut chart, monthly cashflow comparison bar chart, Financial Health Score card with actionable insights & 3D companion tips. | **Interactive Donut Chart** (`SectorMark`) — press/drag expands selected arc with haptic tick and rolling center amount readout; **Bar Chart** growing bottom-up with staggered spring; animated health score arc. | Accessible chart audio graph / text summary (`accessibilityChartDescriptor`); tabular digits (`.monospacedDigit()`); color-blind-safe palette + icon pairing. |
| **Tab 4** | **Budgets & Settings** | Weekly/monthly/yearly spending limits, savings & emergency fund targets, bill & subscription reminders, **Sync & Import Center** (Supabase status, Shortcuts setup wizard, CSV/OFX/PDF import), **Collaboration Hub** (Split Bill & Utang-Piutang), Multi-Currency rates, Export (CSV/PDF/Encrypted JSON), Biometric & Appearance settings, **Widget Gallery**. | **Budget & Savings Progress Bars** filling progressively on appear with smooth color shift (Emerald → Amber → Crimson); **3D Trophy/Milestone** pop-ups for streaks & achieved goals. | Grouped inset list style (`InsetGroupedListStyle`) matching iOS Settings mental model; clear destructive confirmations; instant Dark/Light/System preview. |

---

## 4. Non-Functional Requirements

- **Offline Resilience**: 100% of core flows (view balances, log expense/income/transfer, view budgets, inspect local analytics) work instantly without internet.
- **Cold Launch Target**: `< 1.0s` to first interactive frame (or biometric gate) on iPhone 12 and newer.
- **Frame Rate**: `60fps` standard / `120fps` ProMotion for all charts, scroll lists, and number tickers.
- **Accessibility**: Full Dynamic Type (`AX1`–`AX5` safe layouts), VoiceOver labels/hints, `accessibilityReduceMotion` static fallbacks, high-contrast color tokens.
- **Localization**: Primary UI in Bahasa Indonesia (`id-ID`) with full English (`en-US`) string catalog support (`.xcstrings`). Default base currency `IDR` with multi-currency support (`USD`, `SGD`, `JPY`, `EUR`, `MYR`, etc.).
