# ADR-0003: Design System (`budgely-production-hybrid`) & Acyclic UI Module Graph

- **Status**: Accepted
- **Date**: 2026-12-29
- **Decider**: `budgely-architect` (Sprint 3, Wave 0)
- **Related Blueprints**: [`AGENTS.md`](../../AGENTS.md), [`docs/01-PRD-AND-NAVIGATION.md`](../01-PRD-AND-NAVIGATION.md), [`docs/03-DESIGN-MOTION-3D-SPEC.md`](../03-DESIGN-MOTION-3D-SPEC.md), [`ADR-0001`](./ADR-0001-modular-swiftpm-architecture.md), [`ADR-0002`](./ADR-0002-local-first-outbox-and-rls.md)

## Context

Sprint 3 implements Budgely's design system, Hybrid 3D mascot ("Budi") runtime contracts, Swift Charts visualizations, reusable animated components, all 6 iOS navigation surfaces, and the Virtual Card Vault UI. We must lock:

1. One canonical production theme pairing Apple HIG clarity in Light Mode with high-craft executive contrast in Dark Mode.
2. Verified WCAG 2.1 contrast invariants (especially foreground-on-accent colors in Dark Mode).
3. An acyclic SwiftPM module DAG enabling parallel Wave 2 work between `budgely-ios-ui` and `budgely-motion-3d` without merge contention.
4. Linux Swift 6 CI compatibility alongside full iOS/macOS SwiftUI, Swift Charts, and RealityKit compilation.

## Decision

### 1. Locked Theme: `budgely-production-hybrid` (Hybrid A Light + C Dark)

All semantic colors and mascot finishes are codified in `CoreContracts/UINavigationContracts.swift` via `BudgelyThemePalette.hybridLight` and `.hybridDark`:

| Token | Light Mode (Candidate A — Clean Apple HIG Clay) | Dark Mode (Candidate C — Executive Dark Wealth) |
|---|---|---|
| `surfaceCanvas` | `#F2F2F7` | `#000000` |
| `surfaceCard` | `#FFFFFF` | `#1C1C1E` |
| `surfaceElevated` | `#FFFFFF` | `#2C2C2E` |
| `textPrimary` | `#111827` | `#FFFFFF` |
| `textSecondary` | `#6B7280` | `#9CA3AF` |
| `borderSubtle` | `#E5E7EB` | `#2C2C2E` |
| `brandAccent` | `#4F46E5` (Indigo) | `#F59E0B` (Warm Gold) |
| `brandAccentOnPrimary` | `#FFFFFF` | `#111827` (Obsidian Ink) |
| `brandSecondary` | `#0284C7` (Sky) | `#6366F1` (Electric Indigo) |
| `semanticIncome` | `#16A34A` | `#22C55E` |
| `semanticCaution` | `#D97706` | `#F59E0B` |
| `semanticExpense` | `#DC2626` | `#EF4444` |
| `semanticTransfer` | `#0284C7` | `#38BDF8` |
| `mascotFinish` | `mint_emerald_clay` | `obsidian_gold_metallic_clay` |

### 2. Mandatory WCAG 2.1 Contrast Rule for `brandAccentOnPrimary`

Measured via WCAG 2.1 relative luminance (`BudgelyHexColor.contrastRatio(with:)`):

- **Light Mode**: `#FFFFFF` on `#4F46E5` = **6.29:1** (passes AA normal text & AAA large text).
- **Light Mode**: `#111827` on `#FFFFFF` = **17.74:1**; `#111827` on `#F2F2F7` = **15.90:1**; `#6B7280` on `#FFFFFF` = **4.83:1**.
- **Dark Mode**: `#111827` (Obsidian Ink) on `#F59E0B` (Warm Gold) = **8.26:1** (passes WCAG AAA `>= 7:1`).
- **Forbidden**: White (`#FFFFFF`) on Warm Gold (`#F59E0B`) = **2.15:1** — fails WCAG AA and MUST NEVER be used for buttons, badges, tabs, or primary CTAs.
- **Dark Mode secondary accent note**: `#6366F1` on `#1C1C1E` = **3.81:1** — suitable for icons, active strokes, chart series, and large display text (`>= 3:1`), not small body copy.
- **Dark Mode text**: `#FFFFFF` on `#000000` = **21.00:1**; `#FFFFFF` on `#1C1C1E` = **17.01:1**; `#9CA3AF` on `#1C1C1E` = **6.70:1**.

### 3. Acyclic SwiftPM UI Module DAG (`BudgelyUI`)

```mermaid
flowchart TD
    CC["CoreContracts"]
    L["BudgelyLedger"]
    B["BudgelyBudgets"]
    Sec["BudgelySecurity"]
    Per["BudgelyPersistence"]
    Sync["BudgelySync"]

    DS["BudgelyDesignSystem\n(Sources/DesignSystem)"]
    M3D["BudgelyMotion3D\n(Sources/Motion3D)"]
    CH["BudgelyCharts\n(Sources/Charts)"]
    CMP["BudgelyComponents\n(Sources/Components)"]
    FEAT["BudgelyFeatures\n(Sources/Features)"]
    APP["BudgelyAppShell\n(Sources/AppShell)"]
    FMT["FeatureMotionTests\n(Tests/FeatureMotionTests)"]

    DS --> CC
    M3D --> CC
    CH --> CC & L
    CMP --> CC & M3D
    FEAT --> CC & L & B & Sec & Per & Sync & DS & M3D & CH & CMP
    APP --> CC & L & B & Sec & Per & Sync & DS & M3D & CH & CMP & FEAT
    FMT --> APP
```

- `BudgelyDesignSystem`, `BudgelyMotion3D`, `BudgelyCharts`, and `BudgelyComponents` have zero dependency on `BudgelyFeatures`, `BudgelySync`, or `BudgelyPersistence`.
- `BudgelyFeatures` and `BudgelyAppShell` consume domain protocols (`LedgerPostingService`, `LedgerQueryService`, `VirtualCardVaultService`, `LocalSyncStore`, `BiometricAuthProvider`) and never bypass `LedgerEngine` or directly mutate SwiftData internals.
- `Resources/Localizable.xcstrings` and `.usdz` assets are intentionally **excluded** from `Package.swift` `resources:` because Linux SwiftPM lacks Xcode's String Catalog compiler and RealityKit bundle pipeline; they are bundled by the Xcode iOS/macOS app target.

### 4. `#if canImport(...)` Cross-Platform Boundary

All Apple UI/rendering frameworks (`SwiftUI`, `UIKit`, `Charts`, `RealityKit`, `SceneKit`, `CoreHaptics`) inside `BudgelyDesignSystem`, `BudgelyMotion3D`, `BudgelyCharts`, `BudgelyComponents`, `BudgelyFeatures`, and `BudgelyAppShell` MUST be gated with `#if canImport(...)` so pure-Swift logic (palette lookup, contrast assertions, mascot render-tier selection, asset budget validation, chart aggregation, progress bar color-shift math, filter evaluation, and view-model state transitions) compiles and passes unit tests in `swift:6.0` Linux CI.

### 5. Zero-`Double`-for-Money Discipline

- All financial quantities in UI contracts (`MonthlyCashflowPoint.incomeMinor/expenseMinor/netMinor`, `CategorySlicePoint.amountMinor`, `CategorySlicePoint.shareRatio`) remain strictly `Int64` minor units or `Decimal`.
- `MilestoneEvent.confettiDurationSeconds` uses `Decimal` (`2.2`).
- `BudgelyHexColor.relativeLuminance` and `contrastRatio(with:)` are the sole `Double` properties in `UINavigationContracts.swift` and exist exclusively for WCAG 2.1 sRGB visual colorimetry (`pow` via `Darwin`/`Glibc`).
- Conversion from `Decimal`/`Int64` to `Double` or `CGFloat` is permitted **only** inside `#if canImport(SwiftUI)` / `#if canImport(Charts)` rendering leaves at the exact moment a value enters a chart mark, geometry frame, or animation curve.

## Consequences

### Positive
- Design tokens, mascot budgets, and navigation types are compile-time verified across every module and Linux CI.
- Parallel Wave 2 specialists (`budgely-ios-ui` and `budgely-motion-3d`) own disjoint SwiftPM targets with zero circular dependencies.
- High-contrast Warm Gold buttons with Obsidian Ink (`8.26:1`) eliminate Dark Mode legibility bugs before views are written.

### Trade-offs & Mitigations
- Keeping `.xcstrings` and `.usdz` outside `Package.swift` `resources:` means CI verifies code/logic and budgets declaratively via `BudiAssetBudget` and `Budi3DAssetDescriptor`, while visual/bundle compilation runs on Xcode macOS builds.
