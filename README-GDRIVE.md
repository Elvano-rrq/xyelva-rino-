# Cadangan Google Drive — kalau akun GitHub ke-suspend

## Idenya

State sesi (`C:\Persist`, termasuk kode solver di `C:\Persist\Solver\`)
sudah disimpan ke GitHub Release `xyrdp-state-latest`. Masalahnya: kalau
akun GitHub yang punya repo itu ke-suspend, Release itu ikut tidak bisa
diakses.

Patch ini menyimpan **salinan terenkripsi yang sama** (`xyrdp-state.*.enc`,
AES-256, kunci dari `RDP_PASSWORD`) ke folder Google Drive pribadimu.
Google tidak bisa membaca isinya. Kalau akun GitHub lama mati, kamu buat
repo baru dari template ini, isi secret Drive yang sama + `RDP_PASSWORD`
yang **sama**, jalankan workflow — restore akan mencoba GitHub dulu
(kosong), lalu mengambil arsip terakhir dari Drive.

## Yang berubah

| File | Perubahan |
|---|---|
| `scripts/gdrive-sync.py` | **Baru.** Inti sinkronisasi (Python + rclone + service account). Upload / download, throttle, tidak pernah mencetak isi service-account JSON. |
| `scripts/gdrive-sync.ps1` | **Baru.** Wrapper PowerShell untuk script Python di atas. |
| `scripts/persist-state.ps1` | Setelah upload GitHub berhasil, upload juga ke Drive. Checkpoint (tiap 4 menit) max 1x/jam; simpan akhir sesi selalu dipaksa. Kalau Drive belum dikonfigurasi, dilewati diam-diam. |
| `scripts/restore-state.ps1` | Kalau Release GitHub tidak bisa dibaca / kosong, download dari Drive sebelum menyerah. Dekripsi + pulihkan pakai jalur yang sama. |
| `.github/workflows/rdp-6h.yml` | Input baru `gdrive` (default `ya`), env `GDRIVE_*` dari Secrets, ikut diteruskan saat auto-renew. |

## Setup (sekali saja, ~10 menit)

### 1. Service account di Google Cloud

1. Buka [console.cloud.google.com](https://console.cloud.google.com) > buat project baru (misal `xyrdp-backup`).
2. **APIs & Services > Library** > cari **Google Drive API** > **Enable**.
3. **IAM & Admin > Service Accounts** > **Create service account** > nama `xyrdp-backup` > **Create and continue** (role boleh dikosongkan) > **Done**.
4. Klik service account itu > **Keys** > **Add key** > **Create new key** > **JSON** > download. File ini **rahasia** — jangan di-commit ke repo, jangan dikirim ke siapa pun.

### 2. Folder Drive

1. Di Google Drive akun pribadimu, buat folder baru, misal `XyRDP-Backup`.
2. Klik kanan folder > **Share** > tambahkan email service account
   (`...@<project>.iam.gserviceaccount.com`) sebagai **Editor**.
3. Salin **Folder ID** dari URL: `drive.google.com/drive/folders/<ID INI>`.

### 3. Secrets di repo GitHub

Repo RDP-mu > **Settings > Secrets and variables > Actions** > **New repository secret**:

| Nama secret | Isi |
|---|---|
| `GDRIVE_SA_JSON_B64` | Base64 dari isi file JSON service account |
| `GDRIVE_FOLDER_ID` | Folder ID dari langkah 2 |

Cara bikin Base64 (PowerShell di Windows):

```powershell
$json = Get-Content 'C:\path\ke\service-account.json' -Raw
[Convert]::ToBase64String([Text.Encoding]::UTF8.GetBytes($json))
```

Salin hasilnya (satu baris panjang) ke secret `GDRIVE_SA_JSON_B64`.
Alternatif: isi secret `GDRIVE_SA_JSON` dengan isi JSON mentah — tapi
Base64 lebih aman dari masalah newline saat paste.

### 4. Jalankan & cek

1. Jalankan workflow dengan `gdrive: ya` (default).
2. Di log step persist / akhir sesi, cari baris `gdrive:`:
   - `GDRIVE_OK: 1 file, 123.4 MB` — berhasil.
   - `GDRIVE_SKIP: ...` — belum dikonfigurasi / masih dalam throttle 60 menit.
   - `GDRIVE_FAIL: ...` — baca pesannya (paling sering: folder belum di-share ke service account, atau Folder ID salah).
3. Buka folder Drive-mu: file `xyrdp-state.7z.enc` (atau `.zip.enc`) harus
   ada dengan ukuran yang masuk akal.

## Cara ambil data dengan akun GitHub lain

1. Buat repo baru dari template ini (akun GitHub baru).
2. Isi secret yang sama: `RDP_PASSWORD` (harus **SAMA PERSIS** dengan repo
   lama — kunci enkripsi arsip diturunkan dari password ini),
   `TAILSCALE_AUTH_KEY`, `GDRIVE_SA_JSON_B64`, `GDRIVE_FOLDER_ID`.
3. Jalankan workflow. Di log `restore-state.ps1` akan ada:
   `Tidak ada state di GitHub Release — coba Google Drive...` lalu
   `State diambil dari Google Drive: xyrdp-state.7z.enc`.
4. Masuk RDP — `C:\Persist\Solver\` dan file lainmu sudah kembali.

Cara manual (darurat, tanpa restore otomatis): download file `.enc` dari
Drive, lalu dekripsi dengan kunci `XyRDP-Persist-<user>-<RDP_PASSWORD>`
(PBKDF2 20000x, AES-256-CBC, header `XYST01` + salt 16 byte) — tapi cara
repo-baru di atas jauh lebih gampang, pakai itu dulu.

## Batas & hal yang jujur

- **Lag backup Drive:** checkpoint tiap 4 menit ke Drive dibatasi max
  1x/jam (supaya tidak spam upload ratusan MB). Simpan akhir sesi selalu
  di-upload. Jadi salinan Drive bisa tertinggal max ~1 jam dari GitHub —
  atau sampai sesi berakhir. Kalau sesi mati mendadak (runner dimatikan
  paksa), salinan Drive terakhir adalah checkpoint terakhir dalam 1 jam
  itu, bukan menit terakhir.
- **Kuota Drive:** akun gratis 15 GB. Arsip state bisa sampai 5,4 GB
  (batas `persist-state.ps1`), jadi satu arsip besar bisa makan sepertiga
  kuota. Cek ukuran di folder Drive / `C:\Persist\System\last-gdrive-backup.json`.
  Hanya file terbaru yang disimpan — file lama dengan nama `xyrdp-state.*`
  dihapus dulu sebelum upload baru.
- **Kuota service account:** file yang di-upload service account ke folder
  yang kamu share umumnya dihitung ke kuota pemilik folder, tapi ini
  perilaku Google yang bisa berubah. Tes upload pertama dan cek file
  muncul + ukurannya benar. Kalau gagal karena kuota, alternatifnya
  Shared Drive (Google Workspace) atau ganti ke autentikasi OAuth akun
  pribadimu — itu belum dibuat di patch ini.
- **rclone:** diunduh otomatis dari `downloads.rclone.org` sekali per sesi
  (~20 MB) ke `C:\XyRDP\tools\rclone\`. Kalau download itu diblokir di
  runner, backup Drive gagal tapi backup GitHub tetap jalan.
- **Belum dites live.** Logika Python-nya dites offline dengan rclone
  palsu (upload, download, skip, throttle). Upload/download Drive asli
  butuh service account + secret punyamu — tes pertama wajib dicek log
  `GDRIVE_OK`-nya.
- **Jangan ganti `RDP_PASSWORD` sembarangan.** Backup lama (GitHub maupun
  Drive) tidak bisa dibuka kalau password diganti — restore akan mencoba
  kunci lama berbasis nama repo sebagai fallback, tapi itu hanya menolong
  kalau password lama memang tidak dipakai.
