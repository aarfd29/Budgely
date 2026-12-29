# ADR-0001: Modular SwiftPM Architecture & Pure-Foundation Core

- **Status**: Accepted
- **Date**: 2026-12-29
- **Decider**: `budgely-architect` (Sprint 1, Wave 0)
- **Related Blueprints**: [`AGENTS.md`](../../AGENTS.md), [`docs/02-DOUBLE-ENTRY-AND-SYNC.md`](../02-DOUBLE-ENTRY-AND-SYNC.md), [`docs/05-AGENT-ORCHESTRATION.md`](../05-AGENT-ORCHESTRATION.md)

## Context

Budgely is a native iOS 17+/18+ personal finance app built with Swift 6 (strict concurrency), SwiftUI, SwiftData, and Supabase. Its accounting core must:

1. Enforce zero-sum double-entry bookkeeping with zero floating-point monetary arithmetic.
2. Allow specialist agents (`budgely-ledger-engineer`, `budgely-sync-security`, `budgely-ios-ui`, `budgely-motion-3d`, `budgely-capture-ai`, `budgely-collab-widgets`) to build in parallel against locked, minimal contracts without circular dependencies or leaking SwiftData/UI internals.
3. Compile and pass unit tests deterministically on both **Linux Swift 6 CI** (`swift:6.0`) and **macOS/iOS Xcode**.

## Decision

### 1. Acyclic SwiftPM Target Graph

We define a `swift-tools-version: 6.0` package (`Budgely`) exporting the `BudgelyCore` library product with a strictly acyclic dependency DAG:

```mermaid
flowchart TD
    CC["CoreContracts\n(Sources/CoreContracts)\nPure Foundation DTOs, Money, Protocols, Errors"]
    L["BudgelyLedger\n(Sources/Ledger)\nDouble-Entry Engine & Validation"]
    B["BudgelyBudgets\n(Sources/Domain/Budgets)\nBudget Math & Financial Health"]
    T["LedgerTests\n(Tests/LedgerTests)\nUnit & Invariant Tests"]

    L --> CC
    B --> CC
    B --> L
    T --> CC
    T --> L
    T --> B

    subgraph FutureWaves["Future Feature / Platform Modules (Wave 1+)"]
        Sync["Sync / Security\n(SwiftData, Supabase, Keychain)"]
        UI["UI / Motion3D / CaptureAI / CollabWidgets\n(SwiftUI, RealityKit, VisionKit, WidgetKit)"]
    end

    Sync -.-> CC
    UI -.-> CC
    UI -.-> B
```

- `CoreContracts` has **zero internal dependencies** and imports only `Foundation`.
- `BudgelyLedger` depends only on `CoreContracts`.
- `BudgelyBudgets` depends only on `CoreContracts` and `BudgelyLedger`.
- Higher-level platform modules (SwiftData persistence, Supabase sync, SwiftUI views, 3D views, OCR/NLP capture, WidgetKit extensions) depend on `CoreContracts` and domain protocols — never mutating SwiftData internals or bypassing `LedgerPostingService`.

### 2. Swift 6 Strict Concurrency

Using `// swift-tools-version: 6.0` enables **Swift 6 language mode** (strict data-race safety) across all targets by default:

- All DTOs, value types (`Currency`, `Money`, `FXSnapshot`, `AccountDTO`, `JournalDraft`, `PostedJournalEntry`, `BudgetRuleDTO`, `BudgetUtilization`, `FinancialHealthMetrics`), and errors (`LedgerError`) conform to `Sendable`.
- `LedgerPostingService` and `LedgerQueryService` inherit from `Sendable` and use `async` / `async throws` boundaries so concrete implementations (such as the `LedgerEngine` `actor`) enforce serialized state isolation without locks or `@unchecked Sendable`.
- UI boundaries in later waves will be isolated to `@MainActor`.

### 3. Fixed-Point Money Discipline (`Int64` Minor Units + `Decimal`)

- **Storage & transport**: `Money` stores `amountMinor: Int64` paired with a validated ISO `Currency` (exponent `0...4`, e.g., `IDR` = `0`, `USD` = `2`).
- **Domain math**: Calculations and FX snapshots use `Decimal`. `Double` and `Float` are forbidden for monetary quantities anywhere in `CoreContracts`, `BudgelyLedger`, or `BudgelyBudgets`.
- **Overflow & remainder safety**: Arithmetic (`adding`, `subtracting`, `negated`, `abs`, `splitEqually`) uses overflow-checked integer operations (`addingReportingOverflow`, `subtractingReportingOverflow`, explicit `Int64.min` guards) and deterministic remainder distribution so split sums always equal the original minor-unit total.
- **Cross-currency safety**: `adding`, `subtracting`, and `isLessThan` reject mismatched currencies with `LedgerError.currencyMismatch`. `Comparable` orders deterministically by `(currency.code, amountMinor)` so sorting heterogeneous collections never traps.

### 4. Pure-`Foundation` Core for Linux CI + Xcode Parity

- `CoreContracts` imports only `Foundation` — no `SwiftUI`, `UIKit`, `SwiftData`, or Apple-only formatting APIs such as `Decimal.FormatStyle`.
- `Money.formattedPlain` uses deterministic pure-Swift digit grouping and currency prefix rules (`Rp 35.000`, `$12.50`).
- `Money.init(decimal:currency:roundingMode:)` uses `NSDecimalMultiplyByPowerOf10`, `NSDecimalRound`, `Decimal` range checks against `Int64.min`/`Int64.max`, and `NSDecimalString` integer parsing — avoiding any `Double` bridging across both Darwin and Linux `Foundation`.
- `UUIDv7` implements RFC 9562 time-ordered UUID generation using pure `Foundation` (`Date`, `UUID`) and `SystemRandomNumberGenerator` (with an injectable `RandomNumberGenerator` overload for deterministic tests).

## Consequences

### Positive
- Fast headless CI verification on `ubuntu-latest` with `swift:6.0` for all core accounting and budget invariants.
- Clear parallel work boundaries for Wave 1 (`BudgelyLedger`, `BudgelyBudgets`, and `Sync`/`Security`) with zero merge contention on `CoreContracts`.
- Compile-time enforcement of data-race safety via Swift 6 language mode.

### Trade-offs & Mitigations
- `Money.formattedPlain` is intentionally locale-simple; SwiftUI views in Wave 2+ remain responsible for rich localized presentation (`id-ID` / `en-US` `.xcstrings`) using `money.decimalValue` when needed.
- Because the package uses pure `Foundation` in the core library, Apple-framework targets (SwiftData models, SwiftUI surfaces, WidgetKit, VisionKit) will be added as separate iOS targets/packages once Xcode integration begins.
