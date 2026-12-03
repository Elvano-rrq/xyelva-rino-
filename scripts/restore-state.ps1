# ============================================================================
#  restore-state.ps1 - Pulihkan State Sesi XyRDP dari GitHub Release
# ----------------------------------------------------------------------------
#  Mengunduh arsip terenkripsi dari Release `xyrdp-state-latest` di repo
#  pengguna, mendekripsi dengan AES-256-CBC (PBKDF2 dari RDP_PASSWORD /
#  GITHUB_TOKEN), lalu mengekstrak kembali ke:
#    - C:\Persist
#    - Profil resmi C:\Users\$u (Desktop, Documents, Downloads, Pictures, Videos, Music)
#    - Sesi Login Browser (Chrome, Edge, Brave, Firefox) + DPAPI Master Keys
#    - AppData\Roaming\.minecraft, .tlauncher, PrismLauncher, Roblox, & SAMP
#    - Wallpaper & Gaming Boost dari sesi sebelumnya
# ============================================================================

$XyTag = 'XyRDP:restore'
. "$PSScriptRoot/lib-common.ps1"

$cfg = Get-Cfg
if ($env:PERSIST_DATA -and @('tidak','0','false','no','off') -contains $env:PERSIST_DATA.Trim().ToLower()) {
  Log 'Pemulihan state dinonaktifkan oleh input pengguna - lewati.'
  exit 0
}

# Fallback baca environment dari C:\XyRDP\tools\session-env.json bila dipanggil dari Dashboard
if ((-not $env:GITHUB_TOKEN -or -not $env:GITHUB_REPOSITORY) -and (Test-Path 'C:\XyRDP\tools\session-env.json')) {
  try {
    $sEnv = Get-Content 'C:\XyRDP\tools\session-env.json' -Raw | ConvertFrom-Json
    if (-not $env:RDP_USER -and $sEnv.RDP_USER) { $env:RDP_USER = $sEnv.RDP_USER }
    if (-not $env:RDP_PASSWORD -and $sEnv.RDP_PASSWORD) { $env:RDP_PASSWORD = $sEnv.RDP_PASSWORD }
    if (-not $env:GITHUB_TOKEN -and $sEnv.GITHUB_TOKEN) { $env:GITHUB_TOKEN = $sEnv.GITHUB_TOKEN }
    if (-not $env:GITHUB_REPOSITORY -and $sEnv.GITHUB_REPOSITORY) { $env:GITHUB_REPOSITORY = $sEnv.GITHUB_REPOSITORY }
  } catch {}
}

$ghToken = $env:GITHUB_TOKEN
$ghRepo  = $env:GITHUB_REPOSITORY
$u = if ($env:RDP_USER) { $env:RDP_USER.Trim() } else { $cfg.rdp_user }
$p = if ($env:RDP_PASSWORD) { $env:RDP_PASSWORD.Trim() } else { '' }

# KRITIKAL: Pastikan profil Windows C:\Users\$u terdaftar resmi di ProfileList
# sebelum membuat subfolder apa pun di dalamnya!
$primaryProfDir = Ensure-UserProfileCreated $u

# Selalu siapkan C:\Persist dan C:\Games agar user langsung melihat folder permanen
New-Item -ItemType Directory -Path 'C:\Persist' -Force | Out-Null
New-Item -ItemType Directory -Path 'C:\Games' -Force | Out-Null

$readmePersist = 'C:\Persist\BACA-SAYA-ANTI-RESET.txt'
if (-not (Test-Path $readmePersist)) {
  @(
    '===================================================================='
    '  FOLDER PERMANEN XyRDP (C:\Persist) - ANTI RESET'
    '===================================================================='
    'Semua file, installer, akun browser, atau dokumen yang Anda simpan di:'
    '  1. C:\Persist'
    '  2. Desktop, Documents, Downloads, Pictures, Videos, Music'
    '  3. Google Chrome, Microsoft Edge, Brave, Firefox (Login & Cookie)'
    '  4. Save data Minecraft (.minecraft / PrismLauncher), Roblox & GTA SA'
    '  5. APLIKASI TERINSTAL: Python, MuMu Emulator, VS Code + ekstensi,'
    '     Node.js + npm, Java/JDK, Notepad++, 7-Zip, Git, VLC, Telegram,'
    '     OBS, WhatsApp, MEmu, BlueStacks, LDPlayer (file + data + PATH)'
    ''
    'Akan OTOMATIS DI-BACKUP setiap 4 menit (data) & saat sesi RDP berakhir'
    '(aplikasi) ke GitHub Release pribadi Anda (terenkripsi AES-256) dan'
    'DIPULIHKAN kembali saat Anda menyalakan RDP berikutnya — TIDAK hilang!'
    ''
    'Untuk aplikasi lain yang belum terdaftar otomatis, tulis path-nya di:'
    '     C:\Persist\persist-apps.txt   (satu path per baris)'
    '===================================================================='
  ) | Set-Content -Path $readmePersist -Encoding UTF8 -Force
}
# Template daftar aplikasi kustom (anti-reset) — dibuat sekali, tidak ditimpa
$customAppsFile = 'C:\Persist\persist-apps.txt'
if (-not (Test-Path $customAppsFile)) {
  @(
    '# ====================================================================='
    '#  DAFTAR APLIKASI/FOLDER KUSTOM ANTI-RESET (persist-apps.txt)'
    '# ====================================================================='
    '# Tulis SATU PATH per baris (folder ATAU file). Path ini otomatis'
    '# ikut di-backup saat sesi berakhir & dipulihkan di sesi berikutnya,'
    '# sehingga aplikasi & data Anda TIDAK hilang setelah RDP dijalankan ulang.'
    '#'
    '# Baris dimulai dengan # = komentar (tidak diproses).'
    '# Akhiri dengan |angka untuk batas MB (default 2000 MB), contoh:'
    '#   C:\Program Files\AplikasiSaya|800'
    '#'
    '# Aplikasi ini SUDAH otomatis disimpan (tidak perlu ditulis lagi):'
    '#   Python, MuMu Player, VS Code + ekstensi, Node.js + npm, Java/JDK,'
    '#   Notepad++, 7-Zip, Git, VLC, Telegram, OBS, WhatsApp, MEmu,'
    '#   BlueStacks, LDPlayer, Android SDK.'
    '#'
    '# Contoh (hapus tanda # di depan untuk mengaktifkan):'
    '# C:\Program Files\Sublime Text'
    '# C:\Program Files\Docker'
    '# D:\AplikasiSaya'
    '# C:\Users\xyadmin\AppData\Roaming\AplikasiKu'
    '# ====================================================================='
  ) | Set-Content -Path $customAppsFile -Encoding UTF8 -Force
}

if (-not $ghToken -or -not $ghRepo) {
  Log 'GITHUB_TOKEN atau GITHUB_REPOSITORY tidak tersedia - lewati restore state.'
  exit 0
}

$tag = 'xyrdp-state-latest'
$hdrs = @{
  'Authorization' = "Bearer $ghToken"
  'Accept'        = 'application/vnd.github+json'
  'User-Agent'    = 'XyRDP-State'
}

$rel = $null
try {
  $rel = Invoke-RestMethod -Uri "https://api.github.com/repos/$ghRepo/releases/tags/$tag" -Headers $hdrs -TimeoutSec 25
} catch {
  # Jangan langsung exit: repo baru / akun GitHub lama bermasalah masih
  # bisa pulih dari cadangan Google Drive di bawah.
  Log "Release '$tag' tidak bisa dibaca dari GitHub ($($_.Exception.Message)) — coba Google Drive."
  $rel = $null
}

$asset = $rel.assets | Where-Object { $_.name -like 'xyrdp-state.*.enc' } | Select-Object -First 1
$partAssets = @($rel.assets | Where-Object { $_.name -like 'xyrdp-state.*.enc.part*' } | Sort-Object -Property name)

$workDir = 'C:\XyRDP\restore-work'
Remove-Item $workDir -Recurse -Force -ErrorAction SilentlyContinue
New-Item -ItemType Directory -Path $workDir -Force | Out-Null

# Kalau GitHub kosong / tidak bisa diakses (repo baru, akun lama ke-suspend),
# coba ambil arsip terakhir dari Google Drive. Syaratnya: RDP_PASSWORD yang
# SAMA dengan sesi lama (kunci enkripsi diturunkan dari password itu) dan
# secret GDRIVE_* yang sama sudah diisi di repo baru ini.
$fromGDrive = $false
if ($null -eq $rel -or (-not $asset -and $partAssets.Count -eq 0)) {
  Log 'Tidak ada state di GitHub Release — coba Google Drive...'
  try {
    $gdrivePs1 = Join-Path $PSScriptRoot 'gdrive-sync.ps1'
    if (Test-Path $gdrivePs1) {
      & powershell.exe -NoProfile -ExecutionPolicy Bypass -File $gdrivePs1 -Mode Download -WorkDir $workDir 2>&1 | ForEach-Object { Log "  $_" }
    }
  } catch {
    Log "Download Google Drive gagal: $($_.Exception.Message)"
  }
  $dlFiles = @(Get-ChildItem -Path $workDir -Filter 'xyrdp-state.*.enc*' -File -ErrorAction SilentlyContinue | Sort-Object Name)
  if ($dlFiles.Count -eq 0) {
    Log 'Tidak ada state di GitHub maupun Google Drive (sesi pertama).'
    exit 0
  }
  $fromGDrive = $true
  $dlParts = @($dlFiles | Where-Object { $_.Name -match '\.part\d+$' })
  if ($dlParts.Count -gt 0) {
    $baseEncName = $dlParts[0].Name -replace '\.part\d+$', ''
    $encPath = Join-Path $workDir $baseEncName
    $zipPath = Join-Path $workDir ($baseEncName -replace '\.enc$', '')
    $extDir  = Join-Path $workDir 'extracted'
    $fsJoin = [System.IO.File]::Create($encPath)
    try {
      foreach ($pf in $dlParts) {
        $s = [System.IO.File]::OpenRead($pf.FullName)
        $s.CopyTo($fsJoin); $s.Close()
        Remove-Item $pf.FullName -Force -ErrorAction SilentlyContinue
      }
    } finally { $fsJoin.Close() }
  } else {
    $encPath = $dlFiles[0].FullName
    $zipPath = Join-Path $workDir ($dlFiles[0].Name -replace '\.enc$', '')
    $extDir  = Join-Path $workDir 'extracted'
  }
  Log "State diambil dari Google Drive: $($dlFiles[0].Name)"
}

$dlHdrs = @{
  'Authorization' = "Bearer $ghToken"
  'Accept'        = 'application/octet-stream'
  'User-Agent'    = 'XyRDP-State'
}

if (-not $fromGDrive) {
if ($partAssets.Count -gt 0) {
  $baseEncName = $partAssets[0].name -replace '\.part\d+$', ''
  $encPath = Join-Path $workDir $baseEncName
  $zipPath = Join-Path $workDir ($baseEncName -replace '\.enc$', '')
  $extDir  = Join-Path $workDir 'extracted'
  Log "Mengunduh & menggabungkan $($partAssets.Count) part arsip state ($baseEncName)..."
  try {
    $fsJoin = [System.IO.File]::Create($encPath)
    try {
      foreach ($pa in $partAssets) {
        $tmpPart = Join-Path $workDir $pa.name
        Invoke-WebRequest -Uri "https://api.github.com/repos/$ghRepo/releases/assets/$($pa.id)" -Headers $dlHdrs -OutFile $tmpPart -UseBasicParsing -TimeoutSec 240
        $fsPart = [System.IO.File]::OpenRead($tmpPart)
        $fsPart.CopyTo($fsJoin)
        $fsPart.Close()
        Remove-Item $tmpPart -Force -ErrorAction SilentlyContinue
      }
    } finally {
      $fsJoin.Close()
    }
  } catch {
    Log "Gagal mengunduh multi-part state: $($_.Exception.Message)"
    Remove-Item $workDir -Recurse -Force -ErrorAction SilentlyContinue
    exit 0
  }
} else {
  $encPath = Join-Path $workDir $asset.name
  $zipPath = Join-Path $workDir ($asset.name -replace '\.enc$', '')
  $extDir  = Join-Path $workDir 'extracted'
  Log "Mengunduh state sesi sebelumnya ($($asset.name), $([math]::Round($asset.size / 1MB, 2)) MB)..."
  try {
    Invoke-WebRequest -Uri "https://api.github.com/repos/$ghRepo/releases/assets/$($asset.id)" -Headers $dlHdrs -OutFile $encPath -UseBasicParsing -TimeoutSec 240
  } catch {
    Log "Gagal mengunduh state: $($_.Exception.Message)"
    Remove-Item $workDir -Recurse -Force -ErrorAction SilentlyContinue
    exit 0
  }
}
} # akhir: if (-not $fromGDrive)

if (-not (Test-Path $encPath) -or (Get-Item $encPath).Length -lt 32) {
  Log 'File state yang diunduh kosong/rusak.'
  Remove-Item $workDir -Recurse -Force -ErrorAction SilentlyContinue
  exit 0
}

# Coba dekripsi dengan key berbasis password saat ini, lalu fallback ke key berbasis repo
$keysToTry = @()
if ($p.Length -ge 4) { $keysToTry += "XyRDP-Persist-$u-$p" }
$keysToTry += "XyRDP-Persist-$ghRepo"

$decrypted = $false
foreach ($k in $keysToTry) {
  try {
    $fsIn = [System.IO.File]::OpenRead($encPath)
    $hdr = New-Object byte[] 6
    [void]$fsIn.Read($hdr, 0, 6)
    $magic = [System.Text.Encoding]::ASCII.GetString($hdr)
    if ($magic -ne 'XYST01') {
      $fsIn.Close()
      throw 'Header magic bukan XYST01'
    }
    $salt = New-Object byte[] 16
    [void]$fsIn.Read($salt, 0, 16)

    $kdf = New-Object System.Security.Cryptography.Rfc2898DeriveBytes($k, $salt, 20000)
    $aes = [System.Security.Cryptography.Aes]::Create()
    $aes.KeySize = 256
    $aes.Key = $kdf.GetBytes(32)
    $aes.IV  = $kdf.GetBytes(16)
    $aes.Mode = [System.Security.Cryptography.CipherMode]::CBC
    $aes.Padding = [System.Security.Cryptography.PaddingMode]::PKCS7

    $fsOut = [System.IO.File]::OpenWrite($zipPath)
    $cs = New-Object System.Security.Cryptography.CryptoStream($fsIn, $aes.CreateDecryptor(), [System.Security.Cryptography.CryptoStreamMode]::Read)
    $cs.CopyTo($fsOut)
    $fsOut.Close()
    $cs.Close()
    $fsIn.Close()
    $decrypted = $true
    break
  } catch {
    try { $fsOut.Close() } catch {}
    try { $fsIn.Close() } catch {}
    Remove-Item $zipPath -Force -ErrorAction SilentlyContinue
  }
}

if (-not $decrypted -or -not (Test-Path $zipPath)) {
  Log 'Gagal mendekripsi arsip state (password RDP berubah dari sesi sebelumnya).'
  Remove-Item $workDir -Recurse -Force -ErrorAction SilentlyContinue
  exit 0
}

New-Item -ItemType Directory -Path $extDir -Force | Out-Null
$sevenZip = "${env:ProgramFiles}\7-Zip\7z.exe"
if ((Test-Path $sevenZip) -and $zipPath.EndsWith('.7z')) {
  & $sevenZip x $zipPath "-o$extDir" -y | Out-Null
} else {
  Expand-Archive -Path $zipPath -DestinationPath $extDir -Force
}

# Pulihkan ke lokasi asli (dan ke semua kandidat direktori profil user)
$targetProfileDirs = @(Get-AllUserProfileDirs $u)
if ($primaryProfDir -and ($targetProfileDirs -notcontains $primaryProfDir)) {
  $targetProfileDirs = @($primaryProfDir) + $targetProfileDirs
}

if (Test-Path (Join-Path $extDir 'Persist')) {
  Copy-TreeUnlocked (Join-Path $extDir 'Persist') 'C:\Persist'
}

# Pulihkan wallpaper tersimpan dari sesi sebelumnya
$savedWpDir = 'C:\Persist\Config'
if (Test-Path $savedWpDir) {
  $pubWpDir = 'C:\Users\Public\Pictures\XyRDP'
  New-Item -ItemType Directory -Path $pubWpDir -Force -ErrorAction SilentlyContinue | Out-Null
  Get-ChildItem -Path $savedWpDir -Filter 'wallpaper.*' -File -ErrorAction SilentlyContinue | ForEach-Object {
    Copy-FileUnlocked $_.FullName (Join-Path $pubWpDir $_.Name) | Out-Null
  }
}

foreach ($userDir in $targetProfileDirs) {
  if (Test-Path (Join-Path $extDir 'User')) {
    foreach ($sub in @('Desktop', 'Documents', 'Downloads', 'Pictures', 'Videos', 'Music')) {
      $s = Join-Path $extDir "User\$sub"
      if (Test-Path $s) {
        $d = Join-Path $userDir $sub
        New-Item -ItemType Directory -Path $d -Force -ErrorAction SilentlyContinue | Out-Null
        Copy-TreeUnlocked $s $d
      }
    }
  }
  if (Test-Path (Join-Path $extDir 'Minecraft')) {
    $mcDst = Join-Path $userDir 'AppData\Roaming\.minecraft'
    New-Item -ItemType Directory -Path $mcDst -Force -ErrorAction SilentlyContinue | Out-Null
    Copy-TreeUnlocked (Join-Path $extDir 'Minecraft') $mcDst
  }
  if (Test-Path (Join-Path $extDir 'TLauncher')) {
    $tlDst = Join-Path $userDir 'AppData\Roaming\.tlauncher'
    New-Item -ItemType Directory -Path $tlDst -Force -ErrorAction SilentlyContinue | Out-Null
    Copy-TreeUnlocked (Join-Path $extDir 'TLauncher') $tlDst
  }
  if (Test-Path (Join-Path $extDir 'Browsers\Chrome')) {
    $chDst = Join-Path $userDir 'AppData\Local\Google\Chrome\User Data'
    New-Item -ItemType Directory -Path $chDst -Force -ErrorAction SilentlyContinue | Out-Null
    Copy-TreeUnlocked (Join-Path $extDir 'Browsers\Chrome') $chDst
    Log "  Sesi login Google Chrome berhasil dipulihkan ke $chDst."
  }
  if (Test-Path (Join-Path $extDir 'Browsers\Edge')) {
    $edDst = Join-Path $userDir 'AppData\Local\Microsoft\Edge\User Data'
    New-Item -ItemType Directory -Path $edDst -Force -ErrorAction SilentlyContinue | Out-Null
    Copy-TreeUnlocked (Join-Path $extDir 'Browsers\Edge') $edDst
    Log "  Sesi login Microsoft Edge berhasil dipulihkan ke $edDst."
  }
  if (Test-Path (Join-Path $extDir 'Browsers\Brave')) {
    $brDst = Join-Path $userDir 'AppData\Local\BraveSoftware\Brave-Browser\User Data'
    New-Item -ItemType Directory -Path $brDst -Force -ErrorAction SilentlyContinue | Out-Null
    Copy-TreeUnlocked (Join-Path $extDir 'Browsers\Brave') $brDst
    Log "  Sesi login Brave Browser berhasil dipulihkan ke $brDst."
  }
  if (Test-Path (Join-Path $extDir 'Browsers\Firefox')) {
    $ffDst = Join-Path $userDir 'AppData\Roaming\Mozilla\Firefox'
    New-Item -ItemType Directory -Path $ffDst -Force -ErrorAction SilentlyContinue | Out-Null
    Copy-TreeUnlocked (Join-Path $extDir 'Browsers\Firefox') $ffDst
    Log "  Sesi login Mozilla Firefox berhasil dipulihkan ke $ffDst."
  }
  if (Test-Path (Join-Path $extDir 'Apps\DiscordRoaming')) {
    $dcDst = Join-Path $userDir 'AppData\Roaming\discord'
    New-Item -ItemType Directory -Path $dcDst -Force -ErrorAction SilentlyContinue | Out-Null
    Copy-TreeUnlocked (Join-Path $extDir 'Apps\DiscordRoaming') $dcDst
    Log "  Sesi login Discord berhasil dipulihkan ke $dcDst."
  }
  if (Test-Path (Join-Path $extDir 'Apps\DiscordLocal')) {
    $dcDst = Join-Path $userDir 'AppData\Local\Discord'
    New-Item -ItemType Directory -Path $dcDst -Force -ErrorAction SilentlyContinue | Out-Null
    Copy-TreeUnlocked (Join-Path $extDir 'Apps\DiscordLocal') $dcDst
    Log "  Aplikasi Discord berhasil dipulihkan ke $dcDst (tanpa unduh ulang)."
  }
  if (Test-Path (Join-Path $extDir 'DPAPI')) {
    Copy-TreeUnlocked (Join-Path $extDir 'DPAPI') $userDir
    Log "  Kunci enkripsi DPAPI pengguna berhasil dipulihkan ke $userDir."
  }
  if (Test-Path (Join-Path $extDir 'Roblox')) {
    $rbxBase = Join-Path $userDir 'AppData\Local'
    New-Item -ItemType Directory -Path $rbxBase -Force -ErrorAction SilentlyContinue | Out-Null
    Copy-TreeUnlocked (Join-Path $extDir 'Roblox') $rbxBase
    Log "  Data login & konfigurasi Roblox berhasil dipulihkan ke $rbxBase."
  }

  # KRITIKAL: Berikan kepemilikan & FullControl penuh kepada user '$u' atas seluruh file hasil restore
  # agar Chrome, Explorer & Game dapat membaca/menulis Cookies, Downloads, dan Desktop tanpa Access Denied!
  try {
    & icacls $userDir /grant "${u}:(OI)(CI)F" /grant "Administrators:(OI)(CI)F" /grant "SYSTEM:(OI)(CI)F" /T /C /Q 2>&1 | Out-Null
  } catch {}
}

# Pulihkan identitas perangkat sesi sebelumnya agar situs/aplikasi melihat
# VM ini sebagai perangkat yang sama (mengurangi verifikasi perangkat baru).
try {
  $mgFile = Join-Path $extDir 'System\machine-guid.txt'
  if (Test-Path $mgFile) {
    $mg = (Get-Content $mgFile -Raw).Trim()
    if ($mg -match '^[0-9a-fA-F-]{36}$') {
      Set-ItemProperty -Path 'HKLM:\SOFTWARE\Microsoft\Cryptography' -Name MachineGuid -Value $mg -ErrorAction SilentlyContinue
      Log '  MachineGuid sesi sebelumnya dipulihkan (identitas perangkat tetap).'
    }
  }
  $sqmFile = Join-Path $extDir 'System\sqm-machine-id.txt'
  if (Test-Path $sqmFile) {
    $sqm = (Get-Content $sqmFile -Raw).Trim()
    if ($sqm) {
      if (-not (Test-Path 'HKLM:\SOFTWARE\Microsoft\SQMClient')) { New-Item -Path 'HKLM:\SOFTWARE\Microsoft\SQMClient' -Force -ErrorAction SilentlyContinue | Out-Null }
      Set-ItemProperty -Path 'HKLM:\SOFTWARE\Microsoft\SQMClient' -Name MachineId -Value $sqm -ErrorAction SilentlyContinue
    }
  }
} catch {}

# === PULIHKAN APLIKASI TERINSTAL (Python, MuMu, VS Code, Node, Java, dll) + PATH + registry ===
$appsExt = Join-Path $extDir 'AppsInstalled'
$restoredAppLabels = New-Object System.Collections.Generic.List[string]
if (Test-Path $appsExt) {
  Log 'Memulihkan APLIKASI TERINSTAL dari sesi sebelumnya (anti-reset)...'
  $manifestPath = Join-Path $appsExt 'manifest.json'
  if (Test-Path $manifestPath) {
    try {
      $man = Get-Content $manifestPath -Raw -ErrorAction Stop | ConvertFrom-Json
      foreach ($e in $man) {
        try {
          $srcStaged = Join-Path (Join-Path $appsExt 'files') $e.rel
          if (-not (Test-Path -LiteralPath $srcStaged)) { continue }
          $dstOrig = [string]$e.src
          $parent = Split-Path $dstOrig -Parent
          if ($parent -and -not (Test-Path $parent)) { New-Item -ItemType Directory -Path $parent -Force -ErrorAction SilentlyContinue | Out-Null }
          if ($e.type -eq 'dir') {
            Copy-TreeUnlocked $srcStaged $dstOrig
          } else {
            Copy-FileUnlocked $srcStaged $dstOrig | Out-Null
          }
          if ($e.label -and -not $restoredAppLabels.Contains([string]$e.label)) { $restoredAppLabels.Add([string]$e.label) }
          Log "  [Apps] $dstOrig dipulihkan."
        } catch { Log "  [Apps] Gagal pulihkan $($e.src): $($_.Exception.Message)" }
      }
    } catch { Log "  [Apps] manifest aplikasi rusak / tidak terbaca: $($_.Exception.Message)" }
  }
  # Import registry aplikasi (reg import = merge, tidak menghapus entri bawaan runner)
  $regDir = Join-Path $appsExt 'registry'
  if (Test-Path $regDir) {
    Get-ChildItem $regDir -Filter '*.reg' -ErrorAction SilentlyContinue | ForEach-Object {
      try { & reg.exe import $_.FullName 2>&1 | Out-Null; Log "  [Apps] registry $($_.Name) diimpor." } catch {}
    }
  }
  # Gabungkan PATH machine: tambah entri dari sesi sebelumnya yang belum ada & masih valid
  try {
    $pmFile = Join-Path $appsExt 'env\path-machine.txt'
    if (Test-Path $pmFile) {
      $saved = (Get-Content $pmFile -Raw -Encoding Unicode).Trim()
      if ($saved) {
        $cur = [Environment]::GetEnvironmentVariable('Path', 'Machine')
        $curEntries = New-Object System.Collections.Generic.List[string]
        foreach ($x in ($cur -split ';' | Where-Object { $_.Trim() })) { if (-not $curEntries.Contains($x)) { $curEntries.Add($x) } }
        $added = 0
        foreach ($entry in ($saved -split ';' | Where-Object { $_.Trim() })) {
          if (-not $curEntries.Contains($entry) -and (Test-Path $entry)) { $curEntries.Add($entry); $added++ }
        }
        if ($added -gt 0) {
          [Environment]::SetEnvironmentVariable('Path', ($curEntries -join ';'), 'Machine')
          Log "  [Apps] PATH Machine ditambah $added entri dari sesi sebelumnya."
        }
      }
    }
  } catch { Log "  [Apps] Gagal merge PATH: $($_.Exception.Message)" }
  # Auto-detect: pastikan python/node/git/code/vlc/java dikenali di command line
  try {
    $cur = [Environment]::GetEnvironmentVariable('Path', 'Machine')
    $curEntries = New-Object System.Collections.Generic.List[string]
    foreach ($x in ($cur -split ';' | Where-Object { $_.Trim() })) { if (-not $curEntries.Contains($x)) { $curEntries.Add($x) } }
    $autoAdd = New-Object System.Collections.Generic.List[string]
    foreach ($cand in @(
        'C:\Python313','C:\Python312','C:\Python311','C:\Python310','C:\Python39',
        'C:\Python313\Scripts','C:\Python312\Scripts','C:\Python311\Scripts','C:\Python310\Scripts','C:\Python309\Scripts',
        'C:\Program Files\nodejs','C:\Program Files\Git\cmd','C:\Program Files\Git\bin',
        'C:\Program Files\Microsoft VS Code\bin','C:\Program Files (x86)\Microsoft VS Code\bin',
        'C:\Program Files\VideoLAN\VLC','C:\Program Files\Java\jdk-21\bin','C:\Program Files\Java\jdk-17\bin',
        'C:\Program Files\Eclipse Adoptium\jdk-21.0.0.35-hotspot\bin')) {
      if ((Test-Path $cand) -and -not $curEntries.Contains($cand) -and -not $autoAdd.Contains($cand)) { $autoAdd.Add($cand) }
    }
    # Python per-user di profil RDP
    foreach ($userDir in $targetProfileDirs) {
      foreach ($sub in @('AppData\Local\Programs\Python\Python313','AppData\Local\Programs\Python\Python312','AppData\Local\Programs\Python\Python311','AppData\Local\Programs\Python\Python310')) {
        $pp = Join-Path $userDir $sub
        if ((Test-Path $pp) -and -not $curEntries.Contains($pp) -and -not $autoAdd.Contains($pp)) { $autoAdd.Add($pp) }
        $pps = Join-Path $pp 'Scripts'
        if ((Test-Path $pps) -and -not $curEntries.Contains($pps) -and -not $autoAdd.Contains($pps)) { $autoAdd.Add($pps) }
      }
    }
    if ($autoAdd.Count -gt 0) {
      foreach ($a in $autoAdd) { $curEntries.Add($a) }
      [Environment]::SetEnvironmentVariable('Path', ($curEntries -join ';'), 'Machine')
      Log "  [Apps] Auto-detect menambah $($autoAdd.Count) path (python/node/git/code) ke PATH."
    }
  } catch {}
  # Tandai aplikasi yang dipulihkan agar setup-* (mis. setup-mumu.ps1) tidak mengunduh ulang
  try {
    New-Item -ItemType Directory -Path 'C:\XyRDP\tools' -Force | Out-Null
    @{ restored_at = (Get-Date).ToUniversalTime().ToString('o'); apps = @($restoredAppLabels) } | ConvertTo-Json -Depth 4 | Set-Content 'C:\XyRDP\tools\restored-apps.json' -Encoding utf8 -Force
  } catch {}
  Log "  [Apps] Selesai memulihkan aplikasi: $($restoredAppLabels.Count) kategori ($([string]::Join(', ', $restoredAppLabels)))."
}

if (Test-Path (Join-Path $extDir 'PrismLauncher')) {
  $plDst = 'C:\Games\PrismLauncher'
  New-Item -ItemType Directory -Path $plDst -Force | Out-Null
  Copy-TreeUnlocked (Join-Path $extDir 'PrismLauncher') $plDst
}
if (Test-Path 'C:\Persist\samp-settings.reg') {
  try { & reg.exe import 'C:\Persist\samp-settings.reg' 2>&1 | Out-Null } catch {}

# Taskbar: pulihkan pinned apps + preferensi, lalu restart Explorer bila
# sedang jalan supaya langsung terpakai di sesi ini.
foreach ($tbReg in @('taskbar-pinned.reg', 'taskbar-advanced.reg')) {
  $tbPath = Join-Path 'C:\Persist' $tbReg
  if (Test-Path $tbPath) {
    try { & reg.exe import $tbPath 2>&1 | Out-Null } catch {}
  }
}
try {
  if (Get-Process explorer -ErrorAction SilentlyContinue) {
    Stop-Process -Name explorer -Force -ErrorAction SilentlyContinue
    Start-Process explorer.exe
  }
} catch {}
}

# Jika sesi sebelumnya menyimpan Gaming Boost, terapkan kembali secara otomatis
if ((Test-Path 'C:\Persist\System\gaming-boost.json') -and (Test-Path 'C:\XyRDP\tools\Apply-AntiVM-Boost.ps1')) {
  try { & powershell.exe -NoProfile -ExecutionPolicy Bypass -File 'C:\XyRDP\tools\Apply-AntiVM-Boost.ps1' | Out-Null } catch {}
}

$restoredCount = (Get-ChildItem -Path $extDir -Recurse -File -Force -ErrorAction SilentlyContinue | Measure-Object).Count
Remove-Item $workDir -Recurse -Force -ErrorAction SilentlyContinue
Log "State sesi sebelumnya berhasil dipulihkan! ($restoredCount file dikembalikan ke profil $primaryProfDir)"
Update-Status @{ persist = @{ restored = $true; files = $restoredCount; source = $asset.name; profile = $primaryProfDir } } | Out-Null
exit 0
