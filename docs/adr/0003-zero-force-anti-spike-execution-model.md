---
status: accepted
---

# Model Eksekusi Zero-Force dan Serialisasi Anti-Spike

Seluruh operasi pelepasan volume, penghentian proses, dan pemeliharaan latar belakang secara ketat melarang flag `-force` dan sinyal `SIGKILL`, serta menjalankan tugas berat (indexing, pemindaian artefak, pembersihan, compacting sparsebundle) secara serial dengan prioritas CPU/I/O rendah melalui satu I/O Budget terpusat.

## Considered Options

- **Dipilih — Zero-force + SIGTERM terkonfirmasi + antrean latar belakang serial berprioritas rendah**: Menjamin tidak ada penulisan terpotong di tengah sesi coding multi-agen maupun badai I/O pada enclosure USB/NVMe.
- **Ditolak — Menyediakan tombol Force Eject / `kill -9`**: Berisiko merusak metadata APFS sparsebundle dan ExFAT host saat buffer belum di-flush.
- **Ditolak — Pemindaian paralel agresif untuk semua proyek sekaligus**: Memicu lonjakan suhu, CPU, dan latensi disk yang mengganggu agen coding aktif.

## Consequences

- Jika proses sistem yang dilindungi menahan SSD, pengguna harus menutupnya secara sadar sebelum Safe Eject berhasil.
- Operasi indeks dan pemindaian artefak skala besar berjalan bertahap di latar belakang dengan progres jelas alih-alih instan dengan lonjakan beban.
