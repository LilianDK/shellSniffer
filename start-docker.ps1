# Runs the shellSniffer server as a hardened Docker container (Windows, Docker Desktop).
#   .\start-docker.ps1               -> build, start, open the web UI
#   .\start-docker.ps1 -ImportData   -> first copy the database from ~/.shellsniffer into the container's volume
#   .\start-docker.ps1 -Wsl          -> also reachable from WSL (listens on all interfaces, token required)
#   .\start-docker.ps1 -NoBrowser    -> do not open a browser
# Once, before the first start: docker login dhi.io
param([switch]$ImportData, [switch]$Wsl, [switch]$NoBrowser)
Set-Location $PSScriptRoot

function Fail([string]$text) { Write-Host $text -ForegroundColor Red; exit 1 }

function Set-EnvLine([string]$name, [string]$value) {
    $lines = @([IO.File]::ReadAllLines($envFile) | Where-Object { $_ -notmatch "^$name=" }) + "$name=$value"
    [IO.File]::WriteAllText($envFile, ($lines -join "`n") + "`n")   # UTF-8 without BOM
}

if (-not (Get-Command docker -ErrorAction SilentlyContinue)) { Fail "Docker not found. Install Docker Desktop first." }

# The shell hooks read the token from this file, so container and hooks share it
$dir = Join-Path $HOME ".shellsniffer"
$tokenFile = Join-Path $dir "token"
New-Item -ItemType Directory -Force -Path $dir | Out-Null
$token = if (Test-Path $tokenFile) { [IO.File]::ReadAllText($tokenFile).Trim() } else { "" }
if (-not $token) {
    $bytes = New-Object byte[] 24
    $rng = [Security.Cryptography.RandomNumberGenerator]::Create()
    $rng.GetBytes($bytes)
    $token = [Convert]::ToBase64String($bytes).Replace('+', '-').Replace('/', '_')
    [IO.File]::WriteAllText($tokenFile, $token)
}

$envFile = Join-Path $PSScriptRoot ".env"
if (-not (Test-Path $envFile)) { Copy-Item (Join-Path $PSScriptRoot ".env.example") $envFile }
Set-EnvLine "SHELLSNIFFER_TOKEN" $token
if ($Wsl) { Set-EnvLine "SHELLSNIFFER_BIND" "0.0.0.0" }
Remove-Item Env:SHELLSNIFFER_TOKEN -ErrorAction SilentlyContinue   # .env decides

docker compose build app
if ($LASTEXITCODE -ne 0) { Fail "Build failed (see above). Is Docker Desktop running? Did you run 'docker login dhi.io' once?" }

if ($ImportData) {
    docker compose stop app
    docker compose run --rm --no-deps -v "${dir}:/import:ro" app docker/import_data.py
    if ($LASTEXITCODE -ne 0) { Write-Host "Continuing without import." -ForegroundColor Yellow }
} elseif (Test-Path (Join-Path $dir "shellsniffer.db")) {
    Write-Host "Note: the container has its own database. To take over your existing one: .\start-docker.ps1 -ImportData"
}

docker compose up -d --wait
if ($LASTEXITCODE -ne 0) { Fail "Start failed (see above). Is a server from start.ps1 still using the port? Details: docker compose logs app" }

$port = [IO.File]::ReadAllLines($envFile) | Where-Object { $_ -match "^SHELLSNIFFER_PORT=\d+" } | Select-Object -Last 1
$port = if ($port) { $port.Split("=")[1].Trim() } else { "8765" }
Write-Host ""
Write-Host "shellSniffer is running at http://127.0.0.1:$port" -ForegroundColor Green
Write-Host "It keeps running in the background. Stop it with: docker compose down"
Write-Host "Sign a browser in: open http://127.0.0.1:$port/?token=<content of $tokenFile> once."
if (-not $NoBrowser) { Start-Process "http://127.0.0.1:$port/?token=$token" }
