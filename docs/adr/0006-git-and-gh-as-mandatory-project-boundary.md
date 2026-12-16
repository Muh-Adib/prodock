---
status: accepted
---

# Batas Satu Project = Satu Repositori Git dan `gh` sebagai Tracer Wajib

Setiap Project di ProDock didefinisikan secara ketat sebagai satu repositori Git beserta seluruh worktree-nya, sementara folder non-Git berisi banyak repo dimodelkan sebagai Project Group tanpa Roadmap sendiri. ProDock menetapkan `git` dan `gh` (GitHub CLI) sebagai dependensi wajib agar pelacakan remote, issue, pull request, Milestone, dan rilis seragam, sementara berkas Roadmap dan Release Criteria di dalam repo tetap terbaca secara offline lalu disinkronkan lewat `gh` saat online.

## Considered Options

- **Dipilih — Project = 1 repo Git + `git` & `gh` wajib + berkas Roadmap offline-first**: Memberi batas tegas untuk Checkpoint Git, deteksi Stale Project, Workspace Projection tanpa symlink ganda, serta pelacakan rilis terukur via `gh`.
- **Ditolak — Mengizinkan folder non-Git sebagai Project dan menjadikan `gh` opsional**: Membuat semantik Checkpoint, staleness, dan pelacakan Milestone/rilis tidak seragam antar proyek.

## Consequences

- Wizard onboarding ProDock harus memeriksa ketersediaan serta status autentikasi `git` dan `gh` sejak awal dengan panduan perbaikan jelas.
- Folder gabungan multi-repo non-Git (mis. `studio-workspace`) direpresentasikan sebagai Project Group dengan satu entri Project Registry / Workspace Projection per Project di dalamnya.
