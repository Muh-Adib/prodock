# ProDock — Panduan Kerja Agen

Satu pintu masuk **Project Context** untuk repositori **ProDock** (mengikuti ADR-0004). Baca dokumen rujukan sesuai kebutuhan agar hemat **Context Budget**.

## Dokumen Rujukan
- [PRODUCT.md](./PRODUCT.md) — Tujuan produk, audiens, prinsip, dan batasan.
- [GLOSSARY.md](./GLOSSARY.md) — 36 istilah domain kanonik (gunakan istilah ini secara konsisten).
- [ROADMAP.md](./ROADMAP.md) — Milestone, Release Criteria terukur, dan Backlog.
- [docs/adr/](./docs/adr/) — Keputusan arsitektur yang sudah dikunci (`0001`–`0006`).

## Aturan Keras Repositori
1. **Zero-Force**: dilarang keras memakai `-force` pada `hdiutil detach` / `diskutil eject` atau `SIGKILL` (`kill -9`).
2. **Privasi Konteks**: `Resume Point` dan `Agent Session` tidak pernah di-commit ke Git; `Debug Log` tidak pernah mencatat token atau rahasia.
3. **Batas Lingkup**: kerjakan hanya item pada Milestone aktif di `ROADMAP.md`; temuan di luar lingkup dicatat ke Backlog.
4. **Disk Internal**: source code, indeks, dan state ProDock selalu tinggal di disk internal agar tetap berjalan saat SSD eksternal dilepas.

## Perintah Build & Verifikasi
- Unit test (CommandLineTools tanpa Xcode penuh):
  ```zsh
  swift test -Xswiftc -plugin-path -Xswiftc /Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing -Xswiftc -load-resolved-plugin -Xswiftc /Library/Developer/CommandLineTools/usr/lib/swift/host/plugins/testing/libTestingMacros.dylib\#TestingMacros
  ```
- Build & pasang bundle `.app`:
  ```zsh
  ./scripts/build-app.sh
  ```
