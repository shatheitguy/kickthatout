<#
  adb-debloat
  Remove Google / OEM tracking and bloat apps from Android over ADB. No root.
  Every removal is "uninstall for current user" and can be restored at any time.

  Usage:
    .\debloat.ps1                         interactive menu
    .\debloat.ps1 -Action debloat         go straight to the remove screen
    .\debloat.ps1 -Action debloat -Auto   remove the pre-selected apps, no questions
    .\debloat.ps1 -DryRun                 show what would happen, change nothing
    .\debloat.ps1 -Serial ABC123          pick a device when several are connected
#>
[CmdletBinding()]
param(
    [string]$Serial,
    [ValidateSet('menu', 'debloat', 'battery', 'restore', 'health')]
    [string]$Action = 'menu',
    [switch]$Auto,
    [switch]$DryRun
)

$ErrorActionPreference = 'Continue'
$Version     = '1.0.0'
$Root        = $PSScriptRoot
$ToolsDir    = Join-Path $Root 'platform-tools'
$ReportDir   = Join-Path $Root 'reports'
$CatalogPath = Join-Path $Root 'packages.csv'
$BatteryPath = Join-Path $Root 'battery-apps.csv'
$script:Adb  = $null
$script:Dev  = $null

# ---------------------------------------------------------------- output helpers
function Write-Title([string]$t) {
    Write-Host ''
    Write-Host ('=' * 64) -ForegroundColor DarkCyan
    Write-Host " $t" -ForegroundColor Cyan
    Write-Host ('=' * 64) -ForegroundColor DarkCyan
}
function Write-Ok([string]$t)   { Write-Host "  [OK] $t" -ForegroundColor Green }
function Write-Warn2([string]$t){ Write-Host "  [!]  $t" -ForegroundColor Yellow }
function Write-Err2([string]$t) { Write-Host "  [X]  $t" -ForegroundColor Red }
function Write-Info([string]$t) { Write-Host "  $t" -ForegroundColor Gray }

function Ask([string]$prompt, [string]$default = '') {
    if ($Auto) { return $default }
    $r = Read-Host "  $prompt"
    if ($null -eq $r) { return $default }
    $r = $r.Trim()
    if ($r -eq '') { return $default }
    return $r
}
function Confirm-Yes([string]$prompt, [bool]$defaultYes = $true) {
    if ($Auto) { return $true }
    $hint = if ($defaultYes) { '(Y/n)' } else { '(y/N)' }
    $r = Ask "$prompt $hint" ''
    if ($r -eq '') { return $defaultYes }
    return ($r -match '^(y|yes)$')
}

# ---------------------------------------------------------------- ADB setup
function Find-Adb {
    $candidates = @()
    $candidates += (Join-Path $ToolsDir 'adb.exe')
    $cmd = Get-Command adb.exe -ErrorAction SilentlyContinue
    if ($cmd) { $candidates += $cmd.Source }
    if ($env:ANDROID_HOME)     { $candidates += (Join-Path $env:ANDROID_HOME 'platform-tools\adb.exe') }
    if ($env:ANDROID_SDK_ROOT) { $candidates += (Join-Path $env:ANDROID_SDK_ROOT 'platform-tools\adb.exe') }
    if ($env:LOCALAPPDATA)     { $candidates += (Join-Path $env:LOCALAPPDATA 'Android\Sdk\platform-tools\adb.exe') }
    foreach ($c in $candidates) { if ($c -and (Test-Path $c)) { return $c } }
    return $null
}

function Install-Adb {
    Write-Warn2 'ADB (Android platform-tools) was not found on this PC.'
    if (-not (Confirm-Yes 'Download it now from Google (dl.google.com, about 7 MB)?')) { return $null }
    $url = 'https://dl.google.com/android/repository/platform-tools-latest-windows.zip'
    $zip = Join-Path $env:TEMP ('platform-tools-{0}.zip' -f [guid]::NewGuid().ToString('N'))
    try {
        [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
        $ProgressPreference = 'SilentlyContinue'
        Write-Info "Downloading $url"
        Invoke-WebRequest -Uri $url -OutFile $zip -UseBasicParsing
        Write-Info 'Extracting...'
        Expand-Archive -Path $zip -DestinationPath $Root -Force
    } catch {
        Write-Err2 "Download failed: $($_.Exception.Message)"
        return $null
    } finally {
        Remove-Item $zip -Force -ErrorAction SilentlyContinue
    }
    $p = Join-Path $ToolsDir 'adb.exe'
    if (Test-Path $p) { Write-Ok "ADB installed to $ToolsDir"; return $p }
    Write-Err2 'adb.exe not found after extracting.'
    return $null
}

# Run adb (no device) - returns string lines
function Invoke-AdbRaw {
    $out = & $script:Adb @args 2>&1
    return @($out | ForEach-Object { "$_".TrimEnd() })
}
# Run a shell command on the selected device - one string, returns string lines
function Sh([string]$command) {
    $out = & $script:Adb -s $script:Dev.Serial shell $command 2>&1
    return @($out | ForEach-Object { "$_".TrimEnd() })
}
function Get-Pkgs([string]$flags = '') {
    return @(Sh "pm list packages $flags --user 0" |
        Where-Object { $_ -like 'package:*' } |
        ForEach-Object { $_.Substring(8).Trim() })
}

# ---------------------------------------------------------------- device selection
function Get-Devices {
    $list = @()
    foreach ($l in (Invoke-AdbRaw devices)) {
        if ($l -match '^(\S+)\s+(device|unauthorized|offline|recovery|sideload)$') {
            $list += [pscustomobject]@{ Serial = $matches[1]; State = $matches[2] }
        }
    }
    return , $list
}

function Select-Device {
    while ($true) {
        $devs = @(Get-Devices)
        if ($Serial) { $devs = @($devs | Where-Object { $_.Serial -eq $Serial }) }
        $ready  = @($devs | Where-Object { $_.State -eq 'device' })
        $unauth = @($devs | Where-Object { $_.State -eq 'unauthorized' })

        if ($ready.Count -eq 0) {
            Write-Title 'Connect your Android phone or tablet'
            if ($unauth.Count -gt 0) {
                Write-Warn2 'Device found but NOT authorized.'
                Write-Info  "Unlock it and tap 'Allow' on the 'Allow USB debugging?' popup"
                Write-Info  "(tick 'Always allow from this computer')."
            } else {
                Write-Info "1. Settings > About phone > tap 'Build number' 7 times"
                Write-Info "2. Settings > System > Developer options > turn on 'USB debugging'"
                Write-Info "3. Plug in a USB DATA cable, pick 'File transfer', tap 'Allow'"
            }
            if ($Auto) { Write-Err2 'No authorized device connected.'; return $false }
            $r = Ask 'Press Enter to scan again, or Q to quit' ''
            if ($r -match '^[qQ]') { return $false }
            continue
        }

        $chosen = $ready[0]
        if ($ready.Count -gt 1) {
            Write-Title 'Several devices connected - choose one'
            for ($i = 0; $i -lt $ready.Count; $i++) {
                $m = (& $script:Adb -s $ready[$i].Serial shell getprop ro.product.model 2>$null)
                Write-Host ('  [{0}] {1}  ({2})' -f ($i + 1), "$m".Trim(), $ready[$i].Serial)
            }
            $n = Ask 'Device number' '1'
            $k = 0
            if ([int]::TryParse($n, [ref]$k) -and $k -ge 1 -and $k -le $ready.Count) { $chosen = $ready[$k - 1] }
            else { continue }
        }

        $script:Dev = [pscustomobject]@{ Serial = $chosen.Serial; Maker = ''; Model = ''; Android = '' }
        $info = Sh 'getprop ro.product.manufacturer; getprop ro.product.model; getprop ro.build.version.release'
        if ($info.Count -ge 3) {
            $script:Dev.Maker = $info[0]; $script:Dev.Model = $info[1]; $script:Dev.Android = $info[2]
        }
        return $true
    }
}

# ---------------------------------------------------------------- selection UI
function ConvertFrom-NumberList([string]$s, [int]$max) {
    $res = New-Object System.Collections.Generic.List[int]
    foreach ($part in ($s -split '[,\s]+')) {
        if ($part -match '^(\d+)-(\d+)$') {
            $a = [int]$matches[1]; $b = [int]$matches[2]
            if ($a -gt $b) { $t = $a; $a = $b; $b = $t }
            for ($i = $a; $i -le $b; $i++) { if ($i -ge 1 -and $i -le $max) { $res.Add($i) } }
        } elseif ($part -match '^\d+$') {
            $i = [int]$part
            if ($i -ge 1 -and $i -le $max) { $res.Add($i) }
        }
    }
    return , $res
}

# items: objects with Group, Label, Detail, Default, Selected
# returns the selected items (possibly empty array), or $null when cancelled
function Select-Items($items, [string]$title, [string]$verb) {
    if ($Auto) { return , @($items | Where-Object { $_.Selected }) }
    while ($true) {
        Write-Title $title
        $grp = $null
        for ($i = 0; $i -lt $items.Count; $i++) {
            $it = $items[$i]
            if ($it.Group -ne $grp) {
                $grp = $it.Group
                Write-Host ''
                Write-Host "  -- $grp --" -ForegroundColor DarkYellow
            }
            $mark  = if ($it.Selected) { '[x]' } else { '[ ]' }
            $color = if ($it.Selected) { 'White' } else { 'DarkGray' }
            Write-Host ('  {0,3}. {1} {2}' -f ($i + 1), $mark, $it.Label) -ForegroundColor $color -NoNewline
            if ($it.Detail) { Write-Host "   $($it.Detail)" -ForegroundColor DarkGray } else { Write-Host '' }
        }
        $n = @($items | Where-Object { $_.Selected }).Count
        Write-Host ''
        Write-Host "  $n selected. Type numbers to select/unselect (e.g. 1,3,5-9)" -ForegroundColor Cyan
        Write-Host "  A = all   N = none   D = defaults   Enter = $verb   Q = back" -ForegroundColor Cyan
        $r = Ask '>' ''
        if ($r -eq '')          { return , @($items | Where-Object { $_.Selected }) }
        elseif ($r -match '^[qQ]$') { return $null }
        elseif ($r -match '^[aA]$') { foreach ($it in $items) { $it.Selected = $true } }
        elseif ($r -match '^[nN]$') { foreach ($it in $items) { $it.Selected = $false } }
        elseif ($r -match '^[dD]$') { foreach ($it in $items) { $it.Selected = $it.Default } }
        else {
            $nums = ConvertFrom-NumberList $r $items.Count
            if ($nums.Count -eq 0) { Write-Warn2 "Didn't understand '$r'" }
            foreach ($k in $nums) { $items[$k - 1].Selected = -not $items[$k - 1].Selected }
        }
    }
}

# ---------------------------------------------------------------- reports
function New-Section([string]$title, $rows) {
    $rows = @($rows)
    $o = @("== $title ($($rows.Count)) ==")
    if ($rows.Count -gt 0) { $o += @($rows | ForEach-Object { "  $_" }) } else { $o += '  (none)' }
    $o += ''
    return , $o
}

function Save-Report([string]$kind, [string[]]$body) {
    if (-not (Test-Path $ReportDir)) { New-Item -ItemType Directory -Path $ReportDir | Out-Null }
    $safe = ('{0}_{1}' -f $script:Dev.Maker, $script:Dev.Model) -replace '[^A-Za-z0-9_-]', ''
    $path = Join-Path $ReportDir ('{0}_{1}_{2}.txt' -f (Get-Date -Format 'yyyyMMdd-HHmmss'), $kind, $safe)
    $head = @(
        "adb-debloat $Version - $kind report",
        "Date:    $(Get-Date -Format 'yyyy-MM-dd HH:mm:ss')",
        "Device:  $($script:Dev.Maker) $($script:Dev.Model) (Android $($script:Dev.Android))",
        "Serial:  $($script:Dev.Serial)"
    )
    if ($DryRun) { $head += 'MODE:    DRY RUN - nothing was changed' }
    $head += ''
    ($head + $body) | Set-Content -Path $path -Encoding UTF8

    Write-Title "Report - $kind"
    foreach ($l in $body) {
        if ($l -like '== *') { Write-Host "  $l" -ForegroundColor Cyan } else { Write-Host "  $l" }
    }
    Write-Info "Saved: $path"
}

# ---------------------------------------------------------------- 1. debloat
function Invoke-Debloat {
    if (-not (Test-Path $CatalogPath)) { Write-Err2 "packages.csv not found next to the script."; return }
    $catalog = @(Import-Csv $CatalogPath)
    Write-Info 'Scanning apps on the device...'
    $installed = @{}; foreach ($p in (Get-Pkgs '')) { $installed[$p] = $true }
    $known     = @{}; foreach ($p in (Get-Pkgs '-u')) { $known[$p] = $true }

    $items = @(); $already = @(); $missing = @()
    foreach ($c in $catalog) {
        if ($installed.ContainsKey($c.Package)) {
            $def = ($c.Preselect -eq 'Y')
            $d = $c.Package
            if ($c.Risk -eq 'caution' -and $c.Notes) { $d += "  (! $($c.Notes))" }
            $items += [pscustomobject]@{ Package = $c.Package; Group = $c.Category; Label = $c.Name; Detail = $d; Default = $def; Selected = $def }
        } elseif ($known.ContainsKey($c.Package)) {
            $already += $c
        } else {
            $missing += $c
        }
    }
    Write-Info ('{0} removable apps found, {1} already removed, {2} not on this device.' -f $items.Count, $already.Count, $missing.Count)

    $chosen = @()
    if ($items.Count -gt 0) {
        $sel = Select-Items $items "REMOVE apps - $($script:Dev.Maker) $($script:Dev.Model)" 'remove selected'
        if ($null -eq $sel) { return }
        $chosen = @($sel)
        if ($chosen.Count -gt 0 -and -not (Confirm-Yes "Remove $($chosen.Count) app(s) now?")) { return }
    }

    $removed = @(); $failed = @()
    foreach ($it in $chosen) {
        if ($DryRun) { $r = 'Success (dry run)' }
        else { $r = (Sh "pm uninstall -k --user 0 $($it.Package)") -join ' ' }
        if ($r -match 'Success') { $removed += $it; Write-Ok $it.Label }
        else { $failed += "$($it.Label)  [$($it.Package)]  -> $r"; Write-Err2 "$($it.Label): $r" }
    }

    if (-not $DryRun -and @($removed | Where-Object { $_.Package -eq 'com.google.android.googlequicksearchbox' }).Count -gt 0) {
        Sh 'cmd role clear-role-holders android.app.role.ASSISTANT' | Out-Null
        Write-Info 'Default digital assistant set to none.'
    }

    $kept = @($items | Where-Object { -not $_.Selected })
    $body  = @()
    $body += New-Section 'REMOVED' ($removed | ForEach-Object { "$($_.Label)  [$($_.Package)]" })
    $body += New-Section 'FAILED' $failed
    $body += New-Section 'ALREADY REMOVED EARLIER' ($already | ForEach-Object { "$($_.Name)  [$($_.Package)]" })
    $body += New-Section 'NOT FOUND ON THIS DEVICE' ($missing | ForEach-Object { "$($_.Name)  [$($_.Package)]" })
    $body += New-Section 'KEPT (not selected)' ($kept | ForEach-Object { "$($_.Label)  [$($_.Package)]" })
    Save-Report 'debloat' $body
    if ($removed.Count -gt 0) { Write-Info 'Tip: restart the device once to clear leftover background jobs.' }
}

# ---------------------------------------------------------------- 2. battery
function Invoke-Battery {
    $presets = @{}
    if (Test-Path $BatteryPath) { foreach ($b in (Import-Csv $BatteryPath)) { $presets[$b.Package] = $b } }
    $apps = @(Get-Pkgs '-3' | Sort-Object)
    if ($apps.Count -eq 0) { Write-Warn2 'No user-installed apps found.'; return }

    Write-Info 'Reading current background settings...'
    $state = @{}
    $cmd = 'for p in ' + ($apps -join ' ') + '; do echo $p $(cmd appops get $p RUN_ANY_IN_BACKGROUND); done'
    foreach ($l in (Sh $cmd)) {
        $parts = $l -split '\s+', 2
        if ($parts.Count -ge 1 -and $parts[0]) { $state[$parts[0]] = ($l -match 'RUN_ANY_IN_BACKGROUND: ignore') }
    }

    $items = @()
    foreach ($p in $apps) {
        $restricted = [bool]$state[$p]
        $pre = $presets[$p]
        $label = if ($pre) { $pre.Name } else { $p }
        $detail = ''
        if ($pre) { $detail = $p }
        if ($restricted) { $detail = ($detail + '  (now: restricted)').Trim() }
        if ($pre -and $pre.Notes) { $detail += "  (! $($pre.Notes))" }
        $def = $restricted -or ($pre -and $pre.Preselect -eq 'Y')
        $group = if ($pre) { 'Suggested' } else { 'Other installed apps' }
        $items += [pscustomobject]@{ Package = $p; Group = $group; Label = $label; Detail = $detail; Default = $def; Selected = $def; WasRestricted = $restricted; Sort = $(if ($pre) { 0 } else { 1 }) }
    }
    $items = @($items | Sort-Object Sort, Label)

    Write-Info 'Selected [x] = background battery RESTRICTED. Unselect to allow again.'
    $sel = Select-Items $items "BACKGROUND BATTERY - $($script:Dev.Maker) $($script:Dev.Model)" 'apply'
    if ($null -eq $sel) { return }

    $toRestrict = @($items | Where-Object { $_.Selected -and -not $_.WasRestricted })
    $toAllow    = @($items | Where-Object { -not $_.Selected -and $_.WasRestricted })
    $unchanged  = @($items | Where-Object { $_.Selected -and $_.WasRestricted })
    if (($toRestrict.Count + $toAllow.Count) -eq 0) { Write-Info 'Nothing to change.'; return }
    if (-not (Confirm-Yes "Restrict $($toRestrict.Count), allow $($toAllow.Count) app(s)?")) { return }

    $done = @(); $allowed = @(); $failed = @()
    foreach ($it in $toRestrict) {
        if (-not $DryRun) { Sh "cmd appops set $($it.Package) RUN_ANY_IN_BACKGROUND ignore; am set-standby-bucket $($it.Package) restricted" | Out-Null }
        $ok = $DryRun -or ((Sh "cmd appops get $($it.Package) RUN_ANY_IN_BACKGROUND") -join ' ') -match 'ignore'
        if ($ok) { $done += "$($it.Label)  [$($it.Package)]"; Write-Ok "Restricted: $($it.Label)" }
        else { $failed += "$($it.Label)  [$($it.Package)]"; Write-Err2 "Failed: $($it.Label)" }
    }
    foreach ($it in $toAllow) {
        if (-not $DryRun) { Sh "cmd appops set $($it.Package) RUN_ANY_IN_BACKGROUND allow; am set-standby-bucket $($it.Package) active" | Out-Null }
        $ok = $DryRun -or ((Sh "cmd appops get $($it.Package) RUN_ANY_IN_BACKGROUND") -join ' ') -notmatch 'ignore'
        if ($ok) { $allowed += "$($it.Label)  [$($it.Package)]"; Write-Ok "Allowed: $($it.Label)" }
        else { $failed += "$($it.Label)  [$($it.Package)]"; Write-Err2 "Failed: $($it.Label)" }
    }

    $body  = @()
    $body += New-Section 'RESTRICTED NOW' $done
    $body += New-Section 'ALLOWED AGAIN' $allowed
    $body += New-Section 'ALREADY RESTRICTED' ($unchanged | ForEach-Object { "$($_.Label)  [$($_.Package)]" })
    $body += New-Section 'FAILED' $failed
    Save-Report 'battery' $body
}

# ---------------------------------------------------------------- 3. restore
function Invoke-Restore {
    $names = @{}; $cats = @{}
    if (Test-Path $CatalogPath) { foreach ($c in (Import-Csv $CatalogPath)) { $names[$c.Package] = $c.Name; $cats[$c.Package] = $c.Category } }
    Write-Info 'Looking for removed apps...'
    $installed = @{}; foreach ($p in (Get-Pkgs '')) { $installed[$p] = $true }
    $removedPk = @(Get-Pkgs '-u' | Where-Object { -not $installed.ContainsKey($_) } | Sort-Object)
    if ($removedPk.Count -eq 0) { Write-Ok 'No removed apps found - nothing to restore.'; return }

    $items = @()
    foreach ($p in $removedPk) {
        $label = if ($names[$p]) { $names[$p] } else { $p }
        $group = if ($cats[$p]) { $cats[$p] } else { 'Other' }
        $items += [pscustomobject]@{ Package = $p; Group = $group; Label = $label; Detail = $(if ($names[$p]) { $p } else { '' }); Default = $false; Selected = $false }
    }
    $items = @($items | Sort-Object Group, Label)
    $sel = Select-Items $items "RESTORE apps - $($script:Dev.Maker) $($script:Dev.Model)" 'restore selected'
    if ($null -eq $sel) { return }
    $chosen = @($sel)
    if ($chosen.Count -eq 0) { Write-Info 'Nothing selected.'; return }
    if (-not (Confirm-Yes "Restore $($chosen.Count) app(s)?")) { return }

    $ok = @(); $failed = @()
    foreach ($it in $chosen) {
        if ($DryRun) { $r = 'installed for user (dry run)' }
        else { $r = (Sh "cmd package install-existing --user 0 $($it.Package)") -join ' ' }
        if ($r -match 'installed for user') { $ok += "$($it.Label)  [$($it.Package)]"; Write-Ok $it.Label }
        else { $failed += "$($it.Label)  [$($it.Package)]  -> $r"; Write-Err2 "$($it.Label): $r" }
    }
    $body  = @()
    $body += New-Section 'RESTORED' $ok
    $body += New-Section 'FAILED' $failed
    Save-Report 'restore' $body
}

# ---------------------------------------------------------------- 4. health
function Show-Health {
    Write-Title "Health check - $($script:Dev.Maker) $($script:Dev.Model)"
    $sim  = (Sh 'getprop gsm.sim.state') -join ''
    $op   = (Sh 'getprop gsm.operator.alpha') -join ''
    $svc  = @(Sh 'dumpsys telephony.registry' | Where-Object { $_ -match 'mServiceState=' }) | Select-Object -First 1
    $voice = 'unknown'; $data = 'unknown'
    if ($svc -match 'mVoiceRegState=\d+\((\w+)\)') { $voice = $matches[1] }
    if ($svc -match 'mDataRegState=\d+\((\w+)\)')  { $data  = $matches[1] }
    $wifi = @(Sh 'cmd wifi status') | Select-Object -First 1
    $batt = Sh 'dumpsys battery'
    $level = ($batt | Where-Object { $_ -match '^\s*level:' }) -replace '\D', ''
    $up = ((Sh 'cat /proc/uptime') -join '' -split '\s')[0]
    $days = [math]::Round([double]$up / 86400, 1)

    Write-Info "SIM:            $sim  $op"
    if ($voice -eq 'IN_SERVICE') { Write-Ok "Calls:          $voice" } else { Write-Warn2 "Calls:          $voice" }
    if ($data -eq 'IN_SERVICE')  { Write-Ok "Mobile data:    $data" }  else { Write-Warn2 "Mobile data:    $data" }
    Write-Info "Wi-Fi:          $wifi"
    Write-Info "Battery:        $level %"
    Write-Info "Up for:         $days days since last restart"
    if ($days -ge 7) { Write-Warn2 'Restarting about once a week helps battery life.' }
}

# ---------------------------------------------------------------- main
Clear-Host
Write-Host ''
Write-Host "  adb-debloat $Version  -  remove tracking & bloat from Android (no root)" -ForegroundColor Cyan
if ($DryRun) { Write-Warn2 'DRY RUN - nothing on the device will be changed.' }

$script:Adb = Find-Adb
if (-not $script:Adb) { $script:Adb = Install-Adb }
if (-not $script:Adb) { Write-Err2 'ADB is required. Exiting.'; exit 1 }
Invoke-AdbRaw start-server | Out-Null
Write-Info "ADB: $script:Adb"

if (-not (Select-Device)) { exit 1 }

switch ($Action) {
    'debloat' { Invoke-Debloat; exit 0 }
    'battery' { Invoke-Battery; exit 0 }
    'restore' { Invoke-Restore; exit 0 }
    'health'  { Show-Health;    exit 0 }
}

while ($true) {
    Write-Title "Device: $($script:Dev.Maker) $($script:Dev.Model)  (Android $($script:Dev.Android))  [$($script:Dev.Serial)]"
    Write-Host '  [1] Scan & remove tracking / bloat apps'
    Write-Host '  [2] Restrict background battery for apps'
    Write-Host '  [3] Restore removed apps'
    Write-Host '  [4] Health check (SIM, network, battery)'
    Write-Host '  [5] Switch device'
    Write-Host '  [6] Restart device'
    Write-Host '  [0] Exit'
    $c = Ask 'Choose' ''
    switch ($c) {
        '1' { Invoke-Debloat }
        '2' { Invoke-Battery }
        '3' { Invoke-Restore }
        '4' { Show-Health }
        '5' { $Serial = $null; if (-not (Select-Device)) { exit 0 } }
        '6' { if (Confirm-Yes 'Restart the device now?') { & $script:Adb -s $script:Dev.Serial reboot 2>&1 | Out-Null; Write-Ok 'Restarting. Reconnect when it is back.'; if (-not (Select-Device)) { exit 0 } } }
        '0' { exit 0 }
        default { }
    }
}
