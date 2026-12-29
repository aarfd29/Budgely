# Budgely — iOS UI/UX Wireframe Blueprint (Sprint 3 Reference)

> **Owners**: `budgely-ios-ui` (6 surfaces, HIG, Dynamic Type, VoiceOver) & `budgely-motion-3d` (5 animation pillars, interactive Swift Charts, Hybrid 3D mascot `"Budi"`).
> **Companion Specs**: [`01-PRD-AND-NAVIGATION.md`](./01-PRD-AND-NAVIGATION.md) · [`03-DESIGN-MOTION-3D-SPEC.md`](./03-DESIGN-MOTION-3D-SPEC.md) · [`04-AUTO-CAPTURE-COLLAB-WIDGETS.md`](./04-AUTO-CAPTURE-COLLAB-WIDGETS.md).

---

## 1. End-to-End Navigation & Auto-Capture User Flow

```mermaid
flowchart TD
    Launch["App Launch / Resume"] --> Privacy{"scenePhase == .active?"}
    Privacy -->|"No"| Blur["Privacy Blur Overlay\n(.ultraThinMaterial)"]
    Privacy -->|"Yes"| Gate["Root / Gate\nOnboarding & Biometric Lock"]
    Gate -->|"FaceID / Passcode OK"| T1["Tab 1: Dashboard"]
    T1 <--> T2["Tab 2: Transactions"]
    T1 <--> T3["Tab 3: Analytics"]
    T1 <--> T4["Tab 4: Budgets & Settings"]
    T1 & T2 & T3 & T4 --> FAB["Center Action (+)\nQuick Add Detent Sheet"]
    FAB -->|"Manual / OCR / Voice-Chat NLP"| Post["LedgerEngine.post\n(Double-Entry ACID)"]
    FAB -->|"Apple Shortcuts Alert"| Staging["Staging Review Queue\n(Tab 2 Banner)"]
    Staging -->|"1-Tap Confirm"| Post
    Post -->|"Number Ticker + Outbox"| T1
```

---

## 2. Structural Wireframes — 6 Navigation Surfaces

### 2.1 Root / Gate — Onboarding & Biometric Lock
```text
┌───────────────────────────────────────┐
│  09:41        [Island]        5G ▓▓▓  │
│        [ Biometric Lock | Onboard ]   │
│                                       │
│          ╭─────────────────╮          │
│          │   3D Mascot     │          │
│          │  Budi Vault     │          │
│          │  (≤ 1.5 MB)     │          │
│          ╰─────────────────╯          │
│            BUDGELY VAULT              │
│         Keuangan Terlindungi          │
│  NSFileProtectionComplete · Keychain  │
│   (• Keychain • Supabase RLS Aktif)   │
│                                       │
│  ┌─────────────────────────────────┐  │
│  │   [FaceID] Buka dengan Face ID  │  │  (min 48pt)
│  └─────────────────────────────────┘  │
│     Gunakan Passcode Perangkat        │
│              ─────────                │
└───────────────────────────────────────┘
```
- **Onboarding steps (3)**: (1) Mata uang `IDR` & Bahasa `id-ID` → (2) Saldo pembuka Kas/BCA/GoPay (transfer = aset) → (3) Aktifkan FaceID, Privacy Blur & optional Apple Shortcuts.

### 2.2 Tab 1 — Dashboard
```text
┌───────────────────────────────────────┐
│  Halo, User           [● Tersinkron]  │
│  Dashboard                            │
│  ┌─────────────────────────────────┐  │
│  │ Total Kekayaan Bersih   [Eye]   │  │
│  │ Rp 28.650.000   <- NumberTicker │  │  (SF Rounded + monospacedDigit)
│  │ ↑ 10,5jt  ↓ 4,5jt   [3D Budi]  │  │  (Mood: thriving/neutral/cautious)
│  └─────────────────────────────────┘  │
│  Akun & Dompet       Transfer = Aset  │
│  ┌────────┐ ┌────────┐ ┌────────┐     │
│  │[3D BCA]│ │[3D GP] │ │[3D Kas]│ ──► │  (Horizontal scroll carousel)
│  │14,5jt  │ │ 850rb  │ │ 600rb  │     │
│  └────────┘ └────────┘ └────────┘     │
│  ┌─────────────────────────────────┐  │
│  │ 2 Draft Auto-Capture   Tinjau → │  │  (Shown only when staging > 0)
│  └─────────────────────────────────┘  │
│  ┌─────────────────────────────────┐  │
│  │ Dana Darurat (Target 30jt)  42% │  │
│  │ ███████████░░░░░░░░░░░░░░░░░░░  │  │
│  └─────────────────────────────────┘  │
│  Transaksi Terbaru       Lihat semua  │
│  ┌─────────────────────────────────┐  │
│  │ [3D] Kopi · GoPay       -35.000 │  │
│  │ [3D] BCA → GoPay        500.000 │  │  (semanticTransfer blue!)
│  └─────────────────────────────────┘  │
│  [Home] [Mutasi] (+) [Analitik] [Set] │
└───────────────────────────────────────┘
```

### 2.3 Tab 2 — Transactions (Full Ledger + Staging Queue)
```text
┌───────────────────────────────────────┐
│  Transaksi                            │
│  ┌─────────────────────────────────┐  │
│  │ 🔍 Cari transaksi, merchant...  │  │  (.searchable)
│  └─────────────────────────────────┘  │
│  [Semua] [Keluar] [Masuk] [Tf] [Stg]  │
│  ┌─────────────────────────────────┐  │
│  │ Staging Queue (Auto-Capture)    │  │
│  │ QRIS Kopi Kenangan     Rp45.000 │  │
│  │ [Shortcuts 98%] [Dup ±5m warn]  │  │
│  │ [ Konfirmasi & Post ] [Abaikan] │  │
│  └─────────────────────────────────┘  │
│  Hari ini                  2 mutasi   │
│  ┌─────────────────────────────────┐  │
│  │ Swipe: Edit(Reversal) | Split   │  │
│  │ [3D] Makan & Kopi   -1.850.000  │  │
│  └─────────────────────────────────┘  │
│  [Home] [Mutasi] (+) [Analitik] [Set] │
└───────────────────────────────────────┘
```

### 2.4 Center Action (`+`) — Quick Add Modal (Detent Sheet)
```text
┌───────────────────────────────────────┐
│               ───────                 │  (drag handle, .medium/.large)
│  Quick Add                    [Tutup] │
│  [ Pengeluaran | Pemasukan | Transfer]│
│  [Numpad] [OCR Struk] [NLP] [Shortcut]│
│  ┌─────────────────────────────────┐  │
│  │          Nominal (IDR)          │  │
│  │           Rp 35.000             │  │  (Live ticker preview)
│  └─────────────────────────────────┘  │
│  [Makan] [Transport] [Tagihan] ...    │  (Or Dari/Ke Akun when Transfer)
│  [Akun: GoPay v] [Catatan: Kopi...  ] │
│  ┌─────────┬─────────┬─────────────┐  │
│  │    1    │    2    │      3      │  │
│  │    4    │    5    │      6      │  │  (≥ 44×44pt targets)
│  │    7    │    8    │      9      │  │
│  │   000   │    0    │     ⌫       │  │
│  └─────────┴─────────┴─────────────┘  │
│  [        Simpan Transaksi         ]  │
└───────────────────────────────────────┘
```

### 2.5 Tab 3 — Analytics & Financial Health Score
```text
┌───────────────────────────────────────┐
│  Analytics          [Mgg | Bln | Thn] │
│  ┌─────────┐ ┌─────────┐ ┌─────────┐  │
│  │  Masuk  │ │  Keluar │ │ Surplus │  │
│  │  10,5jt │ │  4,5jt  │ │  5,9jt  │  │
│  └─────────┘ └─────────┘ └─────────┘  │
│  ┌─────────────────────────────────┐  │
│  │ Distribusi Pengeluaran (Donut)  │  │
│  │         ╭───────╮               │  │  (Press/drag SectorMark +8pt,
│  │       ╭─┤ Makan ├─╮             │  │   haptic .selectionChanged,
│  │       │ │ 1,8jt │ │             │  │   center rolling ticker)
│  │       ╰─┤  40%  ├─╯             │  │
│  │         ╰───────╯               │  │
│  └─────────────────────────────────┘  │
│  ┌─────────────────────────────────┐  │
│  │ Arus Kas Bulanan  Des: +5,9jt   │  │
│  │  ▂▄  ▂▄  ▂▅  ▂▄  ▂▅  ▂▆         │  │  (Bottom-up staggered 40ms)
│  │  Jul Agu Sep Okt Nov Des        │  │
│  └─────────────────────────────────┘  │
│  ┌─────────────────────────────────┐  │
│  │ [3D Budi]  Health Score  88/100 │  │
│  │            ████████████████░░   │  │
│  └─────────────────────────────────┘  │
│  [Home] [Mutasi] (+) [Analitik] [Set] │
└───────────────────────────────────────┘
```

### 2.6 Tab 4 — Budgets, Settings, Collaboration & Widgets
```text
┌───────────────────────────────────────┐
│  Budgets & Settings           [Kunci] │
│  [ Budget | Sync | Split | Widget ]   │
│  ┌─────────────────────────────────┐  │
│  │ Makan & Kopi      74% Hati-hati │  │  (<70% Emerald, 70–90% Amber,
│  │ ██████████████░░░░░░░░  (Amber) │  │   >90% Crimson)
│  └─────────────────────────────────┘  │
│  ┌─────────────────────────────────┐  │
│  │ [3D] Streak Hemat 14 Hari!      │  │
│  │      Trofi & Confetti  [Rayakan]│  │
│  └─────────────────────────────────┘  │
│  [Sync]   Supabase · Shortcuts · CSV  │
│  [Split]  Equal/Exact/Percent/Itemized│
│  [Widget] Small / Medium / Lock Ring  │
│  [Home] [Mutasi] (+) [Analitik] [Set] │
└───────────────────────────────────────┘
```

### 2.7 Sub-Surface — Virtual Card Vault (Apple Wallet–Style 3D Stack)
```text
┌───────────────────────────────────────┐
│  ‹ Dashboard    Kartu Virtual    [+]  │
│  ┌─────────────────────────────────┐  │
│  │ BCA Debit  [GPN]        •• 4821 │  │  (Stacked deck — tap to fan out)
│  ├─────────────────────────────────┤  │
│  │ Mandiri Visa Credit    •• 9104  │  │  (Active selected card, 3D flip)
│  │ [Chip]   Exp 08/29     [VISA]   │  │
│  │ Saldo/Terpakai: Rp 2.400.000    │  │
│  │ Limit: ██████░░░░░░ 24% (10jt)  │  │
│  └─────────────────────────────────┘  │
│  ┌─────────────────────────────────┐  │
│  │ GoPay Virtual [QRIS]    •• 3318 │  │
│  ├─────────────────────────────────┤  │
│  │ Flazz e-Money           •• 7742 │  │
│  └─────────────────────────────────┘  │
│  ┌─────────────────────────────────┐  │
│  │ [FaceID] Reveal Nomor / VA (30s)│  │  (Fresh biometric + Keychain only,
│  │ [Salin VA]  [Bekukan Kartu]     │  │   NO CVV/CVC in cloud!)
│  └─────────────────────────────────┘  │
└───────────────────────────────────────┘
```
- **Zero PAN/CVV in cloud**: Safe metadata (`last4`, network, expiry, limit, freeze state) syncs via RLS; optional full number/VA stays in Keychain (`kSecAttrAccessibleWhenUnlockedThisDeviceOnly`).
- **Auto-Hide**: Revealed session expires at `30s`, fails closed on backward clock skew, and wipes immediately on `scenePhase != .active`.

---

## 3. WidgetKit Wireframe Layouts

| Widget Family | Structure | Privacy Mode (`privacySensitive`) |
|---|---|---|
| `systemSmall` | Net Balance + Today's Spend + Budi micro mood | `Rp ••••••` |
| `systemMedium` | Top 3 accounts + Budget Bar + `+ Kopi 25rb` / `+ Makan 40rb` AppIntents | `Rp ••••••` + % bar |
| `accessoryCircular` | Budget Ring (`68%`) | `%` only |
| `accessoryRectangular` | Compact net balance / daily budget remaining | Masked nominal |

---

## 4. State Matrix (Mandatory Coverage in Sprint 3)

| State | Dashboard | Transactions | Analytics | Budgets & Settings |
|---|---|---|---|---|
| **Loading** | Shimmer skeleton card | Skeleton rows | Static axis frame | Shimmer progress bars |
| **Empty** | Onboarding CTA card | `budi_search_coin` + Reset Filter | `budi_analyst` + Add first expense | Create first budget CTA |
| **Offline** | Amber pill (`Queued N`) | Local-first list works 100% | Local SwiftData charts work 100% | Local edits queued in Outbox |
| **Error** | Inline retry banner | Failed reversal/sync toast | Error card + retry | Dead-letter review link |
| **Locked / Inactive** | `.ultraThinMaterial` privacy blur | `.ultraThinMaterial` privacy blur | `.ultraThinMaterial` privacy blur | `.ultraThinMaterial` privacy blur |
| **Reduce Motion / Low Power** | Static `@3x` Budi + instant value | No spring bounce | Instant bar/donut render | Static progress bar fill |
