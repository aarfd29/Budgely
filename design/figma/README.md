# Budgely — Paket Kandidat UI Siap-Import ke Figma

Paket ini berisi **3 kandidat arah visual UI iOS 18** untuk **Budgely** (Apple HIG + Hybrid 3D Mascot **"Budi"**) yang siap langsung dipakai di Figma Desktop maupun Figma Web.

| Kandidat | Gaya Visual | Karakter 3D Budi | File SVG Editable |
|---|---|---|---|
| **A** | **Clean Apple HIG Clay** (cerah, minimalis, daylight) | Glossy Mint-Emerald Clay ramah + koin | [`candidate-a-clean-hig-clay.svg`](./svg/candidate-a-clean-hig-clay.svg) |
| **B** | **Vibrant Bento Glass** (frosted glass, bento grid energik) | Glossy Cyan-Blue Expressive + koin bercahaya | [`candidate-b-vibrant-bento-glass.svg`](./svg/candidate-b-vibrant-bento-glass.svg) |
| **C** | **Executive Dark Wealth** (OLED black, aksen emas & indigo) | Metallic-Clay Vault + perisai hijau | [`candidate-c-executive-dark-wealth.svg`](./svg/candidate-c-executive-dark-wealth.svg) |

---

## 3 Cara Import ke Figma

### Cara 1 — Drag & Drop SVG (Tercepat, Web & Desktop)
1. Buka file Figma baru.
2. Tarik (drag & drop) file di `design/figma/svg/*.svg` langsung ke canvas Figma (3 kandidat layar utama + [`virtual-card-vault-3-candidates.svg`](./svg/virtual-card-vault-3-candidates.svg) untuk perbandingan **Kartu Virtual**).
3. Setiap file otomatis terurai menjadi **3 artboard (`393 × 852`) berlapis & editable**.

### Cara 2 — Figma Plugin Auto-Layout Generator (21 Layar Native + Variables)
1. Buka **Figma Desktop** → menu **Plugins → Development → Import plugin from manifest...**
2. Pilih file [`design/figma/plugin/manifest.json`](./plugin/manifest.json).
3. Jalankan plugin **"Budgely — 3 UI Candidates Generator (iOS 18)"**.
4. Dalam 1 klik, Figma otomatis membuat:
   - Page baru **`Budgely — 3 UI Candidates (iOS 18)`**.
   - **3 baris kandidat × 7 permukaan iOS 18 = 21 frame Auto Layout (`393 × 852`)** termasuk **Virtual Card Vault (`Kartu Virtual`)**, lengkap dengan slot `.usdz` Budi, progress bar warna adaptif, dan iOS Tab Bar + Center `+`.
   - Koleksi **Figma Variables (`Budgely Semantic Tokens`)** *(pada paket Free yang membatasi 1 mode, mode tambahan otomatis dilewati dengan aman)*.

### Cara 3 — Import Design Tokens (Tokens Studio / Variables JSON)
1. Install plugin **Tokens Studio for Figma** (atau importer W3C Design Tokens).
2. Import [`design/figma/tokens/budgely-figma-tokens.json`](./tokens/budgely-figma-tokens.json).
3. Tersedia token `global` (typography, spacing, radius, 44pt touch target, budget 3D/motion) plus token semantik **Light & Dark** untuk seluruh 3 kandidat (A, B, C).

---

## Checklist Penyesuaian Sebelum Handoff ke Sprint 3
- Ganti font `Inter` (default plugin) ke **SF Pro** / **SF Pro Rounded** di Mac bila ingin 100% Apple HIG preview.
- Aktifkan `.monospacedDigit()` (*Tabular Figures*) pada angka saldo & chart.
- Pastikan semua file 3D mascot `.usdz` tetap `≤ 1.5 MB` per asset dan memiliki static fallback `@3x`.
