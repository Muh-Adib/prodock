---
status: accepted
---

# Sleep Guard via Sync, Checkpoint Tersembunyi, dan Holder Suspension

Karena macOS hanya memberi waktu beberapa detik saat layar ditutup sebelum sistem tidur, ProDock tidak mencoba Safe Eject paksa saat sleep. Sebagai gantinya, Sleep Guard menjalankan `sync`, membuat Checkpoint pada ref Git tersembunyi (tanpa menyentuh working tree atau riwayat branch), lalu menerapkan Holder Suspension hanya pada proses CLI Agent, dev server, dan build (bukan aplikasi GUI seperti IDE). Saat bangun, ProDock menangani ketiga jalur pemulihan: kabel tetap tersambung (lanjutkan proses langsung), kabel terputus lalu dicolok sebelum layar dibuka, maupun layar dibuka lebih dulu baru kabel dicolok kembali.

## Considered Options

- **Dipilih — Sync + Checkpoint Git tersembunyi + Holder Suspension CLI-only + deteksi mount-instance saat bangun**: Muat dalam jendela waktu sleep macOS, menjaga konsistensi berkas SSD, tidak membekukan UI/IDE, dan tetap menyediakan jalur pemulihan bersih baik saat reconnect sebelum maupun sesudah bangun.
- **Ditolak — Force-eject otomatis saat lid ditutup**: Berisiko merusak APFS Backing Image dan host ExFAT serta menghilangkan pekerjaan proses yang sedang menulis.
- **Ditolak — Menangguhkan aplikasi GUI (IDE/editor)**: Menyebabkan aplikasi macOS tampak hang dan dapat mengganggu autosave bawaan IDE.

## Consequences

- Bila terjadi Unplanned Detach selama sleep, proses CLI yang memegang mount lama tidak dapat dilanjutkan secara kernel; ProDock menandainya usang, mencegah penulisan ke jalur kosong, memverifikasi volume begitu SSD dicolok ulang, dan memulihkan konteks lewat Checkpoint + Resume Point.
