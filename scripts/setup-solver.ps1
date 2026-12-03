# ============================================================================
#  setup-solver.ps1 - Solver Server anti-reset (XyRDP + C:\Persist)
# ----------------------------------------------------------------------------
#  Prinsipnya SATU saja: kode solver TIDAK BOLEH tinggal di luar C:\Persist.
#  Semua yang di luar C:\Persist (Desktop, C:\Users\..., C:\XyRDP, folder
#  checkout repo) HILANG saat runner GitHub dihapus di akhir sesi.
#
#  Yang dilakukan script ini, sekali tiap sesi (setelah restore-state):
#    1. Buat C:\Persist\Solver\{app,data,logs,config}
#    2. Salin kerangka server dari repo (scripts/solver/*) ke
#       C:\Persist\Solver\app\ — HANYA kalau file belum ada, supaya editanmu
#       di sesi sebelumnya TIDAK tertimpa.
#    3. Daftarkan auto-start (HKCU Run + Startup) + jalankan server sekarang.
#    4. Buka firewall untuk port solver (hanya dijangkau lewat Tailscale).
#
#  Yang MENYIMPAN filemu (sudah bawaan XyRDP, bukan script ini):
#    - keepalive.ps1: auto-checkpoint tiap 4 menit ke Release
#      'xyrdp-state-latest' (terenkripsi AES-256, kunci dari RDP_PASSWORD)
#    - persist-state.ps1 di akhir sesi: simpan final + upload artifact
#      'xyrdp-state' (retensi 30 hari)
#    - restore-state.ps1 di awal sesi berikutnya: pulihkan C:\Persist utuh
#    - workflow: perpanjang_otomatis=ya -> dispatch sesi 6 jam berikutnya
#
#  BATAS YANG WAJIB DIINGAT:
#    - Total C:\Persist max 1200 MB saat backup. Kalau lewat, SELURUH
#      folder Persist DILEWATI (Copy-SafeFolder, persist-state.ps1).
#      Jadi: JANGAN taruh venv / node_modules / model besar / dataset di
#      C:\Persist\Solver\. Pakai Python stdlib saja, atau taruh model besar
#      di C:\Games\Solver-models + daftarkan di C:\Persist\persist-apps.txt
#      dengan batas MB (itu disimpan terpisah, hanya saat final shutdown).
#    - Sesi GitHub-hosted max 360 menit. Ini BUKAN VPS 24/7 — servermu
#      restart tiap pergantian sesi (estafet otomatis, jeda beberapa menit).
# ============================================================================
$XyTag = 'XyRDP:solver'
. "$PSScriptRoot/lib-common.ps1"

if ($env:SOLVER -and @('tidak', '0', 'false', 'no', 'off') -contains $env:SOLVER.Trim().ToLower()) {
  Log 'Solver dimatikan oleh input (solver=tidak) - lewati.'
  exit 0
}
$port = 8787
if ($env:SOLVER_PORT -and [int]::TryParse($env:SOLVER_PORT.Trim(), [ref]$port)) { } else { $port = 8787 }

$solverDir = 'C:\Persist\Solver'
$appDir = Join-Path $solverDir 'app'
foreach ($d in @($solverDir, $appDir, (Join-Path $solverDir 'data'), (Join-Path $solverDir 'logs'), (Join-Path $solverDir 'config'))) {
  New-Item -ItemType Directory -Path $d -Force | Out-Null
}

# 1. Salin kerangka server — hanya file yang BELUM ADA (editanmu aman).
$repoSolver = Join-Path $PSScriptRoot 'solver'
$copied = 0; $kept = 0
if (Test-Path $repoSolver) {
  foreach ($f in @(Get-ChildItem -Path $repoSolver -File -ErrorAction SilentlyContinue)) {
    $dst = Join-Path $appDir $f.Name
    if (Test-Path $dst) { $kept++ } else { Copy-Item $f.FullName $dst -Force; $copied++ }
  }
}
Log "Solver: folder $solverDir siap (baru disalin: $copied file, dipertahankan editanmu: $kept file)."

# 2. Petunjuk di dalam folder Persist (ikut ter-backup, jadi selalu ada).
@(
  '====================================================================',
  '  SOLVER SERVER — FILE DI SINI TIDAK HILANG',
  '====================================================================',
  '  Kode solver:  C:\Persist\Solver\app\server.py + solver_impl.py',
  '  Data job:     C:\Persist\Solver\data\jobs.jsonl',
  '  Log:          C:\Persist\Solver\logs\server.log',
  '  Token (opsional): C:\Persist\Solver\config\token.txt',
  '  Start manual: C:\Persist\Solver\app\start-solver.ps1',
  '  Stop manual:  C:\Persist\Solver\app\stop-solver.ps1',
  '',
  '  EDIT solver_impl.py -> fungsi solve(task). Itu logika solvermu.',
  '  JANGAN edit copy di folder repo/checkout — itu akan tertimpa restore.',
  '',
  "  Akses dari HP/PC: http://<IP-Tailscale-VM>:$port/health",
  '  (IP Tailscale berubah tiap sesi — cek di dashboard / tailscale ip)',
  '  POST /solve dengan header X-Solver-Token kalau token.txt diisi.',
  '',
  '  BATAS: total C:\Persist max 1200 MB saat backup.',
  '  Jangan taruh venv / node_modules / model besar di sini.',
  '  Model besar -> C:\Games\Solver-models + tulis di persist-apps.txt.',
  '===================================================================='
) | Set-Content -Path (Join-Path $solverDir 'BACA-SAYA-SOLVER.txt') -Encoding UTF8 -Force

# 3. Cek ukuran Persist — peringatan dini sebelum backup gagal total.
try {
  $sz = (Get-ChildItem -Path 'C:\Persist' -Recurse -File -Force -ErrorAction SilentlyContinue | Measure-Object -Property Length -Sum).Sum / 1MB
  if ($sz -gt 1000) { Log "PERINGATAN: C:\Persist sudah $([math]::Round($sz,1)) MB — mendekati batas backup 1200 MB! Pindahkan file besar keluar dari Persist." }
  else { Log "Ukuran C:\Persist: $([math]::Round($sz,1)) MB (batas backup 1200 MB)." }
} catch {}

# 4. Firewall: izinkan port solver (tetap privat — hanya lewat Tailscale).
try {
  if (-not (Get-NetFirewallRule -DisplayName 'Solver Server' -ErrorAction SilentlyContinue)) {
    New-NetFirewallRule -DisplayName 'Solver Server' -Direction Inbound -LocalPort $port -Protocol TCP -Action Allow | Out-Null
  }
} catch { Log 'Firewall solver tidak bisa ditambah (lanjut tanpa itu).' }

# 5. Auto-start saat user RDP logon (Run key + Startup), lalu start sekarang.
$startPs1 = Join-Path $appDir 'start-solver.ps1'
if (Test-Path $startPs1) {
  try {
    $runKey = 'Registry::HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\Run'
    Set-ItemProperty -Path $runKey -Name 'SolverServer' -Value "powershell.exe -NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$startPs1`"" -Force -ErrorAction Stop
  } catch {}
  try {
    $startup = [Environment]::GetFolderPath('Startup')
    $wsh = New-Object -ComObject WScript.Shell
    $lnk = $wsh.CreateShortcut((Join-Path $startup 'Solver Server.lnk'))
    $lnk.TargetPath = 'powershell.exe'
    $lnk.Arguments = "-NoProfile -WindowStyle Hidden -ExecutionPolicy Bypass -File `"$startPs1`""
    $lnk.WorkingDirectory = $appDir
    $lnk.Description = 'Solver Server (C:\Persist\Solver) - auto-start tiap sesi RDP'
    $lnk.Save()
  } catch {}
  try { & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $startPs1 -Port $port 2>&1 | ForEach-Object { Log "  solver: $_" } } catch { Log "Solver gagal di-start: $($_.Exception.Message)" }
  try {
    $r = Invoke-WebRequest -Uri "http://127.0.0.1:$port/health" -TimeoutSec 5 -UseBasicParsing
    if ($r.StatusCode -eq 200) { Log "Solver JALAN di port $port — cek http://127.0.0.1:$port/health" }
  } catch { Log "Solver di-start, tapi /health belum menjawab — cek C:\Persist\Solver\logs\server.log" }
} else {
  Log "start-solver.ps1 tidak ditemukan di $appDir — server tidak di-start."
}
Log 'Setup solver selesai.'
