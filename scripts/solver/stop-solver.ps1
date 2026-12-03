# Stop Solver Server
$pidFile = 'C:\Persist\Solver\server.pid'
if (Test-Path $pidFile) {
  $id = [int](Get-Content $pidFile -Raw).Trim()
  Get-Process -Id $id -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
  Remove-Item $pidFile -Force -ErrorAction SilentlyContinue
  Write-Host "Solver (PID $id) dihentikan."
} else {
  Get-Process -Name 'python' -ErrorAction SilentlyContinue | Where-Object { $_.Path -and $_.CommandLine -match 'server\.py' } | Stop-Process -Force -ErrorAction SilentlyContinue
  Write-Host 'Tidak ada server.pid — proses python server.py (kalau ada) dihentikan.'
}
