# KickThatOut one-line launcher. Run in PowerShell:
#   irm https://raw.githubusercontent.com/shatheitguy/kickthatout/main/get.ps1 | iex
# Downloads (or updates) the tool into %LOCALAPPDATA%\KickThatOut and starts it.
# Your reports\ and platform-tools\ folders are kept when updating.

$ErrorActionPreference = 'Stop'
$repo = 'shatheitguy/kickthatout'
$dest = Join-Path $env:LOCALAPPDATA 'KickThatOut'
[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
$ProgressPreference = 'SilentlyContinue'

$id  = [guid]::NewGuid().ToString('N')
$zip = Join-Path $env:TEMP "kickthatout-$id.zip"
$tmp = Join-Path $env:TEMP "kickthatout-$id"
try {
    Write-Host "Downloading KickThatOut from github.com/$repo ..." -ForegroundColor Cyan
    Invoke-WebRequest -Uri "https://github.com/$repo/archive/refs/heads/main.zip" -OutFile $zip -UseBasicParsing
    Expand-Archive -Path $zip -DestinationPath $tmp -Force
    $src = Get-ChildItem -Path $tmp -Directory | Select-Object -First 1
    New-Item -ItemType Directory -Force -Path $dest | Out-Null
    Copy-Item -Path (Join-Path $src.FullName '*') -Destination $dest -Recurse -Force
    Write-Host "Installed to $dest"
} finally {
    Remove-Item -Path $zip, $tmp -Recurse -Force -ErrorAction SilentlyContinue
}

& powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $dest 'kickthatout.ps1')
