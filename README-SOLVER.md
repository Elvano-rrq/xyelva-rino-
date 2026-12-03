# Solver Server anti-reset — XyRDP (patch)

Patch ini bikin file solver **tidak hilang** tiap sesi RDP berakhir.
Bukan sulap: XyRDP aslinya SUDAH punya sistem simpan (checkpoint tiap
4 menit + simpan akhir ke Release `xyrdp-state-latest`), patch ini hanya
memastikan solver-mu tinggal di tempat yang ikut disimpan, dan servernya
nyala lagi otomatis di sesi berikutnya.

## Yang berubah dari file aslinya

| File | Perubahan |
|---|---|
| `scripts/solver/server.py` | **Baru.** Server solver stdlib-only (tanpa pip), `GET /health`, `POST /solve`, `GET /jobs`. Job tersimpan di `data/jobs.jsonl`. |
| `scripts/solver/solver_impl.py` | **Baru.** Tempat logika solver-mu: isi `solve(task)`. |
| `scripts/solver/start-solver.ps1` | **Baru.** Start server di background + cek `/health`. |
| `scripts/solver/stop-solver.ps1` | **Baru.** Stop server. |
| `scripts/setup-solver.ps1` | **Baru.** Tiap sesi: buat `C:\Persist\Solver\`, salin kerangka server (hanya file yang belum ada — editanmu tidak tertimpa), firewall, auto-start (Run + Startup), lalu start server. |
| `.github/workflows/rdp-6h.yml` | Input baru `solver` (default `ya`) + `solver_port` (default `8787`), step Setup Solver setelah restore-state, dan keduanya ikut diteruskan saat auto-renew. |
| `scripts/keepalive.ps1` | Tiap 5 menit: kalau `/health` tidak menjawab, restart solver. |

File lain (termasuk `persist-state.ps1` / `restore-state.ps1`) **tidak diubah**.

## Cara pakai

1. Upload isi folder ini sebagai repo RDP-mu (ganti file yang sama namanya),
   atau copy file-file di atas ke repo yang sudah ada.
2. Isi secret seperti biasa: `RDP_PASSWORD` + `TAILSCALE_AUTH_KEY`.
3. Jalankan workflow dengan `solver: ya`, `solver_port: 8787`,
   `perpanjang_otomatis: ya` (ini yang bikin sesi estafet 6 jam berikutnya).
4. Masuk RDP, buka `C:\Persist\Solver\`:
   - `app\server.py` + `app\solver_impl.py` — kodemu
   - `data\jobs.jsonl` — semua job + hasil
   - `logs\server.log` — log server
   - `BACA-SAYA-SOLVER.txt` — petunjuk di dalam VM
5. Edit `app\solver_impl.py`, isi fungsi `solve(task)` dengan logika
   solver aslimu. Simpan, lalu restart server:
   klik kanan `app\stop-solver.ps1` > Run with PowerShell, lalu
   `app\start-solver.ps1`. Atau restart RDP saja — server nyala otomatis.
6. Tes dari HP/PC yang satu tailnet:
   ```
   curl http://<IP-TAILSCALE-VM>:8787/health
   curl -X POST http://<IP-TAILSCALE-VM>:8787/solve \
     -H "Content-Type: application/json" \
     -d '{"type":"echo","input":"halo"}'
   ```
   IP Tailscale berubah tiap sesi — cek di dashboard / `tailscale ip`.

## Kenapa file tidak hilang — alurnya

```
Sesi jalan
  -> kodemu di C:\Persist\Solver\  (BUKAN di Desktop / C:\Users\...)
  -> tiap 4 menit: keepalive checkpoint -> Release xyrdp-state-latest (AES-256)
  -> sesi habis: persist-state simpan final + artifact xyrdp-state (30 hari)
  -> auto-renew dispatch sesi baru
  -> restore-state pulihkan C:\Persist\ utuh
  -> setup-solver: file lama dipertahankan, server di-start lagi
```

## Batas yang wajib diingat (jujur)

- **Total `C:\Persist` max 1200 MB saat backup.** Kalau lewat, SELURUH
  folder Persist dilewati backup. Jangan taruh `venv/`, `node_modules/`,
  model besar, atau dataset di `C:\Persist\Solver\`. Server ini sengaja
  stdlib-only supaya tidak butuh venv. Model besar taruh di
  `C:\Games\Solver-models` + daftarkan di `C:\Persist\persist-apps.txt`
  (itu disimpan terpisah, hanya saat final shutdown).
- **Sesi max 360 menit.** Ini bukan VPS 24/7. Dengan `perpanjang_otomatis:
  ya`, sesi berikutnya di-dispatch otomatis, tapi ada jeda pergantian
  (VM baru, IP Tailscale baru, restore state). Servermu mati sebentar
  tiap pergantian — jangan jadikan ini server produksi yang harus
  100% uptime.
- **Jangan expose ke internet publik.** Server ini tanpa auth secara
  default (hanya lewat Tailscale privat). Kalau mau auth, isi file
  `C:\Persist\Solver\config\token.txt` dengan satu token, lalu client
  wajib kirim header `X-Solver-Token: <token>` untuk `/solve` dan `/jobs`.
  Jangan simpan token/API key di `solver_impl.py` kalau repo publik.
- **Risiko suspend GitHub tetap ada.** Menjalankan server 24/7 berantai
  di GitHub Actions bisa dianggap penyalahgunaan Actions. Pakai sewajarnya,
  dan akun GitHub baru (< 7 hari) tidak di-auto-renew oleh workflow ini.
- **Belum dites live.** Server Python-nya sudah dites lokal
  (`/health`, `/solve`, `/jobs`, persist `jobs.jsonl`), tapi alur
  Windows + restore + auto-renew belum dites live di runner — cek log
  step "Setup Solver Server" di run pertamamu.

## Cadangan Google Drive (kalau akun GitHub ke-suspend)

Selain GitHub Release, state juga bisa dicadangkan ke Google Drive —
lihat `README-GDRIVE.md`. Intinya: isi secret `GDRIVE_SA_JSON_B64` +
`GDRIVE_FOLDER_ID`, jalankan dengan `gdrive: ya`. Kalau akun GitHub lama
mati, buat repo baru + `RDP_PASSWORD` yang sama + secret Drive yang sama,
restore akan ambil arsip terakhir dari Drive. Backup Drive max 1x/jam
saat checkpoint, selalu di-upload saat sesi berakhir.

## Kalau file tetap hilang, cek ini dulu

1. Apakah kodemu benar di `C:\Persist\Solver\app\`, bukan di Desktop?
   File di luar `C:\Persist` memang hilang — itu bawaan XyRDP.
2. Apakah total `C:\Persist` > 1200 MB? Cek log persist-state:
   ada baris `Lewati C:\Persist (... MB > batas 1200 MB)`.
3. Apakah checkpoint sempat jalan? Cek `C:\Persist\System\last-cloud-save.json`
   (waktu simpan terakhir) dan Release `xyrdp-state-latest` di repo-mu.
4. Apakah `RDP_PASSWORD` diganti di tengah jalan? Kunci enkripsi backup
   diturunkan dari password itu — ganti password = backup lama tidak bisa
   dibuka restore (restore akan coba kunci lama repo sebagai fallback).
