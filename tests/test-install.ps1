<#
Tests for install.ps1, uninstall.ps1 and get.ps1. Runs on Windows PowerShell 5.1 and on
pwsh (Windows, Linux, macOS):
  powershell -ExecutionPolicy Bypass -File tests\test-install.ps1
  pwsh tests/test-install.ps1                 ($env:KEEP = 1 keeps the temp dir)
Builds a fake GitHub zip (firefox-main\...) from the working tree and runs every scenario
in a throwaway APPDATA/LOCALAPPDATA, so real Firefox profiles are never touched. Each
script runs in a child process of the same PowerShell, as a user would run it.
On Windows the installer makes junctions; elsewhere it falls back to symlinks.
#>
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.IO.Compression.FileSystem

$repo = (Resolve-Path (Join-Path $PSScriptRoot '..')).Path
$ps = (Get-Process -Id $PID).Path
$onWindows = [Environment]::OSVersion.Platform -eq 'Win32NT'
$work = Join-Path ([IO.Path]::GetTempPath()) ('cft-' + [guid]::NewGuid().ToString().Substring(0, 8))
New-Item -ItemType Directory -Path $work | Out-Null
$savedEnv = @{ APPDATA = $env:APPDATA; LOCALAPPDATA = $env:LOCALAPPDATA; TEMP = $env:TEMP; TMP = $env:TMP; TMPDIR = $env:TMPDIR }
$prefLine = 'user_pref("toolkit.legacyUserProfileCustomizations.stylesheets", true);'

$script:pass = 0
$script:fail = 0
$script:last = ''
$script:code = 0

function Check([string]$what, [scriptblock]$cond) {
  $result = $false
  try { $result = [bool](& $cond) } catch { }
  if ($result) { $script:pass++; Write-Host "ok   $what" }
  else {
    $script:fail++
    Write-Host "FAIL $what"
    foreach ($l in ($script:last -split "`r?`n")) { if ($l) { Write-Host "     | $l" } }
  }
}
function Skip([string]$what) { Write-Host "skip $what" }

# Run a script file or a command in a child PowerShell; output in $script:last.
function Invoke-File([string]$file, [string[]]$arguments = @()) {
  $ErrorActionPreference = 'Continue'  # 5.1 turns child stderr into errors otherwise
  $script:last = (& $ps -NoProfile -ExecutionPolicy Bypass -File $file @arguments 2>&1 | Out-String)
  $script:code = $LASTEXITCODE
}
function Invoke-Command2([string]$command) {
  $ErrorActionPreference = 'Continue'
  $script:last = (& $ps -NoProfile -ExecutionPolicy Bypass -Command $command 2>&1 | Out-String)
  $script:code = $LASTEXITCODE
}

function Get-Target([string]$path) {
  $item = Get-Item -LiteralPath $path -Force -ErrorAction SilentlyContinue
  if (-not $item -or -not ($item.Attributes -band [IO.FileAttributes]::ReparsePoint)) { return $null }
  $t = @($item.Target)[0]
  if ($t) { ($t -replace '^\\\\\?\\', '').TrimEnd('\', '/') }
}
function Test-LinksTo([string]$path, [string]$target) {
  $t = Get-Target $path
  $t -and ($t -eq $target.TrimEnd('\', '/'))
}
function Test-Contains([string]$file, [string]$text) {
  (Test-Path -LiteralPath $file) -and ([IO.File]::ReadAllText($file).Contains($text))
}
function Get-LastLine([string]$file) { @([IO.File]::ReadAllLines($file) | Where-Object { $_ })[-1] }
function Get-FileCount([string]$dir) { @(Get-ChildItem -LiteralPath $dir -Recurse -File -Force).Count }
function New-Dir([string]$path) { New-Item -ItemType Directory -Force -Path $path | Out-Null; $path }

# A fresh APPDATA/LOCALAPPDATA with profiles a (default) and b, like Firefox writes it.
function New-Sandbox([string]$name) {
  $root = New-Dir (Join-Path $work $name)
  $script:ff = Join-Path $root 'Roaming\Mozilla\Firefox'
  $script:local = New-Dir (Join-Path $root 'Local')
  $script:pa = New-Dir (Join-Path $ff 'Profiles\a')
  $script:pb = New-Dir (Join-Path $ff 'Profiles\b')
  $script:dest = Join-Path $local 'classic-firefox'
  $script:root = $root
  [IO.File]::WriteAllText((Join-Path $ff 'profiles.ini'),
    "[Profile0]`r`nName=a`r`nIsRelative=1`r`nPath=Profiles/a`r`nDefault=1`r`n`r`n[Profile1]`r`nName=b`r`nIsRelative=1`r`nPath=Profiles/b`r`n")
  $env:APPDATA = Join-Path $root 'Roaming'
  $env:LOCALAPPDATA = $local
}

try {
  # --- fake archives --------------------------------------------------------------
  # Like GitHub's zip: one top folder. reference\ gets a long stand-in path, to check
  # that get.ps1 skips it (and so never hits the 260-character limit with it).
  $stage = New-Dir (Join-Path $work 'stage\firefox-main')
  Copy-Item -LiteralPath (Join-Path $repo 'install.ps1'), (Join-Path $repo 'uninstall.ps1') -Destination $stage
  Copy-Item -LiteralPath (Join-Path $repo 'chrome') -Destination (Join-Path $stage 'chrome') -Recurse
  $refDir = New-Dir (Join-Path $stage 'reference\161')
  [IO.File]::WriteAllText((Join-Path $refDir (('x' * 120) + '.css')), '/* snapshot */')
  $zip = Join-Path $work 'full.zip'
  [IO.Compression.ZipFile]::CreateFromDirectory($stage, $zip, [IO.Compression.CompressionLevel]::Optimal, $true)
  $stageOld = New-Dir (Join-Path $work 'stage-old')
  Copy-Item -LiteralPath $stage -Destination (Join-Path $stageOld 'firefox-main') -Recurse
  Remove-Item -LiteralPath (Join-Path $stageOld 'firefox-main\uninstall.ps1')
  $zipOld = Join-Path $work 'old.zip'
  [IO.Compression.ZipFile]::CreateFromDirectory((Join-Path $stageOld 'firefox-main'), $zipOld, [IO.Compression.CompressionLevel]::Optimal, $true)
  $classicFiles = Get-FileCount (Join-Path $stage 'chrome\classic')

  # A clone-style copy for scenarios that run install.ps1 directly (never the repo).
  $clone = New-Dir (Join-Path $work 'clone')
  Copy-Item -LiteralPath (Join-Path $stage 'install.ps1'), (Join-Path $stage 'uninstall.ps1') -Destination $clone
  Copy-Item -LiteralPath (Join-Path $stage 'chrome') -Destination (Join-Path $clone 'chrome') -Recurse
  $install = Join-Path $clone 'install.ps1'
  $get = Join-Path $repo 'get.ps1'
  $getCall = "& ([scriptblock]::Create([IO.File]::ReadAllText('$get')))"

  Write-Host '== get.ps1: install into every profile, then update'
  New-Sandbox 's1'
  $env:CLASSIC_FIREFOX_ARCHIVE = $zip
  Invoke-Command2 "$getCall -AllProfiles"
  Check 'get.ps1 exits 0' { $script:code -eq 0 }
  Check 'download folder has install.ps1' { Test-Path (Join-Path $dest 'install.ps1') }
  Check 'download folder has uninstall.ps1' { Test-Path (Join-Path $dest 'uninstall.ps1') }
  Check 'download folder has chrome\classic' { Test-Path (Join-Path $dest 'chrome\classic') -PathType Container }
  Check 'download folder has no reference\' { -not (Test-Path (Join-Path $dest 'reference')) }
  foreach ($p in $pa, $pb) {
    $n = Split-Path -Leaf $p
    Check "profile $($n): classic links to the download" { Test-LinksTo (Join-Path $p 'chrome\classic') (Join-Path $dest 'chrome\classic') }
    Check "profile $($n): userChrome.css is generated" { Test-Contains (Join-Path $p 'chrome\userChrome.css') 'GENERATED by install.sh' }
    Check "profile $($n): userContent.css is generated" { Test-Contains (Join-Path $p 'chrome\userContent.css') 'GENERATED by install.sh' }
    Check "profile $($n): user.js enables stylesheets" { Test-Contains (Join-Path $p 'user.js') $prefLine }
  }
  if ($onWindows) {
    Check 'the link is a junction' { (Get-Item -LiteralPath (Join-Path $pa 'chrome\classic') -Force).LinkType -eq 'Junction' }
  }
  Check 'no BOM in userChrome.css' { [IO.File]::ReadAllBytes((Join-Path $pa 'chrome\userChrome.css'))[0] -eq [byte][char]'/' }
  Invoke-Command2 "$getCall -AllProfiles"
  Check 'second run (update) exits 0' { $script:code -eq 0 }
  Check 'update: link still valid' { Test-Path (Join-Path $pa 'chrome\classic\core.css') }
  Check 'update: user.js line not duplicated' { @(Select-String -LiteralPath (Join-Path $pa 'user.js') -SimpleMatch 'stylesheets').Count -eq 1 }

  Write-Host '== uninstall.ps1: the shared download stays until the last profile is gone'
  $before = Get-FileCount (Join-Path $dest 'chrome\classic')
  Invoke-File (Join-Path $dest 'uninstall.ps1')
  Check 'uninstall default profile exits 0' { $script:code -eq 0 }
  Check 'uninstall default profile: chrome\ gone' { -not (Test-Path (Join-Path $pa 'chrome')) }
  Check 'uninstall default profile: download kept' { $script:last -match 'still used by' }
  Check 'download files not deleted through the link' { (Get-FileCount (Join-Path $dest 'chrome\classic')) -eq $before }
  Invoke-File (Join-Path $dest 'uninstall.ps1') @('-ProfilePath', $pb)
  Check 'uninstall last profile: download removed' { -not (Test-Path $dest) }
  Check 'uninstall last profile: chrome\ gone' { -not (Test-Path (Join-Path $pb 'chrome')) }

  Write-Host '== get.ps1 as "irm | iex" (no options)'
  New-Sandbox 's2'
  Invoke-Command2 "[IO.File]::ReadAllText('$get') | Invoke-Expression"
  Check 'iex form exits 0' { $script:code -eq 0 }
  Check 'iex form: default profile installed' { Test-LinksTo (Join-Path $pa 'chrome\classic') (Join-Path $dest 'chrome\classic') }
  Check 'iex form: other profile untouched' { -not (Test-Path (Join-Path $pb 'chrome')) }

  Write-Host '== get.ps1 with a deep TEMP folder'
  New-Sandbox 's3'
  $deep = New-Dir (Join-Path $work ('deep\' + ('d' * 60) + '\' + ('e' * 60)))
  $env:TEMP = $deep; $env:TMP = $deep; $env:TMPDIR = $deep
  Invoke-Command2 "$getCall"
  $env:TEMP = $savedEnv.TEMP; $env:TMP = $savedEnv.TMP; $env:TMPDIR = $savedEnv.TMPDIR
  Check 'deep TEMP: exits 0' { $script:code -eq 0 }
  Check 'deep TEMP: installed' { Test-Path (Join-Path $pa 'chrome\classic\core.css') }
  Check 'deep TEMP: temp folder cleaned up' { @(Get-ChildItem -LiteralPath $deep -Force).Count -eq 0 }

  Write-Host '== get.ps1 with a zip that has no uninstall.ps1'
  New-Sandbox 's4'
  $env:CLASSIC_FIREFOX_ARCHIVE = $zipOld
  Invoke-Command2 "$getCall"
  Check 'old zip: exits 0' { $script:code -eq 0 }
  Check 'old zip: no uninstall.ps1' { -not (Test-Path (Join-Path $dest 'uninstall.ps1')) }
  Check 'old zip: installed' { Test-Path (Join-Path $pa 'chrome\classic\core.css') }
  $env:CLASSIC_FIREFOX_ARCHIVE = $zip

  Write-Host '== -Parts'
  New-Sandbox 's5'
  foreach ($parts in 'core', 'extended', 'all') {
    $p = New-Dir (Join-Path $root "parts-$parts")
    Invoke-File $install @('-Parts', $parts, '-ProfilePath', $p)
    $uc = Join-Path $p 'chrome\userChrome.css'
    $content = Join-Path $p 'chrome\userContent.css'
    Check "$($parts): core.css imported as expected" { (Test-Contains $uc 'classic/core.css') -eq ($parts -ne 'extended') }
    Check "$($parts): extended.css imported as expected" { (Test-Contains $uc 'classic/extended.css') -eq ($parts -ne 'core') }
    Check "$($parts): userContent.css as expected" { (Test-Path $content) -eq ($parts -ne 'core') }
    Invoke-File $install @('-Uninstall', '-ProfilePath', $p)
    Check "$($parts): uninstall leaves only user.js" { (@(Get-ChildItem -LiteralPath $p -Force).Name -join ',') -eq 'user.js' }
  }
  $p = New-Dir (Join-Path $root 'switch')
  Invoke-File $install @('-Parts', 'all', '-ProfilePath', $p)
  Invoke-File $install @('-Parts', 'core', '-ProfilePath', $p)
  Check 'switching all -> core removes userContent.css' { -not (Test-Path (Join-Path $p 'chrome\userContent.css')) }

  Write-Host '== backups are made and restored'
  New-Sandbox 's6'
  $p = New-Dir (Join-Path $root 'own-chrome\chrome')
  $p = Split-Path -Parent $p
  [IO.File]::WriteAllText((Join-Path $p 'chrome\userChrome.css'), '/* mine */')
  Invoke-File $install @('-ProfilePath', $p)
  Check 'own chrome\ moved to a backup' { @(Get-ChildItem -LiteralPath $p -Filter 'chrome.backup-*').Count -eq 1 }
  Invoke-File $install @('-Uninstall', '-ProfilePath', $p)
  Check 'own chrome\ restored' { Test-Contains (Join-Path $p 'chrome\userChrome.css') '/* mine */' }
  Check 'no backup left over' { @(Get-ChildItem -LiteralPath $p -Filter 'chrome.backup-*').Count -eq 0 }
  $p = New-Dir (Join-Path $root 'own-content')
  Invoke-File $install @('-Parts', 'core', '-ProfilePath', $p)
  [IO.File]::WriteAllText((Join-Path $p 'chrome\userContent.css'), '/* my content */')
  Invoke-File $install @('-ProfilePath', $p)
  Check 'own userContent.css backed up' { @(Get-ChildItem -LiteralPath (Join-Path $p 'chrome') -Filter 'userContent.css.backup-*').Count -eq 1 }
  Invoke-File $install @('-Uninstall', '-ProfilePath', $p)
  Check 'own userContent.css restored' { Test-Contains (Join-Path $p 'chrome\userContent.css') 'my content' }
  $p = New-Dir (Join-Path $root 'extra-file')
  Invoke-File $install @('-ProfilePath', $p)
  [IO.File]::WriteAllText((Join-Path $p 'chrome\my-image.png'), 'x')
  Invoke-File $install @('-Uninstall', '-ProfilePath', $p)
  Check 'other files in chrome\ are kept' { Test-Path (Join-Path $p 'chrome\my-image.png') }
  $p = New-Dir (Join-Path $root 'nothing')
  Invoke-File $install @('-Uninstall', '-ProfilePath', $p)
  Check 'uninstall with nothing installed exits 0' { $script:code -eq 0 }
  Check 'it says nothing was installed' { $script:last -match 'nothing installed' }

  Write-Host '== stylesheets pref detection'
  New-Sandbox 's7'
  $cases = 'commented', 'true-then-false', 'prefs-true', 'none', 'no-newline'
  foreach ($c in $cases) { New-Dir (Join-Path $root $c) | Out-Null }
  [IO.File]::WriteAllText((Join-Path $root 'commented\user.js'), "// $prefLine`n")
  [IO.File]::WriteAllText((Join-Path $root 'true-then-false\user.js'), "$prefLine`nuser_pref(`"toolkit.legacyUserProfileCustomizations.stylesheets`", false);`n")
  [IO.File]::WriteAllText((Join-Path $root 'prefs-true\prefs.js'), "$prefLine`n")
  [IO.File]::WriteAllText((Join-Path $root 'no-newline\user.js'), 'user_pref("a", 1);')
  foreach ($c in 'commented', 'true-then-false', 'none', 'no-newline') {
    $p = Join-Path $root $c
    Invoke-File $install @('-Parts', 'core', '-ProfilePath', $p)
    Check "$($c): line added" { $script:last -match 'enabled toolkit' }
    Check "$($c): last line enables it" { (Get-LastLine (Join-Path $p 'user.js')) -eq $prefLine }
  }
  Invoke-File $install @('-Parts', 'core', '-ProfilePath', (Join-Path $root 'prefs-true'))
  Check 'prefs-true: left alone' { -not (Test-Path (Join-Path $root 'prefs-true\user.js')) }
  Check 'no-newline: earlier line intact' { ([IO.File]::ReadAllLines((Join-Path $root 'no-newline\user.js')))[0] -eq 'user_pref("a", 1);' }

  Write-Host '== paths relative to the current folder'
  New-Sandbox 's8'
  Invoke-Command2 "Set-Location '$(Join-Path $ff 'Profiles')'; & '$install' -Parts core -ProfilePath (Join-Path . 'a')"
  Check 'relative -ProfilePath exits 0' { $script:code -eq 0 }
  Check 'relative -ProfilePath: installed into the real profile' { Test-Path (Join-Path $pa 'chrome\classic\core.css') }

  Write-Host '== -AllProfiles carries on after a failing profile'
  New-Sandbox 's9'
  New-Dir (Join-Path $pa 'user.js') | Out-Null  # a directory: writing the pref fails
  Invoke-File $install @('-AllProfiles')
  Check 'exit code is not 0' { $script:code -ne 0 }
  Check 'the failure is reported' { $script:last -match 'some profiles failed' }
  Check 'the next profile is still installed' { Test-Path (Join-Path $pb 'chrome\classic\core.css') }

  Write-Host '== Microsoft Store Firefox'
  New-Sandbox 's10'
  Remove-Item -LiteralPath $ff -Recurse -Force
  $store = Join-Path $local 'Packages\Mozilla.Firefox_n80bbvh6b1yt2\LocalCache\Roaming\Mozilla\Firefox'
  $sx = New-Dir (Join-Path $store 'Profiles\x.default-release')
  $sy = New-Dir (Join-Path $store 'Profiles\y')
  [IO.File]::WriteAllText((Join-Path $store 'profiles.ini'),
    "[Install1234]`r`nDefault=Profiles/x.default-release`r`n`r`n[Profile0]`r`nPath=Profiles/x.default-release`r`n`r`n[Profile1]`r`nPath=Profiles/y`r`n")
  Invoke-File $install @('-Parts', 'core')
  Check 'Store only: default profile found' { Test-Path (Join-Path $sx 'chrome\userChrome.css') }
  Check 'Store only: other profile untouched' { -not (Test-Path (Join-Path $sy 'chrome')) }
  Invoke-File $install @('-Parts', 'core', '-AllProfiles')
  Check 'Store: -AllProfiles covers its profiles' { Test-Path (Join-Path $sy 'chrome\userChrome.css') }
  $pn = New-Dir (Join-Path $ff 'Profiles\n')
  [IO.File]::WriteAllText((Join-Path $ff 'profiles.ini'), "[Profile0]`r`nPath=Profiles/n`r`nDefault=1`r`n")
  Invoke-File $install @('-Parts', 'core')
  Check 'Store and normal install: the normal one wins' { Test-Path (Join-Path $pn 'chrome\userChrome.css') }

  Write-Host '== the linked files are never deleted'
  Check "clone's chrome\classic is complete" { (Get-FileCount (Join-Path $clone 'chrome\classic')) -eq $classicFiles }
} finally {
  foreach ($k in $savedEnv.Keys) { Set-Item -Path "env:$k" -Value $savedEnv[$k] -ErrorAction SilentlyContinue }
  Remove-Item -Path env:CLASSIC_FIREFOX_ARCHIVE -ErrorAction SilentlyContinue
  if ($env:KEEP) { Write-Host "keeping $work" }
  else {
    # Links first, so the recursive delete can't follow one (PowerShell 5.1 would).
    Get-ChildItem -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue |
      Where-Object { $_.Attributes -band [IO.FileAttributes]::ReparsePoint } |
      ForEach-Object { [IO.Directory]::Delete($_.FullName) }
    Remove-Item -LiteralPath $work -Recurse -Force -ErrorAction SilentlyContinue
  }
}

Write-Host ''
Write-Host "$($script:pass) passed, $($script:fail) failed"
if ($script:fail -gt 0) { exit 1 }
