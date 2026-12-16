# Product

<!-- impeccable:product-schema 1 -->

## Platform

adaptive

## Users

Developer macOS — terutama pengguna Mac dengan penyimpanan internal terbatas (256 GB–512 GB) yang mengelola banyak repositori Git, bergantian memakai beberapa AI coding agent pada satu proyek, dan bekerja hanya di disk internal maupun dengan satu atau lebih SSD eksternal. Mereka sering menutup layar laptop saat berpindah lokasi.

## Product Purpose

ProDock membuat pengembangan lokal multi-agen menjadi terarah, terukur, dan hemat sumber daya. Ada empat tugas inti:

1. **Penyimpanan & Kebersihan**: semua repositori boleh tinggal di SSD eksternal namun tetap terbaca rapi dari disk internal tanpa error; Package Store `bun`/`npm`/`pnpm` dan Build Artifact basi dirapikan agar disk internal tidak penuh dan umur SSD panjang.
2. **Konteks Lintas Agen yang Ringan & Tahan Gagal**: saat berganti agen (bahkan bila agen sebelumnya berhenti mendadak sebelum sempat menulis catatan), agen baru cukup diberi perintah "teruskan" dan langsung memperoleh Project Context + Resume Point yang ringkas dalam Context Budget terukur, dengan akses terarah ke Session Archive bila ada detail yang tertinggal.
3. **Arah Pengembangan Terukur**: setiap Project (satu repositori Git) memiliki Roadmap, Milestone, dan Release Criteria yang jelas serta terlacak ke GitHub lewat `gh`, sehingga pengembangan tidak melebar tanpa arah.
4. **Keamanan SSD & Tutup Layar**: tidak ada korupsi data dan tidak ada pekerjaan hilang, baik saat layar ditutup dengan kabel tetap tersambung, saat kabel terputus di perjalanan lalu dicolok sebelum layar dibuka, maupun saat layar dibuka lebih dulu baru kabel dicolok kembali.

Keberhasilan diukur dari: disk internal tetap lega dan terukur; pergantian agen tidak mengulang konteks dan tidak membebani jendela konteks; setiap Milestone punya Release Criteria yang terbukti; nol symlink rusak diam-diam; setiap Safe Eject tanpa `-force`; dan pekerjaan selalu dapat dilanjutkan pasca-sleep atau Unplanned Detach.

## Positioning

Alat native macOS yang menyatukan penyimpanan repositori lintas Storage Pool, Handoff konteks berlapis lintas AI coding agent (dengan Resume Point deterministik cadangan), Roadmap dan Release Criteria terintegrasi `gh`, serta Sleep Guard tahan-cabut untuk SSD eksternal dalam satu sistem terpadu.

## Operating Context

- macOS 14+, native Swift/SwiftUI + AppKit + DiskArbitration. Bentuk: **Menu Bar** (aksi cepat 1 klik) + **Main Workspace Window** (5 modul: Drives & Guard, Repos & Projections, Cache & Artifacts, Context & Roadmap, SSD Health & Anti-Spike).
- Dependensi sistem wajib: **`git`** dan **`gh` (GitHub CLI)** sebagai tracer tool repositori (remote, issue, PR, Milestone, dan rilis).
- Dipakai berdampingan dengan terminal, IDE, serta berbagai Agent (Claude Code, Codex, Antigravity, Termul, OpenCode, dsb.) yang sering membuka berkas/cwd serentak di dalam repositori.
- Universal lintas Mac tanpa bergantung pada path pribadi pengguna; setup `~/.devssd` lama didukung hanya sebagai adaptor migrasi opsional.

## Capabilities and Constraints

- **Universal Storage Pools**: disk internal saja, atau 1+ SSD eksternal (APFS/ExFAT/HFS+ langsung, atau APFS Backing Image di atas drive non-APFS).
- **Batas Project & Workspace Projection**: tepat satu **Project = satu repositori Git** (semua worktree berbagi satu Project Context dan Roadmap); wadah non-Git berisi beberapa repo disebut **Project Group** tanpa Roadmap sendiri. Proyek eksternal diproyeksikan ke Workspace Root via satu Workspace Projection per Project dengan auto-heal non-destruktif dan deteksi Projection Conflict.
- **Package Store per Volume & Kebersihan Artefak**: store `bun`/`npm`/`pnpm` ditempatkan per volume APFS untuk memaksimalkan APFS copy-on-write clone dan menekan write amplification; pembersihan Build Artifact selalu menampilkan pratinjau Reclaimable Space.
- **Stale Project**: ambang bawaan **30 hari** tidak tersentuh (dapat diatur pengguna global maupun per Project). "Tersentuh" dihitung dari waktu terbaru commit Git, perubahan berkas non-artefak, atau aktivitas Agent Session (pembacaan pasif oleh Finder/Spotlight/indexer tidak dihitung).
- **Konteks Lintas Agen Berlapis**:
  - **Project Context** di-commit dalam repo lewat satu pintu masuk (`AGENTS.md`; `CLAUDE.md`/`GEMINI.md` hanya penunjuk).
  - **Resume Point** bersifat lokal per Mac (tidak pernah di-commit agar bebas risiko rahasia), tersimpan di disk internal dan dicerminkan ke berkas yang di-gitignore di repo. Agen menulis Resume Point di akhir giliran; bila agen berhenti mendadak sebelum menulis, ProDock membangkitkan Resume Point cadangan secara deterministik tanpa LLM (dari status Git, diff ringkas, Milestone aktif, Checkpoint terakhir, dan metadata akhir sesi).
  - **Context Budget**: Handoff memuat hanya informasi inti berlapis (bukan dump riwayat mentah) agar hemat konteks namun menjaga standar proyek tetap utuh.
  - **Agent Session & Session Archive**: Agent Session aktif tetap di disk internal; sesi lama dapat diarsipkan ke Storage Pool dengan pratinjau ukuran sambil tetap terindeks ringan di internal untuk pencarian terarah jika konteks terasa hilang.
- **Roadmap, Release Criteria & Tracer `gh`**: sumber kebenaran berkas Roadmap/Release Criteria tetap terbaca offline di dalam repo dan disinkronkan dengan GitHub (issue, PR, Milestone, rilis) melalui `gh` sebagai dependensi wajib.
- **Sleep Guard (3 Jalur Pemulihan)**:
  - Saat Mac akan tidur: `sync` buffer tulis → buat **Checkpoint** Git tersembunyi (tidak mengubah working tree atau riwayat branch) → jalankan **Holder Suspension** hanya pada proses CLI agen/dev server/build (aplikasi GUI seperti IDE tidak ditangguhkan).
  - *Jalur 1 (kabel tetap tersambung)*: saat bangun & Identity Marker cocok, proses dilanjutkan otomatis.
  - *Jalur 2 (terputus saat tidur, dicolok kembali sebelum layar dibuka)*: saat bangun, verifikasi apakah mount lama masih utuh; bila utuh proses dilanjutkan, bila sempat terlepas ProDock menandai pemegang lama usang, memverifikasi volume, dan memulihkan dari Checkpoint + Resume Point.
  - *Jalur 3 (layar dibuka dulu, kabel baru dicolok setelah bangun)*: saat bangun ProDock langsung mendeteksi Storage Pool hilang, mencegah penulisan ke jalur kosong, dan begitu SSD dicolok kembali langsung memverifikasi Identity Marker + kesehatan volume lalu menawarkan pemulihan 1-klik dari Checkpoint + Resume Point.
- **Debug Log Wajib**: setiap operasi (mount, eject, proyeksi, pembersihan, Handoff, `gh` sync, Sleep Guard) menulis log terstruktur yang dapat dicari per Project, Storage Pool, dan waktu; dirotasi otomatis dan tidak pernah mencatat rahasia.
- **Zero-Force & Anti-Spike**: tidak ada `-force` pada detach/eject, tidak ada `SIGKILL`; semua operasi berat diserialisasi melalui I/O Budget berprioritas rendah.

## Brand Commitments

- Nama produk: **ProDock** (keputusan pengguna 2026-12-16; menggantikan prototipe `DevSSD Guard` dan kandidat `RepoDock`/`DiskCraft`).
- Catatan tabrakan nama (fakta): `Medicine-Artificial-Intelligence/ProDock` (toolkit docking protein) dan "Blackmagic Camera ProDock" (aksesori kamera) berada di luar domain developer tools; nama repo/bundle dapat memakai pengenal spesifik seperti `prodock-mac` / `com.<org>.prodock`.
- Bahasa antarmuka utama: Bahasa Indonesia yang ringkas dan teknis-akurat (siap dilokalisasi ke Bahasa Inggris).

## Evidence on Hand

- Prototipe v1 di repo ini (`DevSSDGuardCore` + `DevSSDGuardApp`, 4 unit test lulus).
- Cache package manager di disk internal ~26,1 GB: `~/.bun/install/cache` 7,0 GB, `~/.npm` 9,9 GB, `~/Library/pnpm/store` 7,2 GB, `~/.cache/uv` 1,7 GB, `~/.cargo/registry` 309 MB.
- Agent Session di disk internal ~6,2 GB: `~/.gemini/antigravity/brain` 3,4 GB, `~/.claude/projects` 2,0 GB, Termul `acp-sessions` 435 MB, `~/.codex/sessions` 348 MB, `~/.config/opencode` 62 MB.
- Konvensi konteks repo acuan: proyek multi-file (`AGENTS.md`, `CLAUDE.md`/`GEMINI.md`, `GLOSSARY.md`, `ROADMAP.md`, `docs/adr`).
- Contoh Project Group nyata: wadah multi-repo non-Git (berisi beberapa repo Git + aset bersama).
- `gh` 2.107.0 terpasang & login; Claude Code sudah memiliki hook `Stop`.
- Setelan daya Mac acuan: `hibernatemode 3`, `standby 1`, `disksleep 10`.

## Product Principles

1. **Zero-Force Integrity**: keselamatan data dan umur SSD selalu mengalahkan kecepatan; tidak ada force-eject atau penimpaan diam-diam.
2. **Universal Across Macs, Zero Personal Lock-in**: semua path, Workspace Root, dan Storage Pool dapat diatur siapa saja di atas standar `git` + `gh`.
3. **Agent-Neutral & Fail-Safe Context**: pengetahuan proyek tidak terkunci di satu Agent; Handoff tetap berjalan ringan dalam Context Budget meski Agent sebelumnya berhenti mendadak.
4. **Directed Scope**: pekerjaan baru masuk ke Roadmap atau Backlog lebih dulu, dibatasi Release Criteria agar tidak melebar.
5. **Same-Volume Locality**: repositori dan Package Store sebisa mungkin pada satu volume APFS yang sama.
6. **Offline-First Visibility**: Repo Index, Resume Point, dan indeks Session Archive tetap dapat dibaca saat SSD tidak terhubung.
7. **Traceable by Default**: setiap operasi tercatat pada debug log terstruktur tanpa rahasia untuk pelacakan isu.
8. **Calm & Anti-Spike Execution**: operasi latar belakang dibatasi dan diserialisasi agar sesi coding multi-agen tidak tersendat.
