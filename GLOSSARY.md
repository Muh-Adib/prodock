# ProDock Domain

Pengelolaan penyimpanan pengembangan lokal dan eksternal, konteks lintas AI coding agent, arah pengembangan proyek, serta perlindungan SSD untuk alur kerja multi-agen.

## Storage & Volumes

**Physical Drive**:
Perangkat keras penyimpanan yang terhubung ke komputer, baik drive internal maupun SSD eksternal.
_Avoid_: Disk, hardware, USB, perangkat

**Storage Pool**:
Volume sistem berkas yang dikelola aplikasi sebagai rumah repositori dan Package Store, baik internal maupun eksternal.
_Avoid_: SSD, drive, partisi, target disk

**Backing Image**:
Berkas image sistem berkas (seperti APFS sparsebundle) di atas Physical Drive non-APFS yang menyediakan Storage Pool berfitur APFS penuh.
_Avoid_: Virtual disk, container file, bundle

**Identity Marker**:
Identitas permanen berbasis UUID volume dan partisi yang memastikan Storage Pool yang terpasang adalah volume yang benar.
_Avoid_: Nama volume, label disk

## Workspaces & Repositories

**Workspace Root**:
Direktori induk pilihan pengguna sebagai titik akses terpadu seluruh proyeknya, terlepas dari Storage Pool tempat proyek disimpan.
_Avoid_: Folder Code, root dir, home folder

**Project**:
Satu repositori Git beserta seluruh worktree-nya yang terdaftar dalam indeks dan dimiliki oleh tepat satu Storage Pool.
_Avoid_: Repo, app, folder kerja, codebase

**Project Group**:
Direktori non-Git yang menghimpun beberapa Project terkait beserta aset pendukung bersama, tanpa Roadmap atau Release Criteria sendiri.
_Avoid_: Monorepo palsu, folder induk, workspace grup

**Workspace Projection**:
Tautan simbolik terkelola di Workspace Root yang mengarah ke lokasi fisik sebuah Project di Storage Pool eksternal.
_Avoid_: Shortcut, alias manual, link sementara

**Repo Index**:
Katalog metadata Project di penyimpanan internal yang tetap dapat dicari saat Storage Pool eksternal tidak terhubung.
_Avoid_: Cache repo, daftar TSV, registry statis

**Stray Item**:
Direktori atau berkas tak terdaftar di Workspace Root atau Storage Pool di luar kebijakan proyek.
_Avoid_: Sampah, file nyasar, untracked folder

**Projection Conflict**:
Kondisi ketika jalur Workspace Projection ditempati direktori atau berkas berisi data nyata, bukan tautan simbolik yang diharapkan.
_Avoid_: Symlink rusak, error link, tabrakan

## Agents & Handoff

**Agent**:
Asisten coding berbasis AI yang dijalankan pengguna untuk mengerjakan sebuah Project, seperti Claude Code, Codex, Antigravity, Termul, atau OpenCode.
_Avoid_: Bot, AI, model, tool

**Agent Session**:
Riwayat percakapan dan kerja mentah milik satu Agent, tersimpan di folder privat Agent itu dan tidak dibaca langsung oleh Agent lain.
_Avoid_: Chat, konteks, history, thread

**Session Archive**:
Penyimpanan dingin bagi Agent Session lama di Storage Pool yang tetap terindeks ringan agar potongan konteks lama dapat diambil tepat sasaran saat diperlukan.
_Avoid_: Backup chat, log lama, cold storage

**Project Context**:
Pengetahuan jangka panjang sebuah Project yang netral terhadap Agent, mencakup model domain, keputusan arsitektur, Roadmap, dan Release Criteria.
_Avoid_: Docs, prompt, memory, panduan

**Resume Point**:
Ringkasan posisi kerja terakhir sebuah Project — tugas aktif, hasil selesai, langkah berikutnya, dan bukti verifikasi — yang memungkinkan Agent lain meneruskan pekerjaan secara instan meski Agent sebelumnya berhenti mendadak.
_Avoid_: State, status, checkpoint, catatan sesi

**Context Budget**:
Batas ukuran dan pelapisan informasi yang dimuat saat Handoff agar Agent baru tetap tajam dan patuh standar tanpa membebani jendela konteksnya.
_Avoid_: Token limit, prompt size, kompresi

**Handoff**:
Peralihan pekerjaan sebuah Project dari satu Agent ke Agent lain dengan memuat Project Context dan Resume Point dalam Context Budget, tanpa pengguna mengulang penjelasan.
_Avoid_: Ganti agen, switch, transfer

## Direction & Release

**Roadmap**:
Urutan Milestone yang disepakati untuk sebuah Project.
_Avoid_: Rencana, plan, todo list

**Milestone**:
Target rilis bernama di dalam Roadmap yang dibatasi oleh Release Criteria.
_Avoid_: Sprint, fase, versi

**Release Criteria**:
Syarat terukur yang semuanya harus terbukti terpenuhi sebelum sebuah Milestone dinyatakan rilis.
_Avoid_: DoD, checklist, target

**Backlog**:
Kumpulan temuan dan ide yang belum diputuskan masuk Milestone mana pun.
_Avoid_: Wishlist, parking lot, icebox

**Scope Drift**:
Pekerjaan yang masuk ke Milestone aktif tanpa tercantum di Roadmap atau Release Criteria-nya.
_Avoid_: Scope creep, melebar, out of scope

## Caches & Artifacts

**Package Store**:
Gudang paket bersama milik package manager (`bun`, `pnpm`, `npm`, dsb.) yang ditempatkan se-volume dengan Storage Pool agar instalasi hemat-tulis.
_Avoid_: Global cache, folder cache, node cache

**Build Artifact**:
Direktori hasil instalasi atau kompilasi yang dapat dibentuk ulang dari kode sumber dan lockfile, seperti `node_modules`, `.next`, `dist`, atau `target`.
_Avoid_: Cache, file sementara, junk file

**Stale Project**:
Project yang melewati ambang usia tidak tersentuh (bawaan 30 hari, dapat diatur pengguna) berdasarkan aktivitas commit, perubahan berkas non-artefak, atau Agent Session, sehingga Build Artifact-nya menjadi kandidat Reclaimable Space.
_Avoid_: Repo basi, repo mati, inactive

**Reclaimable Space**:
Kapasitas yang dapat dibebaskan dengan aman melalui pembersihan Build Artifact, pemangkasan Package Store, atau pemadatan Backing Image.
_Avoid_: Disk kosong, sampah disk

## Safety & Longevity

**Active Holder**:
Proses pengguna, Agent, atau Writer Lock yang sedang memegang berkas terbuka atau direktori kerja di dalam sebuah Storage Pool.
_Avoid_: Blocker, aplikasi nyangkut, task aktif

**Writer Lock**:
Tanda kepemilikan kerja sementara per Project yang mencegah beberapa Agent menulis atau melepas Storage Pool bersamaan.
_Avoid_: File lock, mutex

**Maintenance Freeze**:
Status sebuah Storage Pool yang memblokir pekerjaan baru dan mencegah pemasangan otomatis tanpa melepas perangkat kerasnya.
_Avoid_: Mode jeda, lock disk, pause

**Safe Eject**:
Pelepasan Storage Pool yang hanya berhasil bila nol Active Holder tersisa, buffer tulis sudah disinkronkan, dan tanpa pemaksaan.
_Avoid_: Unmount, cabut disk, force eject

**Unplanned Detach**:
Terputusnya Storage Pool tanpa Safe Eject, misalnya kabel SSD tercabut saat berpindah lokasi.
_Avoid_: Cabut paksa, disconnect, crash

**Sleep Guard**:
Perlindungan otomatis saat Mac akan tidur (misalnya layar ditutup) yang mengamankan pekerjaan yang bergantung pada Storage Pool eksternal agar bisa dilanjutkan saat Mac bangun maupun saat SSD dicolok kembali.
_Avoid_: Auto-eject, lid protection, pause

**Holder Suspension**:
Penangguhan sementara proses latar belakang (CLI Agent, dev server, build) yang memegang Storage Pool saat Mac akan tidur, tanpa menangguhkan aplikasi antarmuka grafis.
_Avoid_: Freeze, pause app, kill

**Checkpoint**:
Potret aman atas perubahan belum tersimpan di dalam sebuah Project sebelum Mac tidur atau berisiko Unplanned Detach, tanpa mengubah berkas kerja maupun riwayat cabang.
_Avoid_: WIP commit, stash manual, snapshot disk

**I/O Budget**:
Batas prioritas dan serialisasi operasi berat latar belakang untuk mencegah lonjakan beban dan menekan keausan tulis SSD.
_Avoid_: Rate limit, throttle, queue

**Project Registry**:
Manifest ringan (`~/.prodock/registry.json`) yang menyimpan lokasi fisik terkini, Storage Pool, status `ONLINE`/`OFFLINE`, cabang aktif, dan path Resume Point lokal agar Agent menemukan Project tanpa bergantung pada symlink statis.
_Avoid_: Database repo, shortcut global

**Projection Mode**:
Strategi penemuan Project dari Workspace Root: **Registry-Only** (bawaan, bebas *dangling symlink*), **Eject-Clean Symlink** (symlink dibuat saat mount dan dibersihkan otomatis saat Safe Eject), atau **Static Symlink** (mode legacy).
_Avoid_: Sync mode, mount style

**Agent Scratch Radar**:
Pemindai folder scratch privat milik AI coding agent (seperti `~/.gemini/antigravity/scratch`, worktree Claude/Codex, dan Troupe) untuk menampakkan sumber daya tersembunyi serta mengadopsinya ke Storage Pool secara aman.
_Avoid_: Cleaner folder agent, sampah scratch
