---
status: accepted
---

# Per-Volume Co-located Package Store untuk Mencegah Write Amplification

Setiap Storage Pool berformat APFS memiliki Package Store sendiri untuk `bun`, `pnpm`, dan `npm` daripada memaksakan satu store tunggal di disk internal atau di satu SSD utama. Keputusan ini memungkinkan APFS copy-on-write clone dan hardlink berjalan instan di dalam volume yang sama, mempercepat instalasi secara drastis, serta memangkas write amplification yang memperpendek umur SSD.

## Considered Options

- **Dipilih — Satu Package Store per Storage Pool APFS + kebijakan pruning terukur**: Instalasi pada disk internal tetap berjalan saat SSD dicabut, dan instalasi pada SSD eksternal tidak menyalin ulang gigabyte data lintas USB.
- **Ditolak — Satu Central Store di SSD eksternal**: Menghemat ruang internal secara maksimal tetapi memutus kemampuan install di proyek lokal ketika SSD sedang dilepas.
- **Ditolak — Membiarkan store default di disk internal**: Memicu penyalinan fisik penuh lintas volume setiap kali menginstal dependensi di SSD eksternal, menyebabkan lonjakan I/O dan keausan tulis tinggi.

## Consequences

- Paket populer yang dipakai di dua Storage Pool berbeda dapat tersimpan sekali di masing-masing Pool; hal ini diimbangi oleh fitur pruning kuota/usia agar ukuran store tetap terkendali.
- Aplikasi perlu menyediakan manajemen konfigurasi environment/rc yang transparan dan mudah dikembalikan (reversible) per Workspace Root / Storage Pool.
