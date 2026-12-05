# CodeGlass

Editor kode mini untuk Android bergaya **liquid glass** (Flutter).

## Fitur
- **Tab bar liquid glass** (Home · Proyek · Asisten AI). Tekan lama lalu geser untuk berpindah tab; di dalam proyek muncul tab **Keluar**.
- **Asisten AI** (API enrai, model Chatgpt / Deepseek / GLM): ceritakan proyek yang diinginkan, AI membuat semua file lalu tombol *Buka proyek*. Saat proyek terbuka, AI bisa mengubahnya.
- **Izin akses file HP**: proyek disimpan di `/storage/emulated/0/CodeGlass/Proyek` (Android 11+ lewat "Akses semua file").
- Bar simbol ringkas + tombol grid 4 kotak untuk menampilkan semua simbol.
- Tampilan abu-hitam netral tanpa blur berat (ringan & mulus), font Plus Jakarta Sans (UI) & JetBrains Mono (kode).
- Proyek **Website** (HTML + folder css/js/gambar) dengan **preview** langsung (tombol ▶ atau menu → "Preview website").
- Menjalankan **JavaScript / Node.js** (mode browser: `console`, `process`, `require('util'|'events')`) dan **Python** (Pyodide, butuh internet sekali).
- **Cek syntax error**: JS/Node (parser asli WebView), Python (Pyodide; fallback pemeriksaan dasar offline), JSON, CSS, HTML (tag + `<script>` inline).
- Cek otomatis saat mengetik, tombol cek manual, dan "Cek semua file".
- Pohon file dengan folder: buat/ganti nama/hapus (tekan lama), impor & ekspor **ZIP**.
- Syntax highlight, nomor baris, baris error ditandai merah, bar simbol cepat.

## Build APK lewat GitHub
1. Ekstrak zip ini, upload **semua isinya** ke repo GitHub baru (pastikan folder `.github` ikut).
2. Buka tab **Actions** → workflow **Build APK** (jalan otomatis saat push, atau klik *Run workflow*).
3. Setelah hijau, unduh `CodeGlass-apk` dari bagian **Artifacts**.
4. Buat tag `v1.0.0` untuk otomatis membuat GitHub Release berisi APK.

Folder `android/` dibuat otomatis oleh workflow (`flutter create`) dan izin INTERNET ditambahkan otomatis.

## Memakai Asisten AI
- API key sudah tertanam di aplikasi (`lib/config.dart`), tidak ada input key di UI.
- Tab **Asisten AI** → ikon pengaturan → pilih model (daftar diambil dari `GET /v1/models`) → Simpan.
- Ganti key saat build tanpa edit kode: `flutter build apk --release --dart-define=ENRAI_API_KEY=sk-enrai-...`
- Batas server: 20 permintaan/menit per key. Jaga repo tetap **private** karena key ada di source.

## Build App (APK lewat GitHub Actions)
1. Tab **Build** → ikon pengaturan: tempel token GitHub (classic, izin `repo` + `workflow`) → divalidasi otomatis → pilih repository → upload `build.yml` → **Simpan** (file dikirim ke `.github/workflows/build.yml`).
2. Isi URL website, foto icon, package name, dan nama aplikasi → **Mulai Build**.
3. Aplikasi mengirim `build-config.json` (+ `icon.png`) ke repo, memantau GitHub Actions, lalu mengunduh & mengekstrak artifact. Bila gagal, log error ditampilkan dan bisa diunduh; bila berhasil, file APK bisa diunduh.
4. `build.yml` kamu membaca `build-config.json` (url, package, name, icon) dan harus mengunggah APK lewat `actions/upload-artifact`.

## Notifikasi
Izin notifikasi diminta saat pertama dibuka. Notifikasi muncul saat Asisten AI selesai/gagal dan saat build selesai/gagal (aplikasi harus masih berjalan di latar belakang).

## Batasan
- Font diunduh sekali dari Google Fonts lalu di-cache; saat pertama kali offline dipakai font sistem.
- Node.js asli tidak ada di Android; kode dijalankan di mesin JS WebView (modul seperti `fs`/`http` belum tersedia).
- `input()` Python tidak didukung. Package Python via Pyodide diunduh dari CDN.
- Highlight komentar/string multi-baris hanya per baris.
