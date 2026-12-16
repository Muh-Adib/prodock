---
status: accepted
---

# Standar Penemuan Registry-First dan Agent Scratch Radar

ProDock tidak lagi mewajibkan symlink statis permanen di disk internal sebagai satu-satunya mekanisme agar Agent menemukan repositori di SSD eksternal. Ketika SSD dicabut, symlink statis menjadi *dangling* yang dapat membingungkan alat pencarian atau menyebabkan kegagalan senyap saat Agent mencoba membaca konteks proyek.

## Keputusan Arsitektur

1. **Registry-First Discovery (Bawaan — `ProjectionMode.registryOnly`)**:
   - Sumber kebenaran penemuan repositori berada di `~/.prodock/registry.json` (`Project Registry`) dan perintah CLI `prodock resolve <project>` (beserta flag `--json`).
   - Registry selalu menyimpan `physicalPath`, `storagePoolName`, `status` (`ONLINE` / `OFFLINE`), `branch`, serta path `AGENTS.md` dan `Resume Point` lokal.
   - Saat Storage Pool eksternal dicabut, Agent tidak menghadapi symlink rusak; `prodock resolve` mengembalikan status `OFFLINE` (exit code `3`) beserta petunjuk Storage Pool yang perlu dicolok serta lokasi `Resume Point` lokal di disk internal.
2. **Mode Opsional untuk Alat Legacy**:
   - **`ejectCleanSymlink`**: membuat symlink hanya selama Storage Pool ter-mount dan membersihkannya otomatis saat `Safe Eject` berhasil.
   - **`staticSymlink`**: perilaku symlink statis dengan deteksi konflik dan auto-heal bagi proyek legacy.
3. **Agent Scratch Radar**:
   - AI coding agent kerap membuat proyek di folder privat tersembunyi (seperti `~/.gemini/antigravity/scratch`, `~/.claude/worktrees`, `~/.codex/worktrees`, `~/.troupe`) sehingga proyek tersebar dan memenuhi disk internal.
   - `AgentScratchAuditor` memindai seluruh direktori scratch tersebut, menampakkan ukuran dan status Git-nya, serta menyediakan `prodock repo adopt <item> --to <pool>` untuk memindahkan proyek secara terverifikasi ke Storage Pool tanpa menimpa data.

## Consequences

- Setiap repo dapat hidup murni di SSD eksternal maupun di disk internal, tetap ditemukan seragam oleh seluruh Agent lewat `registry.json` dan `prodock resolve`.
- Sumber daya proyek tidak lagi tersebar dan tersembunyi di folder scratch internal tanpa pengawasan.
