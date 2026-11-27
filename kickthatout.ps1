<#
  KickThatOut
  Kick Google / OEM tracking and bloat apps from Android over ADB. No root.
  Every removal is "uninstall for current user" and can be restored at any time.

  Usage:
    .\kickthatout.ps1                         interactive menu
    .\kickthatout.ps1 -Action debloat         go straight to the remove screen
    .\kickthatout.ps1 -Action debloat -Auto   remove the pre-selected apps, no questions
    .\kickthatout.ps1 -DryRun                 show what would happen, change nothing
    .\kickthatout.ps1 -Serial ABC123          pick a device when several are connected
#>
[CmdletBinding()]
param(
    [string]$Serial,
    [ValidateSet('menu', 'debloat', 'battery', 'restore', 'health')]
    [string]$Action = 'menu',
    [switch]$Auto,
    [switch]$DryRun,
    [switch]$NoAnim
)

$ErrorActionPreference = 'Continue'
$AppName     = 'KickThatOut'
$Version     = '1.2.0'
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

# ---------------------------------------------------------------- animations
# Bouncing-bar spinner shown until $Done returns $true.
function Wait-WithSpinner([string]$Message, [scriptblock]$Done) {
    $w = 12; $blk = 4; $pos = 0; $dir = 1; $sw = [Diagnostics.Stopwatch]::StartNew()
    $dots = @('   ', '.  ', '.. ', '...')
    try { [Console]::CursorVisible = $false } catch { }
    while (-not (& $Done)) {
        $bar = (' ' * $pos) + ('=' * $blk) + (' ' * ($w - $blk - $pos))
        $d = $dots[[int]($sw.ElapsedMilliseconds / 300) % 4]
        Write-Host -NoNewline ("`r  [{0}] {1}{2} {3,4:N1}s " -f $bar, $Message, $d, $sw.Elapsed.TotalSeconds) -ForegroundColor Cyan
        $pos += $dir
        if ($pos -ge ($w - $blk) -or $pos -le 0) { $dir = -$dir }
        Start-Sleep -Milliseconds 70
    }
    Write-Host -NoNewline ("`r" + (' ' * ([Math]::Min(100, $Message.Length + 34))) + "`r")
    try { [Console]::CursorVisible = $true } catch { }
}

# Progress bar line: [#########.........]  45%  9/20  label
function Write-ProgressLine([int]$Done, [int]$Total, [string]$Label) {
    $w = 24
    $fill = if ($Total -gt 0) { [int][Math]::Round($w * $Done / $Total) } else { 0 }
    $pct  = if ($Total -gt 0) { [int](100 * $Done / $Total) } else { 0 }
    $lab  = if ($Label.Length -gt 34) { $Label.Substring(0, 33) + '~' } else { $Label.PadRight(34) }
    Write-Host -NoNewline ("`r  [{0}{1}] {2,3}%  {3}/{4}  {5}" -f ('#' * $fill), ('.' * ($w - $fill)), $pct, $Done, $Total, $lab) -ForegroundColor Cyan
}
function Clear-Line { Write-Host -NoNewline ("`r" + (' ' * 90) + "`r") }

# Banner: "KICK THAT OUT" drawn row by row, one colour per word
$Font = @{
    'K' = @(' _  __', '| |/ /', '| '' / ', '| . \ ', '|_|\_\')
    'I' = @(' ___ ', '|_ _|', ' | | ', ' | | ', '|___|')
    'C' = @('  ____ ', ' / ___|', '| |    ', '| |___ ', ' \____|')
    'T' = @(' _____ ', '|_   _|', '  | |  ', '  | |  ', '  |_|  ')
    'H' = @(' _   _ ', '| | | |', '| |_| |', '|  _  |', '|_| |_|')
    'A' = @('    _    ', '   / \   ', '  / _ \  ', ' / ___ \ ', '/_/   \_\')
    'O' = @('  ___  ', ' / _ \ ', '| | | |', '| |_| |', ' \___/ ')
    'U' = @(' _   _ ', '| | | |', '| | | |', '| |_| |', ' \___/ ')
}
$BannerWords   = @('KICK', 'THAT', 'OUT')
$BannerColors  = @('Cyan', 'White', 'Red')
$Rainbow       = @('Red', 'Yellow', 'Green', 'Cyan', 'Blue', 'Magenta')
$BannerTagline = "$AppName v$Version  -  kick trackers & bloat off your Android. No root."

# Builds the 5 text rows plus, for every column, which word it belongs to (-1 = gap)
function Get-BannerData {
    $rows = @('', '', '', '', '')
    $map = New-Object System.Collections.Generic.List[int]
    for ($w = 0; $w -lt $BannerWords.Count; $w++) {
        foreach ($ch in $BannerWords[$w].ToCharArray()) {
            $g = $Font[[string]$ch]
            for ($r = 0; $r -lt 5; $r++) { $rows[$r] += $g[$r] }
            for ($k = 0; $k -lt $g[0].Length; $k++) { $map.Add($w) }
        }
        if ($w -lt $BannerWords.Count - 1) {
            for ($r = 0; $r -lt 5; $r++) { $rows[$r] += ' ' }
            $map.Add(-1)
        }
    }
    return @{ Rows = $rows; Map = $map.ToArray() }
}

# Draws the banner rows (only the first $Upto columns) using $ColorOf(column) -> colour name
function Write-BannerFrame($Data, [int]$Upto, [scriptblock]$ColorOf, [int]$Top) {
    for ($r = 0; $r -lt 5; $r++) {
        [Console]::SetCursorPosition(0, $Top + $r)
        Write-Host -NoNewline ' '
        $row = $Data.Rows[$r]
        $n = [Math]::Min($Upto, $row.Length)
        $i = 0
        while ($i -lt $n) {
            $c = & $ColorOf $i
            $j = $i + 1
            while ($j -lt $n -and (& $ColorOf $j) -eq $c) { $j++ }
            Write-Host -NoNewline $row.Substring($i, $j - $i) -ForegroundColor $c
            $i = $j
        }
        if ($n -lt $row.Length) { Write-Host -NoNewline (' ' * ($row.Length - $n)) }
    }
}

function Test-KeySkip {
    try { if ([Console]::KeyAvailable) { [void][Console]::ReadKey($true); return $true } } catch { }
    return $false
}

function Show-Banner {
    $data = Get-BannerData
    $final = { param($i) $m = $data.Map[$i]; if ($m -lt 0) { 'Gray' } else { $BannerColors[$m] } }

    $canAnimate = $true
    try {
        if ([Console]::IsOutputRedirected -or [Console]::WindowWidth -lt 80) { $canAnimate = $false }
    } catch { $canAnimate = $false }
    if ($NoAnim -or $Auto) { $canAnimate = $false }

    if (-not $canAnimate) {
        # simple static banner
        Write-Host ''
        for ($r = 0; $r -lt 5; $r++) {
            Write-Host -NoNewline ' '
            $row = $data.Rows[$r]; $i = 0
            while ($i -lt $row.Length) {
                $c = & $final $i; $j = $i + 1
                while ($j -lt $row.Length -and (& $final $j) -eq $c) { $j++ }
                Write-Host -NoNewline $row.Substring($i, $j - $i) -ForegroundColor $c
                $i = $j
            }
            Write-Host ''
        }
        Write-Host ''
        Write-Host "   $BannerTagline" -ForegroundColor Gray
        return
    }

    $width = $data.Rows[0].Length
    try { [Console]::CursorVisible = $false } catch { }
    Write-Host ("`n" * 9)
    $top = [Console]::CursorTop - 9
    $skip = $false

    # 1) rainbow wipe-in, left to right
    $shift = 0
    $rainbowFx = { param($i) $Rainbow[([int][Math]::Floor($i / 5) + $shift) % $Rainbow.Count] }
    for ($c = 0; $c -le $width -and -not $skip; $c += 4) {
        Write-BannerFrame $data $c $rainbowFx $top
        Start-Sleep -Milliseconds 12
        $skip = Test-KeySkip
    }

    # 2) rainbow shimmer sweeping across
    for ($f = 0; $f -lt 14 -and -not $skip; $f++) {
        $shift = $Rainbow.Count * 10 - $f
        Write-BannerFrame $data $width $rainbowFx $top
        Start-Sleep -Milliseconds 45
        $skip = Test-KeySkip
    }

    # 3) white flash, then settle into the final colours
    if (-not $skip) {
        Write-BannerFrame $data $width { 'White' } $top
        Start-Sleep -Milliseconds 90
    }
    Write-BannerFrame $data $width $final $top

    # 4) a little guy kicks the bloat off the screen
    $y = $top + 6
    $box = '[BLOAT]'
    $maxX = [Math]::Min([Console]::WindowWidth - 2, 78)
    if (-not $skip) {
        for ($x = 1; $x -le 9 -and -not $skip; $x++) {
            [Console]::SetCursorPosition(0, $y)
            Write-Host -NoNewline ((' ' * $x) + '(o_o)') -ForegroundColor Yellow
            Write-Host -NoNewline (' ' * (16 - $x - 5))
            Write-Host -NoNewline $box -ForegroundColor Red
            Start-Sleep -Milliseconds 45
            $skip = Test-KeySkip
        }
        $bx = 17
        while ($bx + $box.Length -lt $maxX -and -not $skip) {
            [Console]::SetCursorPosition(0, $y)
            Write-Host -NoNewline ((' ' * 9) + "(>'o')>") -ForegroundColor Yellow
            Write-Host -NoNewline (' ' + ('~' * [Math]::Max(0, $bx - 17))) -ForegroundColor DarkGray
            Write-Host -NoNewline $box -ForegroundColor Red
            $bx += 4
            Start-Sleep -Milliseconds 25
            $skip = Test-KeySkip
        }
    }
    [Console]::SetCursorPosition(0, $y)
    Write-Host -NoNewline (' ' * $maxX)
    [Console]::SetCursorPosition(0, $y)
    Write-Host -NoNewline "         (^o^)/ " -ForegroundColor Yellow
    Write-Host -NoNewline 'bloat kicked out!' -ForegroundColor Green

    # 5) tagline types itself out
    [Console]::SetCursorPosition(3, $top + 8)
    foreach ($ch in $BannerTagline.ToCharArray()) {
        Write-Host -NoNewline $ch -ForegroundColor Gray
        if (-not $skip) { Start-Sleep -Milliseconds 6 }
    }
    [Console]::SetCursorPosition(0, $top + 9)
    try { [Console]::CursorVisible = $true } catch { }
}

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
        Write-Info "Source: $url"
        $wc = New-Object System.Net.WebClient
        $task = $wc.DownloadFileTaskAsync($url, $zip)
        Wait-WithSpinner 'Downloading ADB' { $task.IsCompleted }
        if ($task.IsFaulted) { throw $task.Exception.InnerException }
        $wc.Dispose()
        Write-Ok ('Downloaded ({0:N1} MB)' -f ((Get-Item $zip).Length / 1MB))
        $ps = [powershell]::Create().AddScript({ param($z, $d) $ProgressPreference = 'SilentlyContinue'; Expand-Archive -Path $z -DestinationPath $d -Force }).AddArgument($zip).AddArgument($Root)
        $h = $ps.BeginInvoke()
        Wait-WithSpinner 'Extracting' { $h.IsCompleted }
        $ps.EndInvoke($h) | Out-Null
        $ps.Dispose()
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

# Run adb with a list of arguments. With -Message, shows a spinner while it runs.
function Invoke-Adb([string[]]$AdbArgs, [string]$Message = '') {
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = $script:Adb
    $psi.Arguments = (@($AdbArgs | ForEach-Object { if ($_ -match '\s') { '"' + $_ + '"' } else { $_ } })) -join ' '
    $psi.UseShellExecute = $false
    $psi.CreateNoWindow = $true
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $p = [System.Diagnostics.Process]::Start($psi)
    $outTask = $p.StandardOutput.ReadToEndAsync()
    $errTask = $p.StandardError.ReadToEndAsync()
    if ($Message) { Wait-WithSpinner $Message { $p.HasExited } }
    $p.WaitForExit()
    $text = $outTask.Result + $errTask.Result
    return @($text -split "`r?`n" | ForEach-Object { $_.TrimEnd() } | Where-Object { $_ -ne '' })
}
function Invoke-AdbRaw { return Invoke-Adb -AdbArgs $args }
# Run a shell command on the selected device - one string, returns string lines
function Sh([string]$command, [string]$Message = '') {
    return Invoke-Adb -AdbArgs @('-s', $script:Dev.Serial, 'shell', $command) -Message $Message
}
function Get-Pkgs([string]$flags = '', [string]$Message = '') {
    return @(Sh "pm list packages $flags --user 0" $Message |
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
        $info = Sh 'getprop ro.product.manufacturer; getprop ro.product.model; getprop ro.build.version.release' 'Reading device info'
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
        "$AppName $Version - $kind report",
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
    $installed = @{}; foreach ($p in (Get-Pkgs '' 'Scanning installed apps')) { $installed[$p] = $true }
    $known     = @{}; foreach ($p in (Get-Pkgs '-u' 'Checking removed apps')) { $known[$p] = $true }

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
        $sel = Select-Items $items "KICK OUT apps - $($script:Dev.Maker) $($script:Dev.Model)" 'kick them out'
        if ($null -eq $sel) { return }
        $chosen = @($sel)
        if ($chosen.Count -gt 0 -and -not (Confirm-Yes "Kick out $($chosen.Count) app(s) now?")) { return }
    }

    $removed = @(); $failed = @(); $n = 0
    foreach ($it in $chosen) {
        Write-ProgressLine $n $chosen.Count "Kicking out $($it.Label)"
        if ($DryRun) { Start-Sleep -Milliseconds 120; $r = 'Success (dry run)' }
        else { $r = (Sh "pm uninstall -k --user 0 $($it.Package)") -join ' ' }
        $n++
        Clear-Line
        if ($r -match 'Success') { $removed += $it; Write-Ok $it.Label }
        else { $failed += "$($it.Label)  [$($it.Package)]  -> $r"; Write-Err2 "$($it.Label): $r" }
    }
    if ($chosen.Count -gt 0) { Write-ProgressLine $n $chosen.Count 'Done'; Write-Host '' }

    if (-not $DryRun -and @($removed | Where-Object { $_.Package -eq 'com.google.android.googlequicksearchbox' }).Count -gt 0) {
        Sh 'cmd role clear-role-holders android.app.role.ASSISTANT' | Out-Null
        Write-Info 'Default digital assistant set to none.'
    }

    $kept = @($items | Where-Object { -not $_.Selected })
    $body  = @()
    $body += New-Section 'KICKED OUT' ($removed | ForEach-Object { "$($_.Label)  [$($_.Package)]" })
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
    $apps = @(Get-Pkgs '-3' 'Scanning installed apps' | Sort-Object)
    if ($apps.Count -eq 0) { Write-Warn2 'No user-installed apps found.'; return }

    $state = @{}
    $cmd = 'for p in ' + ($apps -join ' ') + '; do echo $p $(cmd appops get $p RUN_ANY_IN_BACKGROUND); done'
    foreach ($l in (Sh $cmd 'Reading background settings')) {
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
    $total = $toRestrict.Count + $toAllow.Count; $n = 0
    foreach ($it in $toRestrict) {
        Write-ProgressLine $n $total "Restricting $($it.Label)"; $n++
        if ($DryRun) { Start-Sleep -Milliseconds 120 }
        Clear-Line
        if (-not $DryRun) { Sh "cmd appops set $($it.Package) RUN_ANY_IN_BACKGROUND ignore; am set-standby-bucket $($it.Package) restricted" | Out-Null }
        $ok = $DryRun -or ((Sh "cmd appops get $($it.Package) RUN_ANY_IN_BACKGROUND") -join ' ') -match 'ignore'
        if ($ok) { $done += "$($it.Label)  [$($it.Package)]"; Write-Ok "Restricted: $($it.Label)" }
        else { $failed += "$($it.Label)  [$($it.Package)]"; Write-Err2 "Failed: $($it.Label)" }
    }
    foreach ($it in $toAllow) {
        Write-ProgressLine $n $total "Allowing $($it.Label)"; $n++
        if ($DryRun) { Start-Sleep -Milliseconds 120 }
        Clear-Line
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
    $installed = @{}; foreach ($p in (Get-Pkgs '' 'Scanning installed apps')) { $installed[$p] = $true }
    $removedPk = @(Get-Pkgs '-u' 'Looking for removed apps' | Where-Object { -not $installed.ContainsKey($_) } | Sort-Object)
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

    $ok = @(); $failed = @(); $n = 0
    foreach ($it in $chosen) {
        Write-ProgressLine $n $chosen.Count "Restoring $($it.Label)"; $n++
        if ($DryRun) { Start-Sleep -Milliseconds 120; $r = 'installed for user (dry run)' }
        else { $r = (Sh "cmd package install-existing --user 0 $($it.Package)") -join ' ' }
        Clear-Line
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
    $svc  = @(Sh 'dumpsys telephony.registry' 'Checking mobile network' | Where-Object { $_ -match 'mServiceState=' }) | Select-Object -First 1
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
try { Clear-Host } catch { }
Show-Banner
if ($DryRun) { Write-Warn2 'DRY RUN - nothing on the device will be changed.' }

$script:Adb = Find-Adb
if (-not $script:Adb) { $script:Adb = Install-Adb }
if (-not $script:Adb) { Write-Err2 'ADB is required. Exiting.'; exit 1 }
Invoke-Adb -AdbArgs @('start-server') -Message 'Starting ADB' | Out-Null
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
    Write-Host '  [1] Kick out tracking / bloat apps'
    Write-Host '  [2] Restrict background battery for apps'
    Write-Host '  [3] Let apps back in (restore)'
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
