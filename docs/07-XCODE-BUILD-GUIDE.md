# Budgely — Xcode Build & Simulator Guide

Panduan praktis untuk meng-generate `Budgely.xcodeproj` dari `project.yml`, menjalankan aplikasi + ekstensi di Simulator iOS 17/18, serta menyiapkan rilis TestFlight / App Store.

---

## 1. Prasyarat (macOS)

- **macOS** terbaru yang mendukung Xcode 16+
- **Xcode 16.0+** (Swift 6.0 toolchain, iOS 17/18 Simulator runtime)
- **XcodeGen 2.40+**:
  ```bash
  brew install xcodegen
  ```
- *(Opsional)* Simulator iPhone 16 Pro (iOS 18) terpasang melalui **Xcode → Settings → Components**.

---

## 2. Generate `Budgely.xcodeproj`

Dari root repository:

```bash
chmod +x scripts/generate-xcodeproj.sh
./scripts/generate-xcodeproj.sh
```

Script akan memvalidasi instalasi `xcodegen`, menjalankan `xcodegen generate --spec project.yml`, dan memastikan `Budgely.xcodeproj/project.pbxproj` terbentuk.

Buka di Xcode atau build lewat CLI:

```bash
open Budgely.xcodeproj

xcodebuild -project Budgely.xcodeproj \
  -scheme BudgelyApp \
  -destination 'platform=iOS Simulator,name=iPhone 16 Pro' \
  build
```

> Semua library SwiftPM lokal (`BudgelyCore`, `BudgelySyncKit`, `BudgelyUI`, `BudgelyCaptureCollab`, `BudgelyExportsWidgets`) terhubung otomatis melalui `packages.Budgely` di `project.yml` dengan `SWIFT_STRICT_CONCURRENCY = complete`.

---

## 3. Signing Team, App Group & Keychain Sharing

Setelah membuka `Budgely.xcodeproj`, konfigurasikan **Signing & Capabilities** untuk **ketiga target**:

| Target | Bundle Identifier | Capabilities Wajib |
|---|---|---|
| `BudgelyApp` | `com.budgely.app` | **App Groups** (`group.com.budgely.app`), **Keychain Sharing** |
| `BudgelyWidgetsExtension` | `com.budgely.app.widgets` | **App Groups** (`group.com.budgely.app`) |
| `BudgelyShareAppExtension` | `com.budgely.app.share` | **App Groups** (`group.com.budgely.app`) |

1. Pilih **Team** Apple Developer Anda di tiap target (`DEVELOPMENT_TEAM` sengaja kosong di `project.yml` agar aman di repository publik).
2. Jika bundle ID `com.budgely.*` sudah terdaftar di akun lain, sesuaikan `bundleIdPrefix` dan ketiga `PRODUCT_BUNDLE_IDENTIFIER` sekaligus sinkronkan `BudgelyAppGroupConfig.suiteIdentifier`.
3. **Catatan keamanan**: jangan pernah menyimpan token autentikasi/refresh token atau kunci enkripsi di App Group container — gunakan Keychain (`kSecAttrAccessibleWhenUnlockedThisDeviceOnly`).

---

## 4. `Budgely.xcodeproj/` & Git Workflow

- Saat ini `.gitignore` hanya mengabaikan `*.xcodeproj/xcuserdata/` dan `*.xcodeproj/project.xcworkspace/xcuserdata/` (belum mengabaikan seluruh folder `Budgely.xcodeproj/`).
- **Sumber kebenaran (Source of Truth)** tetap `project.yml` dan `Package.swift`.
- Selalu regenerate proyek dengan `./scripts/generate-xcodeproj.sh` setelah menambah/memindah file atau target, dan **hindari commit manual perubahan `project.pbxproj`** yang tidak sinkron dengan `project.yml`.

---

## 5. Cara Test Fitur Native di Simulator iOS 17/18

### Face ID / Biometric Lock & Privacy Blur
1. Jalankan `BudgelyApp` di Simulator.
2. Aktifkan enrollment: **Features → Face ID → Enrolled**.
3. Trigger skenario sukses/gagal: **Features → Face ID → Matching Face** / **Non-matching Face**.
4. Tekan `⌘ + ⇧ + H` (Home) untuk memverifikasi overlay `.ultraThinMaterial` privacy blur menutupi nominal sebelum snapshot app switcher diambil.

### WidgetKit (Home Screen & Lock Screen)
1. Pilih scheme `BudgelyWidgetsExtension` atau jalankan `BudgelyApp` terlebih dahulu agar `widget_snapshot.json` dan `app_group_session.json` terisi.
2. Di Home Screen Simulator, tekan lama → **Edit → Add Widget → Budgely** (`systemSmall`, `systemMedium`, `systemLarge`).
3. Untuk Lock Screen (`accessoryCircular`, `accessoryRectangular`), masuk ke layar kunci → **Customize** dan verifikasi masking nominal saat **"Sembunyikan Nominal di Lock Screen"** aktif.
4. Tes tombol **Quick-Add** di widget lalu buka kembali `BudgelyApp` untuk memverifikasi item queue diposting idempoten (`UUIDv7`) ke double-entry ledger.

### Apple Shortcuts (`LogTransactionFromTextIntent`)
1. Buka aplikasi **Shortcuts** di Simulator setelah `BudgelyApp` terpasang.
2. Buat shortcut baru → cari action **Budgely** (`LogTransactionFromTextIntent`).
3. Uji teks notifikasi contoh dari `Resources/ParserTemplates/indonesia_bank_alert_templates.json` (mis. alert BCA / Mandiri / GoPay).
4. Pastikan transaksi masuk ke **Staging Review Queue** (tidak pernah langsung bypass double-entry) dan token sensitif seperti PAN/CVV/OTP sudah di-redact.

### Share Extension (Struk / Screenshot)
1. Buka gambar struk atau teks di Photos / Notes di Simulator.
2. Tekan **Share → Budgely** (`BudgelyShareAppExtension`).
3. Pastikan draft OCR/teks diteruskan ke antrean staging di App Group container `group.com.budgely.app`.

---

## 6. Checklist Rilis TestFlight / App Store

- [ ] **AppIcon**: siapkan aset `1024×1024` (tanpa alpha channel) di `Assets.xcassets/AppIcon.appiconset` dan `AccentColor` sesuai tema `budgely-production-hybrid`.
- [ ] **Aset 3D (`.usdz`)**: setiap file `.usdz` **≤ 1.5 MB**, total bundle 3D awal **≤ 12 MB**, tersedia fallback `@3x` statis (`manifest.json`), dan sudah diuji dengan **Reduce Motion** + **Low Power Mode**.
- [ ] **Localization**: verifikasi `Resources/Localizable.xcstrings` lengkap untuk `id-ID` (utama) dan `en-US`.
- [ ] **App Store Privacy Labels**: deklarasikan hanya data yang benar-benar disinkronkan; pastikan teks OCR & speech processing berjalan on-device dan tidak ada penggunaan API non-sandbox (`NotificationListenerService`).
- [ ] **Konfigurasi Supabase (Build Config / `.xcconfig.local`)**: inject hanya `SUPABASE_URL` dan **publishable / anon key** (dilindungi RLS). **DILARANG** menyertakan `service_role` key atau private key di bundle aplikasi maupun git.
- [ ] **CI Gate**: pastikan semua job di `.github/workflows/swift-tests.yml` hijau (`test` + `swiftc -parse`, `supabase-sql-tests`, `xcode-wrapper-check`) dan `budgely-qa-auditor` mengembalikan `PASS`.
