---
name: budgely-motion-3d
description: >-
  Implements Budgely's 5 animation pillars (Number Ticker, Interactive Swift
  Charts, Budget/Savings color-shifting Progress Bars, Layout & Gesture springs,
  Status/Security/Gamification) and Hybrid 3D mascot/icon system (RealityKit,
  SceneKit, Spline USDZ, Rive, and lightweight 3D clay icons) with strict
  60/120fps and Reduce Motion fallbacks. Use when adding animations, charts,
  transitions, haptics, or 3D characters/assets.
---

# Budgely Motion & Hybrid 3D Skill

Reference blueprint: [`docs/03-DESIGN-MOTION-3D-SPEC.md`](../../../docs/03-DESIGN-MOTION-3D-SPEC.md).

## Five Mandatory Animation Pillars

1. **Number Ticker / Rolling Counter**: Use `.contentTransition(.numericText(countsDown:))` + `.monospacedDigit()` + spring (`response: 0.45, dampingFraction: 0.85`). Always wrap numeric updates cleanly so balances roll smoothly on new transactions.
2. **Interactive Charts (Swift Charts)**:
   - Monthly Cashflow Bar Chart: grow bottom-up from `0` with staggered `40ms` spring per bar and interactive `RuleMark` detail popover.
   - Category Donut Chart (`SectorMark`): pressing/dragging a slice smoothly scales/offsets it outward, fires `.selectionChanged()` haptic, dims other slices to `0.55`, and rolls the detail amount inside the center cutout.
3. **Budget & Savings Progress Bars**: Staggered progressive fill (`60ms` per row) with smooth color interpolation: Healthy Emerald (`< 70%`) → Caution Amber (`70–90%`) → Danger Crimson (`> 90%`).
4. **Layout & Gesture Animations**: `matchedGeometryEffect` card expansion, tactile Center Quick Add spring (`0.92` scale down on press), detent sheets, swipe actions, pull-to-sync pulse.
5. **Status, Security & Gamification**: FaceID shield symbol morph, breathing sync pill, 3D trophy/coin celebration + short (`2.2s`) confetti burst on savings milestones & streaks.

## Hybrid 3D Asset & Performance Rules

- **Tier A — Interactive 3D Mascot ("Budi")**: Maximum **1 active real-time 3D viewport** visible at any time (`RealityView` / `SceneView` / Rive). Supported states: `budi_wave`, `budi_vault_guard`, `budi_thriving`, `budi_neutral`, `budi_cautious`, `budi_search_coin`, `budi_analyst`, `budi_celebrate`.
- **Tier B — Lightweight 3D Clay Icons**: Pre-rendered optimized transparent `@2x/@3x` HEIC/WebP assets for scrolling lists, category grids, wallet cards, and WidgetKit. Never embed live 3D viewports inside `List` or `LazyVStack` cells.
- **Asset Budgets**: `≤ 1.5 MB` per `.usdz`, `≤ 12 MB` initial 3D bundle, `≤ 60 MB` peak 3D memory.
- **Lifecycle**: Pause 3D render loops on `.onDisappear` and whenever `scenePhase != .active`.

## Mandatory Accessibility & Power Fallback

Always gate animated tickers, transitions, and real-time 3D views on:
- `@Environment(\.accessibilityReduceMotion) private var reduceMotion`
- `ProcessInfo.processInfo.isLowPowerModeEnabled`
When either is `true`, render the static high-resolution `@3x` 3D artwork and instant/opacity-only transitions.

## Verification Checklist

- [ ] Every chart has an `.accessibilityChartDescriptor` or concise VoiceOver text summary.
- [ ] `reduceMotion == true` skips rolling digits, heavy springs, confetti, and live 3D loops.
- [ ] Haptics match interaction intensity (`.light` digits, `.medium` Quick Add, `.selectionChanged` donut arc, `.success` save/milestone).
- [ ] No live `RealityView`/`SCNView` placed inside repeating list/grid rows.
- [ ] Note: Converting `Decimal` to `Double` is permitted strictly inside SwiftUI chart/geometry/animation view mapping — never for accounting calculations.
