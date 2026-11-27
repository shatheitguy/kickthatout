# adb-debloat one-line launcher. Run in PowerShell:
#   irm https://raw.githubusercontent.com/shatheitguy/adb-debloat/main/get.ps1 | iex
# Downloads (or updates) the tool into %LOCALAPPDATA%\adb-debloat and starts it.
# Your reports\ and platform-tools\ folders are kept when updating.

$ErrorActionPreference = 'Stop'
$repo = 'shatheitguy/adb-debloat'
$dest = Join-Path $env:LOCALAPPDATA 'adb-debloat'
[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
$ProgressPreference = 'SilentlyContinue'

$id  = [guid]::NewGuid().ToString('N')
$zip = Join-Path $env:TEMP "adb-debloat-$id.zip"
$tmp = Join-Path $env:TEMP "adb-debloat-$id"
try {
    Write-Host "Downloading adb-debloat from github.com/$repo ..."
    Invoke-WebRequest -Uri "https://github.com/$repo/archive/refs/heads/main.zip" -OutFile $zip -UseBasicParsing
    Expand-Archive -Path $zip -DestinationPath $tmp -Force
    $src = Get-ChildItem -Path $tmp -Directory | Select-Object -First 1
    New-Item -ItemType Directory -Force -Path $dest | Out-Null
    Copy-Item -Path (Join-Path $src.FullName '*') -Destination $dest -Recurse -Force
    Write-Host "Installed to $dest"
} finally {
    Remove-Item -Path $zip, $tmp -Recurse -Force -ErrorAction SilentlyContinue
}

& powershell.exe -NoProfile -ExecutionPolicy Bypass -File (Join-Path $dest 'debloat.ps1')
