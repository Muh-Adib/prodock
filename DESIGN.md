# DESIGN.md — Sistem Visual ProDock (`v0.6`)

ProDock mengikuti panduan antarmuka native macOS (`SwiftUI` + `AppKit`) yang tenang, terstruktur, dan fungsional—terinspirasi oleh kebersihan hierarki kartu ala utilitas pemeliharaan macOS modern tanpa dekorasi berlebih.

## 1. Palet Warna Fungsional (Zero Violet/Purple)

Setiap modul di `NavigationSplitView` memiliki aksen warna fungsional tunggal (`ModuleAccent` di `Sources/ProDockApp/DesignTokens.swift`) agar Light Mode dan Dark Mode tetap kontras tanpa campuran ungu/violet/lavender:

| Modul / Status | Peran | Nilai / Token |
|---|---|---|
| **Drives & Guard** | Storage Pool, Mount/Eject, Sleep Guard | Biru macOS bersih `Color(red: 0.14, green: 0.54, blue: 0.88)` |
| **Repos & Projections** | Repo Index, Registry, Scratch Triage | Teal struktural `Color(red: 0.05, green: 0.62, blue: 0.64)` |
| **Cache & Artifacts** | Package Store & Build Hygiene | Amber hangat `Color(red: 0.86, green: 0.50, blue: 0.14)` |
| **Context & Roadmap** | Project Context, Handoff & Session Archive | Biru baja `Color(red: 0.16, green: 0.48, blue: 0.84)` |
| **SSD Health & Log / Sehat** | Verifikasi Lulus, Safe, Hook Aktif | Hijau zamrud `Color(red: 0.14, green: 0.66, blue: 0.46)` |
| **Permukaan Netral** | Latar belakang, kartu, editor | `Color(nsColor: .windowBackgroundColor)`, `.controlBackgroundColor`, `.textBackgroundColor` |

Latar belakang tiap modul memakai `AtmosphericBackground` beropasitas lembut (`0.07` pada Light Mode, `0.14` pada Dark Mode).

## 2. Geometri Konsentris & Spasi

Definisi terpusat di `ConcentricRadius` (`DesignTokens.swift`):
- **Kartu luar**: `ConcentricRadius.outer = 14pt`, padding kartu `ConcentricRadius.cardPadding = 6pt`..`14pt`
- **Kontrol dalam kartu**: `ConcentricRadius.inner = 8pt`
- **Popover menu bar**: `ConcentricRadius.popoverOuter = 12pt`, elemen dalam `8pt`
- **Garis tepi halus**: `Color.primary.opacity(0.08)` untuk memisahkan permukaan kartu secara adaptif pada Light maupun Dark Mode.

## 3. Tipografi & Hierarki Informasi

- **Judul Modul**: `.title2.weight(.bold)` dengan subjudul `.callout` (`.secondary`)
- **Metrik Utama (`MetricTile`)**: nilai `.title3.weight(.bold).monospacedDigit()` agar angka GB/file/token sejajar stabil saat diperbarui
- **Path, SHA & Log**: `.system(..., design: .monospaced)` dengan `.truncationMode(.middle)` pada path panjang

## 4. Komponen Inti & Pola Interaksi

- **Single Primary CTA per Stage**: Setiap layar atau kartu aksi hanya menampilkan satu tombol kapsul utama (`CapsuleActionButtonStyle`); aksi sekunder memakai tombol ikon ringkas (`IconActionButton`, `30×30pt` dengan tooltip `.help(...)` dan `.accessibilityLabel(...)`).
- **Keadaan Ikon Sidebar**: Tidak aktif = SF Symbol *outline*; aktif = varian *.fill* berwarna modul (`SidebarSection.outlineIcon` / `.filledIcon`).
- **Pratinjau Sebelum Mutasi**: Seluruh aksi destruktif/perpindahan data (pembersihan Build Artifact, pemindahan Session Archive, pemindahan Scratch ke macOS Trash, pindah Pool) selalu melewati sheet pratinjau ukuran terlebih dahulu.

## 5. Pintasan Papan Ketik

- `⌘1` – `⌘5`: Pindah modul sidebar (*Drives & Guard*, *Repos & Projections*, *Cache & Artifacts*, *Context & Roadmap*, *SSD Health & Log*)
- `⌘R`: Refresh seluruh Storage Pool & status
- `⌘,`: Buka Pengaturan ProDock
