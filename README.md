# ProDock

Alat native macOS (`macOS 14+`, SwiftUI + AppKit + CLI) untuk menyatukan penyimpanan repositori lintas internal/SSD eksternal, penemuan proyek berbasis Registry tanpa ketergantungan symlink rusak, kebersihan cache package manager (`bun`/`pnpm`/`npm`) & build artifact, serta handoff konteks berlapis lintas AI coding agent.

## Kemampuan Utama

- **Universal Storage Pools & Safe Eject (`v0.2`)**: Mengelola disk internal, SSD eksternal langsung (APFS/ExFAT/HFS+), dan APFS Backing Image (`.sparsebundle`) tanpa `-force` atau `SIGKILL`. Semua inspeksi berat berjalan serial melalui I/O Budget Queue dan tercatat ke Debug Log JSONL (`~/.prodock/logs/`).
- **Repo Index Offline & Tracer `gh` (`v0.3`)**: Mengindeks seluruh repositori Git (satu Project = satu repo Git beserta worktree-nya), mendeteksi Stale Project (`>=30 hari`), serta menyinkronkan issue/PR/Milestone melalui `git` dan `gh`.
- **Registry-First Discovery & Agent Scratch Radar (`ADR-0007`)**: Menulis manifest ringan `~/.prodock/registry.json` (`prodock resolve <project>`) sehingga proyek di SSD tetap terdeteksi meski tanpa symlink statis, sekaligus memindai & mengadopsi folder scratch agent (`prodock repo scratch` / `prodock repo adopt`). Tersedia pilihan mode proyeksi (`registryOnly`, `ejectCleanSymlink`, `staticSymlink`).
- **Package Store Co-Located & Build Hygiene (`v0.4`)**: Mengarahkan cache `bun`, `pnpm`, `npm` per volume APFS dan memindai/membersihkan build artifact (`node_modules`, `.next`, `dist`, `target`, `.build`, dll.) dengan pratinjau aman serta cek Active Holder.
- **Layered Context, Deterministic Resume & Session Archive (`v0.5`)**: Audit satu pintu `AGENTS.md`, Resume Point lokal per Mac (dengan fallback deterministik tanpa LLM bila agent berhenti mendadak), Handoff hemat Context Budget, integrasi hook `Stop` Claude Code, serta arsip sesi lama terindeks ke SSD eksternal.

## Persyaratan

- macOS 14+ & Swift 5.10+ (Xcode Command Line Tools)
- `git` dan GitHub CLI `gh` (terautentikasi untuk fitur pelacakan remote)

## Build, Uji & Jalankan

```bash
# Jalankan unit tests (Command Line Tools TestingMacros)
swift test \
  -Xswiftc -plugin-path -Xswiftc /Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing \
  -Xswiftc -load-resolved-plugin -Xswiftc /Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing/libTestingMacros.dylib#TestingMacros

# Build release ProDock.app + pasang ~/.local/bin/prodock
./scripts/build-app.sh
```

## Dokumentasi Arsitektur

- [PRODUCT.md](PRODUCT.md) — Spesifikasi produk & batasan
- [GLOSSARY.md](GLOSSARY.md) — Istilah domain kanonik
- [ROADMAP.md](ROADMAP.md) — Milestone `v0.2` – `v0.6`
- [docs/adr/](docs/adr/) — Architecture Decision Records (`0001` – `0007`)
