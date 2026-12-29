# Budgely — Apple HIG Design, Animation & Hybrid 3D Blueprint

> **Design System**: 100% [Apple Human Interface Guidelines](https://developer.apple.com/design/human-interface-guidelines)
> **Motion Target**: 60fps standard / 120fps ProMotion · Mandatory `accessibilityReduceMotion` fallbacks
> **3D Strategy**: **Hybrid 3D** — Interactive 3D Mascots + Lightweight 3D Clay/Isometric Icons

---

## 1. Visual Language & Design Tokens

### Typography
- **Primary UI**: `SF Pro` (system default) obeying Dynamic Type (`Font.title`, `.headline`, `.body`, `.caption`).
- **Financial Hero Numbers**: `SF Pro Rounded` (`.design(.rounded)`) paired with `.monospacedDigit()` so rolling digits never cause horizontal jitter.
- **Hierarchy Rule**: Never hardcode fixed pixel font sizes for prose; reserve custom scaling only with `@ScaledMetric`.

### Adaptive Semantic Color Tokens (`budgely-production-hybrid`: Hybrid A Light + C Dark)

Locked production palette per [`ADR-0003`](./adr/ADR-0003-design-system-hybrid-a-light-c-dark.md): **Candidate A (Clean Apple HIG Clay)** for Light Mode and **Candidate C (Executive Dark Wealth)** for Dark Mode.

| Token Name | Light Mode (Candidate A) | Dark Mode (Candidate C) | Semantic Usage |
|---|---|---|---|
| `surfaceCanvas` | `#F2F2F7` (`systemGroupedBackground`) | `#000000` | Main scroll background |
| `surfaceCard` | `#FFFFFF` (`secondarySystemGroupedBackground`) | `#1C1C1E` | Wallet cards, summary cards, sheet rows |
| `surfaceElevated` | `#FFFFFF` | `#2C2C2E` | Elevated sheets, popovers, active pills |
| `textPrimary` | `#111827` | `#FFFFFF` | Primary labels, balances, headings |
| `textSecondary` | `#6B7280` | `#9CA3AF` | Metadata, subtitles, captions |
| `borderSubtle` | `#E5E7EB` | `#2C2C2E` | Hairline card borders and separators |
| `brandAccent` | `#4F46E5` (Indigo) | `#F59E0B` (Warm Gold) | Primary CTA, Quick Add button, active tab |
| `brandAccentOnPrimary` | `#FFFFFF` (6.29:1 AA) | `#111827` Obsidian Ink (8.26:1 AAA) | Foreground text/icons on filled `brandAccent` (**never** white on `#F59E0B`!) |
| `brandSecondary` | `#0284C7` (Sky) | `#6366F1` (Electric Indigo) | Icons, active strokes, chart series, large headings (Dark: 3.81:1 on `#1C1C1E` — non-body only) |
| `semanticIncome` | `#16A34A` | `#22C55E` | Income, positive cashflow, healthy budget `< 70%` |
| `semanticCaution` | `#D97706` | `#F59E0B` | Budget warning `70%–90%`, pending staging badge |
| `semanticExpense` | `#DC2626` | `#EF4444` | Expense, over-budget `> 90%`, destructive actions |
| `semanticTransfer` | `#0284C7` | `#38BDF8` | Inter-account asset transfers (distinct from expense!) |
| `mascotFinish` | `mint_emerald_clay` | `obsidian_gold_metallic_clay` | Appearance-matched 3D material finish for Budi |

### Layout & Touch Ergonomics
- Corner radii: `20pt` hero cards, `16pt` standard cards, `12pt` input fields/pills, `continuous` corner curve (`.clipShape(.rect(cornerRadius: 20, style: .continuous))`).
- Minimum interactive target: **44 × 44 pt** across all buttons, tab items, filter pills, and chart hit areas.
- Materials: `.ultraThinMaterial` / `.regularMaterial` for floating tab chrome, privacy blur overlay, and sheet headers.

### Haptic Feedback Map
| Interaction | Generator | Style / Type |
|---|---|---|
| Numpad digit tap | `UIImpactFeedbackGenerator` | `.light` |
| Center Quick Add (`+`) press | `UIImpactFeedbackGenerator` | `.medium` |
| Donut chart slice selection change | `UISelectionFeedbackGenerator` | `.selectionChanged()` |
| Transaction posted / goal milestone | `UINotificationFeedbackGenerator` | `.success` |
| Budget exceeded alert / validation error | `UINotificationFeedbackGenerator` | `.warning` / `.error` |

---

## 2. Five Mandatory Animation Pillars

### Pillar 1 — Number Ticker / Rolling Counter
- **Where**: Total Net Balance (Dashboard), Daily Spend, Budget Remaining, Analytics Donut center readout, Quick Add amount preview.
- **Implementation**: SwiftUI `.contentTransition(.numericText(countsDown: newValue < oldValue))` with `.monospacedDigit()` driven by `withAnimation(.spring(response: 0.45, dampingFraction: 0.85))`.
- **Rule**: Values jump immediately ONLY when `accessibilityReduceMotion == true` (use instant opacity crossfade).

### Pillar 2 — Interactive Charts (Swift Charts)
- **Monthly Cashflow Bar Chart**:
  - Bars animate upward from baseline `0` to target value on appear and period change.
  - Stagger delay: `40ms` per month column, spring `response: 0.55, dampingFraction: 0.80`.
  - Tap/drag shows floating annotation rule mark (`RuleMark`) with Income, Expense, and Net delta.
- **Category Distribution Donut Chart (`SectorMark`)**:
  - Pressing or dragging an arc smoothly increases `outerRadius` / radial offset (`+8pt`) for the selected slice and dims unselected slices to `0.55` opacity.
  - Plays `UISelectionFeedbackGenerator().selectionChanged()` when crossing slice boundaries.
  - Center hole animates category icon, label, percentage, and **Number Ticker** nominal readout.

### Pillar 3 — Budget & Savings Progress Bars
- Progressive horizontal fill from `0` to `clampedRatio` when the view appears (`response: 0.65, dampingFraction: 0.82`, staggered `60ms` per row).
- Continuous smooth color interpolation via `lerp` as usage approaches the limit:
  - `0% – 69.9%`: **Healthy Emerald** (`semanticIncome`)
  - `70% – 89.9%`: **Caution Amber** (`semanticCaution`)
  - `90% – 100%+`: **Danger Crimson** (`semanticExpense`) + subtle single pulse when crossing `100%` (no distracting infinite flashing).

### Pillar 4 — Navigation, Layout & Gesture Animations
- `matchedGeometryEffect` for seamless expansion from Dashboard bank/e-wallet card → account detail header.
- Custom elevated Center Quick Add button with tactile scale-down (`0.92`) and spring rebound (`response: 0.30, dampingFraction: 0.62`).
- Native detent sheet transitions (`.presentationDetents([.medium, .large])`) with rounded drag indicator and interactive swipe-down dismissal.
- Swipe actions on transaction rows (edit/reverse, duplicate, split bill, delete) with spring confirmation.
- Pull-to-sync gesture paired with compact 3D coin/spinner sync pulse.

### Pillar 5 — Status, Security & Gamification
- **Biometric Lock**: Shield lock-to-unlock SF Symbol morph (`contentTransition(.symbolEffect(.replace))`) + gentle scale reveal of Dashboard.
- **Sync Status Pill**: Subtle breathing pulse when outbox is syncing; crisp checkmark spring when synced; amber badge count when queued offline.
- **Gamification & Milestones**: Budget streak badges (7d / 30d / 90d), emergency fund milestones (25% / 50% / 100%), and savings goal completion trigger a **3D Trophy / Coin Celebration** + lightweight CAEmitter confetti burst (auto-stops after `2.2s`).

---

## 3. Hybrid 3D Character & Icon System

Budgely uses a **Hybrid 3D** architecture to feel playful, tactile, and distinctly modern without harming battery life, binary size, or 120fps scrolling.

### Tier A — Interactive 3D Mascot ("Budi")
Rendered via **RealityKit / SceneKit (`.usdz`)** or **Rive 3D state machine** in focused hero slots (maximum **1 active real-time 3D viewport** visible at a time), using appearance-matched PBR clay finishes: **`mint_emerald_clay`** in Light Mode and **`obsidian_gold_metallic_clay`** in Dark Mode.

| State Name | Surface | Trigger / Mood | Fallback (Reduce Motion / Low Power) |
|---|---|---|---|
| `budi_wave` | Root / Onboarding | Welcome & first-run greeting | Static `@3x` HEIC render |
| `budi_vault_guard` | Root / Biometric Lock | Shielding user data until FaceID passes | Static `@3x` HEIC render |
| `budi_thriving` | Tab 1 Dashboard | Savings rate ≥ 20% & budgets healthy | Static `@3x` HEIC render |
| `budi_neutral` | Tab 1 Dashboard | Normal balanced month | Static `@3x` HEIC render |
| `budi_cautious` | Tab 1 Dashboard / Tab 4 | Any category budget ≥ 85% | Static `@3x` HEIC render |
| `budi_search_coin` | Tab 2 Transactions | Empty search/filter state | Static `@3x` HEIC render |
| `budi_analyst` | Tab 3 Analytics | Financial health insight card | Static `@3x` HEIC render |
| `budi_celebrate` | Tab 4 / Modal | Goal reached / streak milestone / first import | Static `@3x` HEIC render |

### Tier B — Lightweight 3D Clay / Isometric Icons
Pre-rendered high-craft 3D clay assets (optimized transparent **HEIC / WebP / Asset Catalog `@2x/@3x`** with subtle SwiftUI tilt/shadow) used in scrolling lists, carousels, grids, and widgets:
- **Account Cards**: Cash wallet, Bank vault, E-Wallet lightning pouch, Savings piggy bank, Emergency shield, Credit card.
- **Categories (16+)**: Food, Coffee, Groceries, Transport, Fuel, Bills/Utilities, Internet, Entertainment, Shopping, Health, Education, Travel, Gift, Investment, Salary, Fees.
- **Gamification Badges**: Streak flame, Bronze/Silver/Gold/Diamond trophy, Receipt scanner badge, Split-bill handshake.

### Strict 3D Performance Budgets
| Metric | Budget Limit | Enforcement |
|---|---|---|
| Single `.usdz` mascot file | `≤ 1.5 MB` | Compressed meshes (`draco`/decimated) + 1024px PBR textures |
| Total 3D asset bundle (initial app) | `≤ 12 MB` | Downloadable/On-Demand Resources for optional seasonal skins |
| Active real-time 3D views on screen | `≤ 1` | Never embed RealityKit views inside `List` / `LazyVStack` cells |
| Peak 3D memory footprint | `≤ 60 MB` | Pause render loop on `onDisappear` & `scenePhase != .active` |
| Low Power Mode / Reduce Motion | Instant static fallback | Check `ProcessInfo.processInfo.isLowPowerModeEnabled` & `@Environment(\.accessibilityReduceMotion)` |

### Tier C — Virtual Card Vault (Apple Wallet–Style 3D Card Stack)
- **Fan-Out & Selection**: Stacked cards expand smoothly with `matchedGeometryEffect` + damped spring (`response: 0.42, dampingFraction: 0.82`) and `.light` haptic tap.
- **3D Flip Reveal**: Tapping **"Balik / Detail"** rotates the selected card (`rotation3DEffect` around Y-axis, `perspective: 0.6`); revealing sensitive numbers requires fresh FaceID and displays a live **30-second countdown ring** that auto-flips and masks when expired or backgrounded.
- **Frozen State**: Desaturated frost overlay (`opacity: 0.55`) with ice-shield badge when `isFrozen == true`.
- **Reduce Motion Fallback**: Instant crossfade between front and back faces without Y-axis rotation or stack parallax.

