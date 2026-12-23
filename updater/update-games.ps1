# "Update Games" for the Windows PC: the same game zips the TV Mac downloads (the "games" release, put there by
# ../publish.sh on the MacBook). Each zip holds a Mac .app; inside it, Contents/Resources/<folder>/index.html is the
# whole game, so this unpacks that folder and makes a desktop shortcut that opens it full screen in Chrome (or Edge).
#
# First time, in PowerShell on the PC (one line):
#   curl.exe -fsSLo "$env:TEMP\update-games.ps1" https://github.com/sean-bostic/kids-games-downloads/releases/download/games/update-games.ps1; powershell -ExecutionPolicy Bypass -File "$env:TEMP\update-games.ps1"
# After that: double-click "Update Games" on the desktop.
#
# Windows PowerShell 5.1 (built into Windows 10), ASCII only (5.1 reads a file with no BOM as ANSI).
# curl.exe (built in since Windows 10 1803) doesn't mark files as downloaded from the internet, so no SmartScreen prompts.
# Installs for the signed-in user only: run it once in each Windows account that should have the games.

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
$Base = 'https://github.com/sean-bostic/kids-games-downloads/releases/download/games'
$Home_ = Join-Path $env:LOCALAPPDATA 'FamilyGames'
$GamesDir = Join-Path $Home_ 'games'
$Profiles = Join-Path $Home_ 'profiles'
$Desktop = [Environment]::GetFolderPath('Desktop')
$StartDir = Join-Path ([Environment]::GetFolderPath('Programs')) 'Family Games'
$Self = Join-Path $Home_ 'update-games.ps1'

Add-Type -AssemblyName System.Windows.Forms
function Say($text, $icon = 'Information') {
  [void][System.Windows.Forms.MessageBox]::Show($text, 'Update Games', 'OK', $icon)
}

function Get-Url($url, $out, $maxTime = 300) {
  & curl.exe -fsSL --retry 2 --max-time $maxTime -o $out $url 2>$null
  return ($LASTEXITCODE -eq 0 -and (Test-Path $out))
}

# Chrome first (best joystick + sound support, like on the Mac), Edge otherwise (always on Windows 10)
function Find-Browser {
  $c = @(
    "$env:ProgramFiles\Google\Chrome\Application\chrome.exe",
    "${env:ProgramFiles(x86)}\Google\Chrome\Application\chrome.exe",
    "$env:LOCALAPPDATA\Google\Chrome\Application\chrome.exe",
    "${env:ProgramFiles(x86)}\Microsoft\Edge\Application\msedge.exe",
    "$env:ProgramFiles\Microsoft\Edge\Application\msedge.exe"
  )
  foreach ($p in $c) { if ($p -and (Test-Path $p)) { return $p } }
  return $null
}

# The Mac icon (.icns) holds PNGs; Windows 10 shortcuts take an .ico, which may hold one PNG. Pick the 256 px one.
function Convert-IcnsToIco($icns, $ico) {
  try {
    $b = [IO.File]::ReadAllBytes($icns)
    $best = $null; $bestRank = 99
    $rank = @{ 'ic08' = 0; 'ic09' = 1; 'ic14' = 2; 'ic07' = 3; 'ic13' = 4; 'ic10' = 5 }
    $i = 8
    while ($i + 8 -le $b.Length) {
      $type = [Text.Encoding]::ASCII.GetString($b, $i, 4)
      $len = ([int]$b[$i+4] -shl 24) -bor ([int]$b[$i+5] -shl 16) -bor ([int]$b[$i+6] -shl 8) -bor [int]$b[$i+7]
      if ($len -lt 8) { break }
      if ($rank.ContainsKey($type) -and $rank[$type] -lt $bestRank -and $b[$i+8] -eq 0x89) {
        $best = @(($i + 8), ($len - 8)); $bestRank = $rank[$type]
      }
      $i += $len
    }
    if (-not $best) { return $false }
    $png = New-Object byte[] $best[1]
    [Array]::Copy($b, $best[0], $png, 0, $best[1])
    $ms = New-Object IO.MemoryStream
    $w = New-Object IO.BinaryWriter $ms
    $w.Write([UInt16]0); $w.Write([UInt16]1); $w.Write([UInt16]1)          # ICO header, one image
    $w.Write([Byte]0); $w.Write([Byte]0); $w.Write([Byte]0); $w.Write([Byte]0)  # 256x256 (0 means 256), no palette
    $w.Write([UInt16]1); $w.Write([UInt16]32); $w.Write([UInt32]$png.Length); $w.Write([UInt32]22)
    $w.Write($png); $w.Flush()
    [IO.File]::WriteAllBytes($ico, $ms.ToArray())
    return $true
  } catch { return $false }
}

$Shell = New-Object -ComObject WScript.Shell
function New-Shortcut($path, $target, $arguments, $icon, $workDir) {
  $s = $Shell.CreateShortcut($path)
  $s.TargetPath = $target
  $s.Arguments = $arguments
  if ($workDir) { $s.WorkingDirectory = $workDir }
  if ($icon -and (Test-Path $icon)) { $s.IconLocation = "$icon,0" }
  $s.Save()
}

# download one game, check it, swap it in, (re)make its shortcuts
function Install-Game($name, $asset, $browser, $tmp) {
  $slug = $asset -replace '\.zip$', ''
  $zip = Join-Path $tmp $asset
  $x = Join-Path $tmp $slug
  if (-not (Get-Url "$Base/$asset" $zip)) { return $false }
  Expand-Archive -LiteralPath $zip -DestinationPath $x -Force
  $res = Join-Path $x "$name.app\Contents\Resources"
  $index = Get-ChildItem -LiteralPath $res -Directory | ForEach-Object { Join-Path $_.FullName 'index.html' } |
    Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
  if (-not $index) { return $false }
  $folder = Split-Path $index -Parent

  $dest = Join-Path $GamesDir $slug
  if (Test-Path -LiteralPath $dest) { Remove-Item -LiteralPath $dest -Recurse -Force }
  New-Item -ItemType Directory -Force -Path $dest | Out-Null
  Move-Item -LiteralPath $folder -Destination (Join-Path $dest 'game')
  $ico = Join-Path $dest 'icon.ico'
  $icns = Join-Path $res 'AppIcon.icns'
  if (Test-Path -LiteralPath $icns) { [void](Convert-IcnsToIco $icns $ico) }

  # its own browser profile (saved settings stay put; sound may start without a tap), full screen, Esc closes it
  $page = Join-Path $dest "game\index.html"
  $prof = Join-Path $Profiles $slug
  $args_ = "--user-data-dir=`"$prof`" --kiosk --edge-kiosk-type=fullscreen --autoplay-policy=no-user-gesture-required " +
    "--no-first-run --no-default-browser-check --disable-features=Translate --disable-session-crashed-bubble " +
    "--hide-crash-restore-bubble `"$page`""
  New-Shortcut (Join-Path $Desktop "$name.lnk") $browser $args_ $ico $dest
  New-Shortcut (Join-Path $StartDir "$name.lnk") $browser $args_ $ico $dest
  return $true
}

function Main {
  $browser = Find-Browser
  if (-not $browser) { Say "Couldn't find Chrome or Edge, so nothing changed. Install Google Chrome and try again." 'Warning'; return }
  foreach ($d in $Home_, $GamesDir, $Profiles, $StartDir) { New-Item -ItemType Directory -Force -Path $d | Out-Null }
  $tmp = Join-Path $env:TEMP ("update-games-" + [Guid]::NewGuid().ToString('N'))
  New-Item -ItemType Directory -Force -Path $tmp | Out-Null
  try {
    Write-Host 'Downloading the newest games...'
    $list = Join-Path $tmp 'games.txt'
    if (-not (Get-Url "$Base/games.txt" $list 30)) {
      Say "Couldn't reach the internet, so nothing changed. The games still work. Try again when the Wi-Fi is on." 'Warning'; return
    }
    $ok = @(); $failed = @(); $selfIcon = $null
    foreach ($line in Get-Content -LiteralPath $list) {
      $parts = $line.Split('|')
      if ($parts.Count -lt 2 -or -not $parts[0]) { continue }
      $name = $parts[0].Trim(); $asset = $parts[1].Trim()
      if ($name -eq 'Update Games') {
        # only its icon: the Mac app itself is no use here
        $z = Join-Path $tmp $asset; $ux = Join-Path $tmp 'self'
        if (Get-Url "$Base/$asset" $z 120) {
          try {
            Expand-Archive -LiteralPath $z -DestinationPath $ux -Force
            $selfIcon = Join-Path $Home_ 'update-games.ico'
            if (-not (Convert-IcnsToIco (Join-Path $ux 'Update Games.app\Contents\Resources\AppIcon.icns') $selfIcon)) { $selfIcon = $null }
          } catch { $selfIcon = $null }
        }
        continue
      }
      Write-Host "  $name"
      $done = $false
      try { $done = Install-Game $name $asset $browser $tmp } catch { $done = $false }
      if ($done) { $ok += "  + $name" } else { $failed += "  x $name" }
    }

    # itself last: keep the newest copy of this script, and the shortcut that runs it
    $new = Join-Path $tmp 'update-games.ps1'
    if (Get-Url "$Base/update-games.ps1" $new 60) { Copy-Item -LiteralPath $new -Destination $Self -Force }
    elseif ($PSCommandPath -and ($PSCommandPath -ne $Self)) { Copy-Item -LiteralPath $PSCommandPath -Destination $Self -Force }
    $ps = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    $selfArgs = "-NoProfile -ExecutionPolicy Bypass -WindowStyle Minimized -File `"$Self`""
    New-Shortcut (Join-Path $Desktop 'Update Games.lnk') $ps $selfArgs $selfIcon $Home_
    New-Shortcut (Join-Path $StartDir 'Update Games.lnk') $ps $selfArgs $selfIcon $Home_

    if ($failed.Count -eq 0) { Say ("All the games are up to date!`n`n" + ($ok -join "`n")) }
    else { Say ("Updated:`n" + ($ok -join "`n") + "`n`nCouldn't update (the old version still works):`n" + ($failed -join "`n")) 'Warning' }
  } finally {
    Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
  }
}

Main
