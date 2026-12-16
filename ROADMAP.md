# ProDock Roadmap

Peta jalan resmi pengembangan **ProDock**. Setiap pekerjaan baru wajib terikat pada satu Milestone aktif; temuan atau ide di luar Milestone dicatat ke Backlog agar tidak terjadi Scope Drift.

Istilah domain mengacu penuh pada [GLOSSARY.md](./GLOSSARY.md). Keputusan arsitektur mengacu pada [docs/adr/](./docs/adr/).

---

## Milestone 1 — `v0.2`: Fondasi Universal, Storage Pools & Debug Log

**Tujuan**: Mengubah prototipe `DevSSD Guard` menjadi fondasi universal **ProDock** yang berjalan mulus di Mac mana pun (internal-only maupun multi-SSD) dengan Debug Log terstruktur dan I/O Budget serial.

### Ruang Lingkup
- Refactor modul menjadi `ProDockCore`, `ProDockApp`, dan `ProDockCLI` (bundle `~/Applications/ProDock.app`, identifier `com.prodock.app`).
- Model **Storage Pool** universal: Internal Pool selalu tersedia + `0..N` External Pool (Direct Volume & Backing Image), dengan adaptor migrasi opsional dari `~/.devssd/`.
- Pre-flight check dependensi wajib **`git`** dan **`gh`** (terpasang + status login) dengan panduan perbaikan jelas.
- **Debug Log** terstruktur (`~/.prodock/logs/prodock.jsonl`, rotasi otomatis, zero secrets, bisa dicari per Project / Storage Pool / waktu / level).
- **I/O Budget** serial berprioritas rendah (`qos: .utility`) sebagai satu-satunya antrean tugas berat latar belakang.

### Release Criteria
- [x] `swift test` lulus 100% mencakup: CRUD Storage Pool, adaptor impor `~/.devssd`, rotasi & redaksi Debug Log, validasi `git` + `gh`, serta antrean I/O Budget serial.
- [x] `ProDock.app` ter-build, lolos `codesign --verify`, dan berjalan stabil pada kondisi 0 SSD eksternal maupun saat Storage Pool eksternal terhubung.
- [x] Setiap aksi mount, eject, dan inspeksi menulis entri JSONL valid ke Debug Log tanpa memuat token/rahasia.
- [x] Hasil `grep` pada seluruh source memastikan 0 pemakaian `-force` pada detach/eject dan 0 pemakaian `SIGKILL`.

---

## Milestone 2 — `v0.3`: Repo Index Offline, Workspace Projection & Tracer `gh`

**Tujuan**: Menjamin semua Project (1 repositori Git) rapi terindeks secara offline, terproyeksi aman ke Workspace Root tanpa symlink rusak, dan terhubung ke GitHub lewat `gh`.

### Ruang Lingkup
- **Repo Index** persisten di disk internal (SQLite/JSON atomik): memetakan `Project = 1 repo Git` (worktree dikelompokkan), klasifikasi `Project Group` untuk wadah non-Git, serta deteksi `Stale Project` (ambang bawaan 30 hari, dapat diatur global & per Project, berdasarkan commit / edit non-artefak / aktivitas Agent Session).
- **Workspace Projection** otomatis ke Workspace Root pilihan pengguna: auto-heal non-destruktif (hanya tautan hilang atau berkas kosong 0-byte), deteksi **Projection Conflict** (menolak menimpa berkas/folder berisi data), deteksi **Stray Item**, dan aksi **Pindah Project** antar Storage Pool (`rsync` + verifikasi + swap atomik).
- Integrasi tracer **`gh`**: mengambil status remote, PR terbuka, issue, GitHub Milestone, dan rilis, lalu menyinkronkannya dengan `ROADMAP.md` lokal yang tetap terbaca offline.
- Perintah CLI `prodock repo` + modul UI **Repos & Projections**.

### Release Criteria
- [x] Repo Index memindai seluruh Project di Storage Pool internal & eksternal dan tetap dapat dicari saat SSD eksternal di-eject.
- [x] Unit test membuktikan Projection Conflict menolak menimpa folder/berkas berisi data, sementara berkas kosong 0-byte dan tautan hilang di-heal otomatis.
- [x] Perhitungan Stale Project melewati ambang 30 hari (dan override custom) lulus unit test tanpa terpengaruh operasi baca pasif.
- [x] Tracer `gh` menampilkan status remote/PR/Milestone nyata pada minimal 1 repo GitHub terverifikasi dan gagal-halus (offline-readable) saat tanpa jaringan.

---

## Milestone 3 — `v0.4`: Per-Volume Package Store, Build Artifact Hygiene & Umur SSD

**Tujuan**: Mengosongkan ruang disk internal secara terukur, mempercepat `bun`/`npm`/`pnpm` lewat APFS CoW lokal, dan menekan write amplification agar umur SSD panjang.

### Ruang Lingkup
- Pengelola **Package Store** per volume APFS (`bun`, `pnpm`, `npm` se-volume dengan Storage Pool) dengan manajemen konfigurasi transparan dan dapat dikembalikan (reversible) per Workspace Root / Storage Pool.
- Pemindai **Build Artifact** (`node_modules`, `.next`, `dist`, `target`, `.turbo`, `.build`) di bawah I/O Budget serial dengan kalkulasi **Reclaimable Space**, filter `Stale Project`, dan pratinjau wajib sebelum pembersihan.
- Pembantu perawatan SSD: verifikasi Spotlight dimatikan pada Pool eksternal, peringatan ruang bebas minimum, dan aksi pemadatan **Backing Image** (`hdiutil compact`) saat image dilepas aman.
- Modul UI **Cache & Artifacts** + **SSD Health & Debug Log**.

### Release Criteria
- [x] Pemindai mengukur Reclaimable Space lintas Pool secara serial tanpa lonjakan CPU/I/O yang memblokir UI.
- [x] Pembersihan Build Artifact hanya menghapus direktori yang dipilih pada pratinjau, membebaskan ruang terverifikasi, dan mencatat jumlah byte tereklamasi ke Debug Log.
- [x] Pengaturan Package Store per volume APFS lulus uji roundtrip (terapkan → verifikasi lokasi store → kembalikan konfigurasi).

---

## Milestone 4 — `v0.5`: Project Context Berlapis, Resume Point Deterministik & Session Archive

**Tujuan**: Memastikan pergantian Agent cukup dengan perintah "teruskan" — ringan dalam Context Budget, tahan saat Agent berhenti mendadak, dan tetap terhubung ke arsip sesi lama secara terarah.

### Ruang Lingkup
- Generator & validator **Project Context** satu pintu (`AGENTS.md`; `CLAUDE.md`/`GEMINI.md` hanya penunjuk singkat ke `AGENTS.md`).
- **Resume Point** lokal per Mac di disk internal + cermin gitignored di repo (tidak pernah di-commit), integrasi hook akhir giliran (dimulai dari hook `Stop` Claude Code).
- **Fallback Resume Point deterministik** (tanpa LLM): bila Agent berhenti sebelum menulis Resume Point, ProDock menyusunnya dari status Git, diff ringkas, Milestone aktif, Checkpoint terakhir, dan metadata akhir Agent Session.
- Penerapan **Context Budget** berlapis (Tier 1: pointer + Resume Point + Release Criteria aktif; Tier 2: Glossary/ADR/Roadmap sesuai kebutuhan; Tier 3: pencarian terarah Session Archive).
- Pengindeks **Agent Session** + **Session Archive** (mengarsipkan sesi lama melewati ambang usia ke Storage Pool dengan pratinjau ukuran sambil mempertahankan indeks pencarian ringan di disk internal).
- Modul UI **Context & Roadmap**.

### Release Criteria
- [x] Simulasi Handoff antar dua Agent memuat Project Context + Resume Point di bawah batas Context Budget tanpa menyalin Agent Session mentah ke repo.
- [x] Simulasi Agent berhenti mendadak (tanpa menulis Resume Point) menghasilkan Resume Point cadangan valid dari fakta Git + Milestone + Checkpoint + tail sesi.
- [x] Arsip sesi ke Session Archive mengosongkan ruang disk internal terverifikasi dan potongan konteks lama tetap ditemukan lewat pencarian terarah saat offline/online.
- [x] Pemeriksaan otomatis memastikan 0 berkas Resume Point atau Agent Session ter-track oleh `git status`.

---

## Milestone 5 — `v0.6`: Sleep Guard 3 Jalur & Poles Hybrid UI ProDock

**Tujuan**: Melindungi pekerjaan dari skenario tutup layar dan kabel SSD terputus, sekaligus merampungkan antarmuka Hybrid Menu Bar + Main Workspace Window sesuai Apple HIG.

### Ruang Lingkup
- **Sleep Guard** penuh (`NSWorkspace.willSleepNotification` / `didWakeNotification` + `DiskArbitration`):
  1. Sebelum tidur: `sync` → **Checkpoint** pada ref Git tersembunyi (tidak mengubah working tree atau riwayat branch) → **Holder Suspension** (`SIGSTOP`) khusus proses CLI Agent, dev server, dan build (bukan aplikasi GUI IDE).
  2. *Jalur 1 (kabel tetap tersambung)*: verifikasi Identity Marker → lanjutkan (`SIGCONT`) otomatis.
  3. *Jalur 2 (terputus saat tidur, dicolok sebelum layar dibuka)*: deteksi keutuhan mount instance; lanjutkan bila utuh, atau tandai pemegang lama usang + verifikasi volume + pulihkan lewat Checkpoint & Resume Point.
  4. *Jalur 3 (layar dibuka dulu, kabel baru dicolok setelah bangun)*: tahan/blokir penulisan ke jalur kosong saat bangun, lalu otomatis verifikasi volume & sajikan pemulihan 1-klik saat SSD dicolok kembali.
- Antarmuka lengkap **ProDock**: Menu Bar Popover ringkas + Main Workspace Window (`NavigationSplitView` 5 modul) + Onboarding pre-flight `git`/`gh` + Light & Dark Mode + pintasan papan ketik.
- Dokumentasi sistem visual (`DESIGN.md`) dan pemeriksaan akhir `/impeccable`.

### Release Criteria
- [ ] Unit test membuktikan pembuatan **Checkpoint** pada ref Git tersembunyi meninggalkan `git status` dan riwayat cabang utama 100% tidak berubah.
- [ ] State-machine test lulus untuk ketiga jalur Sleep Guard (stay-connected, reconnect-before-wake, reconnect-after-wake) dan memastikan aplikasi GUI tidak pernah menerima `SIGSTOP`.
- [ ] Seluruh 5 modul Main Workspace Window dan Menu Bar Popover terverifikasi pada Light Mode dan Dark Mode tanpa clipping, tanpa kontrol palsu non-native, dan seluruh aksi utama berfungsi nyata.

---

## Backlog (Di Luar `v0.6`)

- Lokalisasi penuh antarmuka Bahasa Inggris (`en`) berdampingan dengan Bahasa Indonesia (`id`).
- Antarmuka backup terenkripsi independen terjadwal (mengintegrasikan `devssd backup` atau arsip terenkripsi universal).
- Dukungan forge Git tambahan di luar GitHub (`glab` / GitLab).
- Pembacaan telemetri SMART/TBW fisik bila enclosure Thunderbolt/USB4 mendukung passthrough `smartctl`.
