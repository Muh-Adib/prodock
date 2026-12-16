---
status: accepted
---

# Universal Storage Pool dan Workspace Projection Berbasis Repo Index

Untuk mendukung semua pengguna macOS (baik disk internal saja maupun banyak SSD eksternal) tanpa mematahkan path kerja di IDE dan AI coding agent, setiap Workspace Root tetap berupa direktori nyata di disk internal sementara Project pada Storage Pool eksternal diproyeksikan sebagai Workspace Projection yang disinkronkan dari Repo Index lokal.

## Considered Options

- **Dipilih — Workspace Root nyata + Workspace Projection + Repo Index offline**: Proyek internal dan multi-SSD hidup berdampingan pada satu Workspace Root yang dapat dikonfigurasi siapa saja, path agen lama tetap kompatibel, dan metadata proyek tetap dapat dicari saat SSD dilepas.
- **Ditolak — Mengganti seluruh Workspace Root menjadi satu symlink**: Tidak dapat mencampur proyek internal dan banyak SSD sekaligus.
- **Ditolak — Namespace terpisah per disk (`~/Code/ssd1`, `~/Code/ssd2`)**: Memaksa pengguna dan semua agen mengubah path proyek setiap kali proyek dipindahkan antar Storage Pool.

## Consequences

- Diperlukan mekanisme deteksi Projection Conflict (menolak menimpa folder/berkas berisi data, hanya auto-heal tautan hilang atau berkas kosong 0-byte).
- Repo Index harus selalu tinggal di disk internal agar tetap tersedia secara offline.
