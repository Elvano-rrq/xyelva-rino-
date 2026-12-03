# Start Solver Server (dipakai setup-solver.ps1, keepalive, dan shortcut Startup)
param([int]$Port = 0)
$ErrorActionPreference = 'SilentlyContinue'
$solverDir = 'C:\Persist\Solver'
$appDir = Join-Path $solverDir 'app'
$serverPy = Join-Path $appDir 'server.py'
$pidFile = Join-Path $solverDir 'server.pid'
$logFile = Join-Path $solverDir 'logs\server.log'
if ($Port -eq 0) { $Port = if ($env:SOLVER_PORT) { [int]$env:SOLVER_PORT } else { 8787 } }

function Test-SolverAlive {
  try {
    $r = Invoke-WebRequest -Uri "http://127.0.0.1:$Port/health" -TimeoutSec 3 -UseBasicParsing
    return ($r.StatusCode -eq 200)
  } catch { return $false }
}
if (Test-SolverAlive) { Write-Host "Solver sudah jalan di port $Port"; exit 0 }
if (-not (Test-Path $serverPy)) { Write-Host "server.py tidak ditemukan di $serverPy"; exit 1 }

$py = $null
foreach ($c in @('python', 'py')) {
  $p = (Get-Command $c -ErrorAction SilentlyContinue).Source
  if ($p) { $py = $p; break }
}
if (-not $py) { Write-Host 'Python tidak ditemukan di PATH'; exit 1 }

New-Item -ItemType Directory -Path (Split-Path $logFile -Parent) -Force | Out-Null
$env:SOLVER_PORT = "$Port"
$proc = Start-Process -FilePath $py -ArgumentList "`"$serverPy`" $Port" -WorkingDirectory $appDir -WindowStyle Hidden -PassThru -RedirectStandardOutput $logFile -RedirectStandardError $logFile
if ($proc) { Set-Content -Path $pidFile -Value $proc.Id -Encoding ASCII -Force; Write-Host "Solver di-start (PID $($proc.Id), port $Port)" }
Start-Sleep -Seconds 3
if (Test-SolverAlive) { Write-Host 'Solver health OK' } else { Write-Host 'Solver di-start, tapi /health belum menjawab — cek logs\server.log' }
