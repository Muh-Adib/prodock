---
status: accepted
---

# Konteks Berlapis, Resume Point Deterministik, dan Session Archive Terindeks

ProDock memisahkan Project Context (di-commit di repo dengan satu pintu masuk `AGENTS.md`), Resume Point (lokal per Mac di disk internal dengan cermin gitignored di repo, tidak pernah di-commit), dan Agent Session mentah (tetap privat di disk internal, lalu diarsipkan ke Session Archive di Storage Pool bila melewati ambang usia). Bila Agent sebelumnya berhenti mendadak sebelum menulis Resume Point, ProDock menyusun Resume Point cadangan secara deterministik tanpa LLM dari fakta lokal (status Git, diff ringkas, Milestone aktif, Checkpoint terakhir, dan metadata akhir sesi), sambil membatasi muatan Handoff lewat Context Budget berlapis.

## Considered Options

- **Dipilih — Tiga lapisan terpisah + fallback deterministik + indeks ringan Session Archive**: Zero risiko bocor rahasia ke repo, Handoff tetap jalan saat SSD dicabut atau agen crash di tengah tugas, hemat jendela konteks agen baru, dan potongan sesi lama tetap bisa dicari tepat sasaran.
- **Ditolak — Menyalin Agent Session mentah ke repo atau memuat seluruh histori ke agen baru**: Membocorkan rahasia/token lokal dan memenuhi jendela konteks agen baru dengan noise.
- **Ditolak — Mengandalkan agen saja untuk menulis Resume Point tanpa fallback**: Pekerjaan rentan terputus/berantakan bila agen terkena kuota habis, crash, atau layar ditutup mendadak.

## Consequences

- Setiap repo yang dikelola ProDock cukup punya satu pintu masuk `AGENTS.md`; `CLAUDE.md` dan `GEMINI.md` hanya menjadi penunjuk singkat agar tidak terjadi duplikasi aturan.
- ProDock memelihara indeks ringan di disk internal untuk pencarian terarah terhadap Session Archive yang tersimpan di Storage Pool eksternal.
