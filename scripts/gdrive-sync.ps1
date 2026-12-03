# Wrapper PowerShell untuk scripts/gdrive-sync.py (cadangan Google Drive).
# Dipakai persist-state.ps1 (upload) dan restore-state.ps1 (download).
# Keluar: 0 = OK, 2 = dilewati (belum dikonfigurasi / throttle), 1 = gagal.
param(
  [ValidateSet('Upload', 'Download')][string]$Mode = 'Upload',
  [string[]]$Files = @(),
  [string]$WorkDir = '',
  [switch]$Force
)
$ErrorActionPreference = 'SilentlyContinue'
$py = $null
foreach ($c in @('python', 'py')) {
  $p = (Get-Command $c -ErrorAction SilentlyContinue).Source
  if ($p) { $py = $p; break }
}
if (-not $py) { Write-Host 'GDRIVE_SKIP: Python tidak ditemukan di PATH'; exit 2 }
$script = Join-Path $PSScriptRoot 'gdrive-sync.py'
if (-not (Test-Path $script)) { Write-Host 'GDRIVE_SKIP: gdrive-sync.py tidak ditemukan'; exit 2 }

$args = @($script, $Mode.ToLower())
if ($Mode -eq 'Upload') {
  if ($Files.Count -gt 0) { $args += '--files'; $args += $Files }
  if ($Force) { $args += '--force' }
} else {
  if ($WorkDir) { $args += '--workdir'; $args += $WorkDir }
}
& $py $args 2>&1 | ForEach-Object { Write-Host "  gdrive: $_" }
exit $LASTEXITCODE
