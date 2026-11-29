<#
Tests for install.ps1, uninstall.ps1 and get.ps1. Runs on Windows PowerShell 5.1 and on
pwsh (Windows, Linux, macOS):
  powershell -ExecutionPolicy Bypass -File installer\tests\test-install.ps1
  pwsh installer/tests/test-install.ps1       ($env:KEEP = 1 keeps the temp dir)
Builds a fake GitHub zip (firefox-main\...) from the working tree and runs every scenario
in a throwaway APPDATA/LOCALAPPDATA, so real Firefox profiles are never touched. Each
script runs in a child process of the same PowerShell, as a user would run it.
On Windows the installer makes junctions; elsewhere it falls back to symlinks.
#>
$ErrorActionPreference = 'Stop'
Add-Type -AssemblyName System.IO.Compression.FileSystem

$repo = (Resolve-Path (Join-Path $PSScriptRoot '..\..')).Path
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
# Invoke-File adds -Yes unless -Ask. stdin is always redirected, to the -Answer lines (none:
# end of input, i.e. no one to ask), so the installer never waits on the console.
function Invoke-File([string]$file, [string[]]$arguments = @(), [switch]$Ask, [string[]]$Answer = @()) {
  $ErrorActionPreference = 'Continue'  # 5.1 turns child stderr into errors otherwise
  if (-not $Ask) { $arguments += '-Yes' }
  $script:last = ($Answer | & $ps -NoProfile -ExecutionPolicy Bypass -File $file @arguments 2>&1 | Out-String)
  $script:code = $LASTEXITCODE
}
function Invoke-Command2([string]$command, [string[]]$Answer = @()) {
  $ErrorActionPreference = 'Continue'
  $script:last = ($Answer | & $ps -NoProfile -ExecutionPolicy Bypass -Command $command 2>&1 | Out-String)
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
  $stageInstaller = New-Dir (Join-Path $stage 'installer')
  Copy-Item -LiteralPath (Join-Path $repo 'installer\install.ps1'), (Join-Path $repo 'installer\uninstall.ps1') -Destination $stageInstaller
  Copy-Item -LiteralPath (Join-Path $repo 'chrome') -Destination (Join-Path $stage 'chrome') -Recurse
  $refDir = New-Dir (Join-Path $stage 'reference\161')
  [IO.File]::WriteAllText((Join-Path $refDir (('x' * 120) + '.css')), '/* snapshot */')
  $zip = Join-Path $work 'full.zip'
  [IO.Compression.ZipFile]::CreateFromDirectory($stage, $zip, [IO.Compression.CompressionLevel]::Optimal, $true)
  $stageOld = New-Dir (Join-Path $work 'stage-old')
  Copy-Item -LiteralPath $stage -Destination (Join-Path $stageOld 'firefox-main') -Recurse
  Remove-Item -LiteralPath (Join-Path $stageOld 'firefox-main\installer\uninstall.ps1')
  $zipOld = Join-Path $work 'old.zip'
  [IO.Compression.ZipFile]::CreateFromDirectory((Join-Path $stageOld 'firefox-main'), $zipOld, [IO.Compression.CompressionLevel]::Optimal, $true)
  # A newer version: one changed line, for the "changes since the last download" view.
  $stageV2 = New-Dir (Join-Path $work 'stage-v2')
  Copy-Item -LiteralPath $stage -Destination (Join-Path $stageV2 'firefox-main') -Recurse
  [IO.File]::AppendAllText((Join-Path $stageV2 'firefox-main\chrome\classic\core.css'), "/* changed in v2 */`n")
  [IO.File]::WriteAllText((Join-Path $stageV2 'firefox-main\chrome\classic\zz-diff.css'), "a {`n  color: Red;`n}`nb {`n  x: 1;`n}`n")
  $zipV2 = Join-Path $work 'v2.zip'
  [IO.Compression.ZipFile]::CreateFromDirectory((Join-Path $stageV2 'firefox-main'), $zipV2, [IO.Compression.CompressionLevel]::Optimal, $true)
  # v3: a case change and two swapped lines, one of them a repeated "}".
  $stageV3 = New-Dir (Join-Path $work 'stage-v3')
  Copy-Item -LiteralPath (Join-Path $stageV2 'firefox-main') -Destination (Join-Path $stageV3 'firefox-main') -Recurse
  [IO.File]::WriteAllText((Join-Path $stageV3 'firefox-main\chrome\classic\zz-diff.css'), "a {`n  color: red;`n}`nb {`n}`n  x: 1;`n")
  $zipV3 = Join-Path $work 'v3.zip'
  [IO.Compression.ZipFile]::CreateFromDirectory((Join-Path $stageV3 'firefox-main'), $zipV3, [IO.Compression.CompressionLevel]::Optimal, $true)
  # Like v1, but core.css with the other line endings: a change the line diff can't show.
  # Flipped, not forced to CRLF: a Windows checkout (core.autocrlf) already has CRLF.
  $stageCrlf = New-Dir (Join-Path $work 'stage-crlf')
  Copy-Item -LiteralPath $stage -Destination (Join-Path $stageCrlf 'firefox-main') -Recurse
  $crlfCore = Join-Path $stageCrlf 'firefox-main\chrome\classic\core.css'
  $text = [IO.File]::ReadAllText($crlfCore)
  $lf = $text -replace "`r`n", "`n"
  [IO.File]::WriteAllText($crlfCore, $(if ($text.Contains("`r`n")) { $lf } else { $lf -replace "`n", "`r`n" }))
  $zipCrlf = Join-Path $work 'crlf.zip'
  [IO.Compression.ZipFile]::CreateFromDirectory((Join-Path $stageCrlf 'firefox-main'), $zipCrlf, [IO.Compression.CompressionLevel]::Optimal, $true)
  $classicFiles = Get-FileCount (Join-Path $stage 'chrome\classic')

  # A clone-style copy for scenarios that run install.ps1 directly (never the repo).
  $clone = New-Dir (Join-Path $work 'clone')
  Copy-Item -LiteralPath (Join-Path $stage 'installer') -Destination (Join-Path $clone 'installer') -Recurse
  Copy-Item -LiteralPath (Join-Path $stage 'chrome') -Destination (Join-Path $clone 'chrome') -Recurse
  $install = Join-Path $clone 'installer\install.ps1'
  $get = Join-Path $repo 'installer\get.ps1'
  $getCall = "& ([scriptblock]::Create([IO.File]::ReadAllText('$get')))"

  Write-Host '== get.ps1: install into every profile, then update'
  New-Sandbox 's1'
  $env:CLASSIC_FIREFOX_ARCHIVE = $zip
  Invoke-Command2 "$getCall -AllProfiles -Yes"
  Check 'get.ps1 exits 0' { $script:code -eq 0 }
  Check 'download folder has install.ps1' { Test-Path (Join-Path $dest 'installer\install.ps1') }
  Check 'download folder has uninstall.ps1' { Test-Path (Join-Path $dest 'installer\uninstall.ps1') }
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
  Invoke-Command2 "$getCall -AllProfiles -Yes"
  Check 'second run (update) exits 0' { $script:code -eq 0 }
  Check 'update: link still valid' { Test-Path (Join-Path $pa 'chrome\classic\core.css') }
  Check 'update: user.js line not duplicated' { @(Select-String -LiteralPath (Join-Path $pa 'user.js') -SimpleMatch 'stylesheets').Count -eq 1 }

  Write-Host '== uninstall.ps1: the shared download stays until the last profile is gone'
  $before = Get-FileCount (Join-Path $dest 'chrome\classic')
  Invoke-File (Join-Path $dest 'installer\uninstall.ps1')
  Check 'uninstall default profile exits 0' { $script:code -eq 0 }
  Check 'uninstall default profile: chrome\ gone' { -not (Test-Path (Join-Path $pa 'chrome')) }
  Check 'uninstall default profile: download kept' { $script:last -match 'still used by' }
  Check 'download files not deleted through the link' { (Get-FileCount (Join-Path $dest 'chrome\classic')) -eq $before }
  Invoke-File (Join-Path $dest 'installer\uninstall.ps1') @('-ProfilePath', $pb)
  Check 'uninstall last profile: download removed' { -not (Test-Path $dest) }
  Check 'uninstall last profile: chrome\ gone' { -not (Test-Path (Join-Path $pb 'chrome')) }

  Write-Host '== get.ps1 as "irm | iex" (no options)'
  New-Sandbox 's2'
  Invoke-Command2 "[IO.File]::ReadAllText('$get') | Invoke-Expression" -Answer '', 'y'  # no way to pass -Yes
  Check 'iex form exits 0' { $script:code -eq 0 }
  Check 'iex form: default profile installed' { Test-LinksTo (Join-Path $pa 'chrome\classic') (Join-Path $dest 'chrome\classic') }
  Check 'iex form: other profile untouched' { -not (Test-Path (Join-Path $pb 'chrome')) }

  Write-Host '== get.ps1 with a deep TEMP folder'
  New-Sandbox 's3'
  $deep = New-Dir (Join-Path $work ('deep\' + ('d' * 60) + '\' + ('e' * 60)))
  $env:TEMP = $deep; $env:TMP = $deep; $env:TMPDIR = $deep
  Invoke-Command2 "$getCall -Yes"
  $env:TEMP = $savedEnv.TEMP; $env:TMP = $savedEnv.TMP; $env:TMPDIR = $savedEnv.TMPDIR
  Check 'deep TEMP: exits 0' { $script:code -eq 0 }
  Check 'deep TEMP: installed' { Test-Path (Join-Path $pa 'chrome\classic\core.css') }
  Check 'deep TEMP: temp folder cleaned up' { @(Get-ChildItem -LiteralPath $deep -Force).Count -eq 0 }

  Write-Host '== get.ps1 with a zip that has no uninstall.ps1'
  New-Sandbox 's4'
  $env:CLASSIC_FIREFOX_ARCHIVE = $zipOld
  Invoke-Command2 "$getCall -Yes"
  Check 'old zip: exits 0' { $script:code -eq 0 }
  Check 'old zip: no uninstall.ps1' { -not (Test-Path (Join-Path $dest 'installer\uninstall.ps1')) }
  Check 'old zip: installed' { Test-Path (Join-Path $pa 'chrome\classic\core.css') }
  $env:CLASSIC_FIREFOX_ARCHIVE = $zip

  Write-Host '== root get.ps1 (the old one-line URL) forwards to installer\get.ps1'
  New-Sandbox 's20'
  $stub = Join-Path $repo 'get.ps1'
  $stubCall = "& ([scriptblock]::Create([IO.File]::ReadAllText('$stub')))"
  # A function beats the cmdlet in the child session: no network in tests.
  $fakeIrm = "function Invoke-RestMethod([string]`$Uri, [switch]`$UseBasicParsing) { if (`$Uri -notlike '*/releases/latest/download/get.ps1') { throw `"404: `$Uri`" }; [IO.File]::ReadAllText('$get') }"
  Invoke-Command2 "$fakeIrm; $stubCall -Parts core -Yes"
  Check 'root get.ps1: exits 0' { $script:code -eq 0 }
  Check 'root get.ps1: installed' { Test-LinksTo (Join-Path $pa 'chrome\classic') (Join-Path $dest 'chrome\classic') }
  Check 'root get.ps1: options passed on (core only)' { -not (Test-Path (Join-Path $pa 'chrome\userContent.css')) }
  New-Sandbox 's21'
  Invoke-Command2 "function Invoke-RestMethod { throw '404' }; $stubCall -Yes"
  Check 'root get.ps1, download fails: exits non-zero' { $script:code -ne 0 }
  Check 'root get.ps1, download fails: profile untouched' { -not (Test-Path (Join-Path $pa 'chrome')) }

  Write-Host '== release get.ps1: baked tag and checksum'
  $zipHash = (Get-FileHash -LiteralPath $zip -Algorithm SHA256).Hash
  $raw = [IO.File]::ReadAllText($get)
  $bakedGet = Join-Path $work 'baked-get.ps1'
  $badGet = Join-Path $work 'bad-get.ps1'
  [IO.File]::WriteAllText($bakedGet, ($raw -replace '@VERSION@', 'v1.2.3' -replace '@SHA256_ZIP@', $zipHash))
  [IO.File]::WriteAllText($badGet, ($raw -replace '@VERSION@', 'v1.2.3' -replace '@SHA256_ZIP@', ('0' * 64)))
  Check 'baked get.ps1 has no placeholder left' { -not (Test-Contains $bakedGet '@VERSION@') -and -not (Test-Contains $bakedGet '@SHA256_ZIP@') }
  # A function beats the cmdlet in the child session: serves only this release's zip.
  $fakeIwr = "function Invoke-WebRequest([string]`$Uri, [string]`$OutFile, [switch]`$UseBasicParsing) { if (`$Uri -ne 'https://github.com/tpaananen/firefox/releases/download/v1.2.3/classic-firefox.zip') { throw `"404: `$Uri`" }; Copy-Item -LiteralPath '$zip' -Destination `$OutFile }"
  Remove-Item -Path env:CLASSIC_FIREFOX_ARCHIVE -ErrorAction SilentlyContinue
  New-Sandbox 's30'
  Invoke-Command2 "$fakeIwr; & ([scriptblock]::Create([IO.File]::ReadAllText('$bakedGet'))) -Yes"
  Check 'release get.ps1: exits 0' { $script:code -eq 0 }
  Check 'release get.ps1: fetched its own tag zip, installed' { Test-LinksTo (Join-Path $pa 'chrome\classic') (Join-Path $dest 'chrome\classic') }
  New-Sandbox 's31'
  Invoke-Command2 "$fakeIwr; & ([scriptblock]::Create([IO.File]::ReadAllText('$badGet'))) -Yes"
  Check 'bad checksum: exits non-zero' { $script:code -ne 0 }
  Check 'bad checksum: says so' { $script:last -match 'checksum mismatch' }
  Check 'bad checksum: nothing downloaded' { -not (Test-Path $dest) }
  Check 'bad checksum: profile untouched' { -not (Test-Path (Join-Path $pa 'chrome')) }
  # The unbaked copy (the old main URL) hands over to the latest release's get.ps1.
  $fakeIrmLatest = "function Invoke-RestMethod([string]`$Uri, [switch]`$UseBasicParsing) { if (`$Uri -ne 'https://github.com/tpaananen/firefox/releases/latest/download/get.ps1') { throw `"404: `$Uri`" }; [IO.File]::ReadAllText('$bakedGet') }"
  New-Sandbox 's32'
  Invoke-Command2 "$fakeIrmLatest; $fakeIwr; $getCall -Parts core -Yes"
  Check 'unreleased get.ps1: exits 0' { $script:code -eq 0 }
  Check 'unreleased get.ps1: says what it does' { $script:last -match 'not a release copy' }
  Check 'unreleased get.ps1: installed from the release' { Test-LinksTo (Join-Path $pa 'chrome\classic') (Join-Path $dest 'chrome\classic') }
  Check 'unreleased get.ps1: options passed on (core only)' { -not (Test-Path (Join-Path $pa 'chrome\userContent.css')) }
  New-Sandbox 's34'
  Invoke-Command2 "function Invoke-RestMethod { throw '404' }; $getCall -Yes"
  Check 'unreleased get.ps1, no release: exits non-zero' { $script:code -ne 0 }
  Check 'unreleased get.ps1, no release: says so' { $script:last -match 'could not download' }
  Check 'unreleased get.ps1, no release: profile untouched' { -not (Test-Path (Join-Path $pa 'chrome')) }
  New-Sandbox 's33'
  $env:CLASSIC_FIREFOX_ARCHIVE = $zip
  $env:CLASSIC_FIREFOX_SHA256 = ('0' * 64)
  Invoke-Command2 "$getCall -Yes"
  Check 'override with a wrong hash: refused, nothing downloaded' { $script:code -ne 0 -and ($script:last -match 'checksum mismatch') -and -not (Test-Path $dest) }
  $env:CLASSIC_FIREFOX_SHA256 = $zipHash
  Invoke-Command2 "$getCall -Yes"
  Check 'override with the right hash: installed' { $script:code -eq 0 -and (Test-Path (Join-Path $pa 'chrome\classic\core.css')) }
  Remove-Item -Path env:CLASSIC_FIREFOX_SHA256 -ErrorAction SilentlyContinue

  Write-Host '== install.ps1 -PrintFirefoxMajor'
  New-Sandbox 's40'
  function Set-FF([string]$profileDir, [string]$ver) { [IO.File]::WriteAllText((Join-Path $profileDir 'compatibility.ini'), "[Compatibility]`r`nLastVersion=$ver`r`n") }
  # Which profile was used last: the newest prefs.js.
  function Set-Used([string]$profileDir, [datetime]$when) {
    $f = Join-Path $profileDir 'prefs.js'
    if (-not (Test-Path -LiteralPath $f)) { [IO.File]::WriteAllText($f, '') }
    (Get-Item -LiteralPath $f).LastWriteTimeUtc = $when.ToUniversalTime()
  }
  function Get-FFMajor([string[]]$more = @()) {
    $ErrorActionPreference = 'Continue'
    $o = & $ps -NoProfile -ExecutionPolicy Bypass -Command "& ([scriptblock]::Create([IO.File]::ReadAllText('$install'))) -PrintFirefoxMajor -Source '$clone' $($more -join ' ')" 2>$null | Out-String
    $o.Trim()
  }
  Set-FF $pa '161.0_20261125061307/20261125061307'
  Check 'normal version: the major' { (Get-FFMajor) -match '(^|\s)161$' }
  Set-FF $pa '140.2.0esr_2026'
  Check 'ESR version: the major' { (Get-FFMajor) -match '(^|\s)140$' }
  Set-FF $pa 'banana'
  Check 'garbage: no number printed' { (Get-FFMajor) -notmatch '^\d+$|\s\d+$' }
  Remove-Item -LiteralPath (Join-Path $pa 'compatibility.ini')
  Check 'no compatibility.ini: no number printed' { (Get-FFMajor) -notmatch '^\d+$|\s\d+$' }
  Set-FF $pa '163.0_1/1'; Set-FF $pb '158.0_1/1'
  Set-Used $pa (Get-Date '2026-01-01'); Set-Used $pb (Get-Date)
  Check '-AllProfiles: the most recently used profile decides (b)' { (Get-FFMajor @('-AllProfiles')) -match '(^|\s)158$' }
  Set-Used $pb (Get-Date '2026-01-01'); Set-Used $pa (Get-Date)
  Check '-AllProfiles: the most recently used profile decides (a)' { (Get-FFMajor @('-AllProfiles')) -match '(^|\s)163$' }
  Set-FF $pa '120.0_1/1'; Set-FF $pb '161.0_1/1'
  Set-Used $pa (Get-Date '2020-01-01'); Set-Used $pb (Get-Date)
  Check '-AllProfiles: a stale old profile does not decide' { (Get-FFMajor @('-AllProfiles')) -match '(^|\s)161$' }
  Remove-Item -LiteralPath (Join-Path $pa 'prefs.js'), (Join-Path $pb 'prefs.js') -Force
  Check 'read-only: no chrome\ or user.js' { -not (Test-Path (Join-Path $pa 'chrome')) -and -not (Test-Path (Join-Path $pa 'user.js')) }

  Write-Host '== matching the release to the profile''s Firefox'
  $fakeFile = Join-Path $work 'fake-net.ps1'
  [IO.File]::WriteAllText($fakeFile, @'
function Invoke-WebRequest([string]$Uri, [string]$OutFile, [switch]$UseBasicParsing) {
  Add-Content -LiteralPath $env:FAKE_LOG -Value $Uri
  if ($Uri -notmatch '/releases/download/(v[^/]+)/classic-firefox\.zip$') { throw "404: $Uri" }
  Copy-Item -LiteralPath $env:FAKE_ZIP -Destination $OutFile
}
function Invoke-RestMethod([string]$Uri, [switch]$UseBasicParsing) {
  Add-Content -LiteralPath $env:FAKE_LOG -Value $Uri
  if ($Uri -match '/releases/latest/download/get\.ps1$') { $tag = 'v163.0.0' }
  elseif ($Uri -match '/releases/download/(v[^/]+)/get\.ps1$') { $tag = $Matches[1] }
  else { throw "404: $Uri" }
  $p = Join-Path $env:FAKE_DIR "get-$tag.ps1"
  if (-not (Test-Path -LiteralPath $p)) { throw "404: $Uri" }
  [IO.File]::ReadAllText($p)
}
'@)
  $env:FAKE_ZIP = $zip; $env:FAKE_DIR = $work; $env:FAKE_LOG = (Join-Path $work 'urls.txt')
  $stable = 'v161.0.0 v161.1.0 v163.0.0'
  foreach ($pair in @(@('v161.0.0', 'v161.0.0'), @('v161.1.0', 'v161.0.0 v161.1.0'), @('v163.0.0', $stable), @('v163.1.0-preview.1', $stable))) {
    [IO.File]::WriteAllText((Join-Path $work "get-$($pair[0]).ps1"), ($raw -replace '@VERSION@', $pair[0] -replace '@SHA256_ZIP@', $zipHash -replace '@RELEASES@', $pair[1]))
  }
  Remove-Item -Path env:CLASSIC_FIREFOX_ARCHIVE -ErrorAction SilentlyContinue
  function Invoke-Match([string]$script, [string]$more = '-Yes') {
    Set-Content -LiteralPath $env:FAKE_LOG -Value ''
    Invoke-Command2 ". '$fakeFile'; & ([scriptblock]::Create([IO.File]::ReadAllText((Join-Path '$work' '$script')))) $more"
    $script:urls = [IO.File]::ReadAllText($env:FAKE_LOG)
  }
  $n = 50
  foreach ($pair in @(@('161', 'v161.1.0'), @('162', 'v161.1.0'), @('163', 'v163.0.0'), @('170', 'v163.0.0'))) {
    $n++
    New-Sandbox "s$n"
    Set-FF $pa "$($pair[0]).0_20261125/20261125"
    Invoke-Match 'get-v163.0.0.ps1'
    Check "Firefox $($pair[0]): exits 0" { $script:code -eq 0 }
    Check "Firefox $($pair[0]): installs $($pair[1])" { $script:last -match "Firefox $($pair[0]) detected: installing $([regex]::Escape($pair[1])) " }
    Check "Firefox $($pair[0]): downloaded $($pair[1])'s archive" { $script:urls -match "releases/download/$([regex]::Escape($pair[1]))/classic-firefox\.zip" }
    Check "Firefox $($pair[0]): profile linked" { Test-LinksTo (Join-Path $pa 'chrome\classic') (Join-Path $dest 'chrome\classic') }
  }
  New-Sandbox 's60'; Set-FF $pa '158.0_1/1'
  Invoke-Match 'get-v163.0.0.ps1'
  Check 'Firefox 158 (below the oldest release): warns, installs v161.0.0' { $script:code -eq 0 -and $script:last -match 'older than the oldest release' -and $script:urls -match 'download/v161\.0\.0/classic-firefox\.zip' }
  New-Sandbox 's61'; Set-FF $pa '156.0_1/1'
  Invoke-Match 'get-v163.0.0.ps1'
  Check 'Firefox 156: refused, says why' { $script:code -ne 0 -and $script:last -match 'too old' }
  Check 'Firefox 156: nothing installed, profile untouched' { -not (Test-Path $dest) -and -not (Test-Path (Join-Path $pa 'chrome')) -and -not (Test-Path (Join-Path $pa 'user.js')) }
  Check 'Firefox 156: no .new folder left' { -not (Test-Path "$dest.new") }
  New-Sandbox 's62'
  Invoke-Match 'get-v163.0.0.ps1'
  Check 'unknown Firefox: warns, installs the script''s own release' { $script:code -eq 0 -and $script:last -match 'could not tell which Firefox' -and $script:urls -match 'download/v163\.0\.0/classic-firefox\.zip' }
  New-Sandbox 's63'; Set-FF $pa '163.0_1/1'; Set-FF $pb '161.0_1/1'
  Set-Used $pa (Get-Date '2026-01-01'); Set-Used $pb (Get-Date)
  Invoke-Match 'get-v163.0.0.ps1' '-AllProfiles -Yes'
  Check 'two profiles: the most recently used decides' { $script:code -eq 0 -and $script:last -match 'Firefox 161 detected: installing v161\.1\.0' }
  New-Sandbox 's70'; Set-FF $pa '120.0_1/1'; Set-FF $pb '161.0_1/1'
  Set-Used $pa (Get-Date '2020-01-01'); Set-Used $pb (Get-Date)
  Invoke-Match 'get-v163.0.0.ps1' '-AllProfiles -Yes'
  Check 'a profile unused since Firefox 120 does not refuse the install' { $script:code -eq 0 -and $script:last -match 'Firefox 161 detected' -and (Test-Path (Join-Path $pa 'chrome\classic\core.css')) -and (Test-Path (Join-Path $pb 'chrome\classic\core.css')) }

  Write-Host '== -Version'
  New-Sandbox 's64'; Set-FF $pa '156.0_1/1'
  Invoke-Match 'get-v163.0.0.ps1' '-Version v161.0.0 -Yes'
  Check '-Version beats the Firefox check' { $script:code -eq 0 -and $script:urls -match 'download/v161\.0\.0/classic-firefox\.zip' -and $script:last -notmatch 'detected' }
  Check '-Version: the profile is linked' { Test-LinksTo (Join-Path $pa 'chrome\classic') (Join-Path $dest 'chrome\classic') }
  New-Sandbox 's65'
  Invoke-Match 'get-v163.0.0.ps1' '-Version v999.0.0 -Yes'
  Check '-Version of a missing release: refused, says so' { $script:code -ne 0 -and $script:last -match 'no release v999\.0\.0' }
  Check '-Version of a missing release: nothing installed' { -not (Test-Path $dest) -and -not (Test-Path (Join-Path $pa 'chrome')) }
  Invoke-Match 'get-v163.0.0.ps1' '-Version banana -Yes'
  Check '-Version banana: refused' { $script:code -ne 0 -and $script:last -match 'is not a version' }
  New-Sandbox 's66'; Set-FF $pa '161.0_1/1'
  Invoke-Match 'get-v163.1.0-preview.1.ps1'
  Check 'a preview''s own script installs itself, no matching' { $script:code -eq 0 -and $script:urls -match 'download/v163\.1\.0-preview\.1/classic-firefox\.zip' -and $script:last -notmatch 'detected' }
  New-Sandbox 's67'; Set-FF $pa '161.0_1/1'
  Invoke-Match 'get-v163.0.0.ps1' '-Version v163.1.0-preview.1 -Yes'
  Check '-Version installs a preview' { $script:code -eq 0 -and $script:urls -match 'download/v163\.1\.0-preview\.1/classic-firefox\.zip' }
  New-Sandbox 's68'; Set-FF $pa '156.0_1/1'
  $env:CLASSIC_FIREFOX_ARCHIVE = $zip
  Invoke-Match 'get-v163.0.0.ps1' '-Version v161.0.0 -Yes'
  Check 'an archive override ignores -Version and matching' { $script:code -eq 0 -and $script:urls -notmatch 'classic-firefox\.zip' -and $script:last -notmatch 'detected' }
  Remove-Item -Path env:CLASSIC_FIREFOX_ARCHIVE -ErrorAction SilentlyContinue
  New-Sandbox 's69'; Set-FF $pa '161.0_1/1'
  Invoke-Command2 ". '$fakeFile'; $getCall -Version v161.0.0 -Yes"
  $script:urls = [IO.File]::ReadAllText($env:FAKE_LOG)
  Check 'the unbaked script forwards -Version to the latest release' { $script:code -eq 0 -and $script:urls -match 'latest/download/get\.ps1' -and $script:urls -match 'download/v161\.0\.0/classic-firefox\.zip' }
  $env:CLASSIC_FIREFOX_ARCHIVE = $zip

  Write-Host '== irm | iex on a real response served as application/octet-stream (how a release asset comes)'
  # Release assets have no text content type. Whether `irm` hands back a string or bytes
  # differs between PowerShell versions; this runs the README's forms for real.
  $port = Get-Random -Minimum 20000 -Maximum 40000
  $listener = Start-Job -ArgumentList $port -ScriptBlock {
    param($port)
    $l = New-Object Net.HttpListener
    $l.Prefixes.Add("http://localhost:$port/")
    $l.Start()
    'ready'
    for ($i = 0; $i -lt 3; $i++) {
      $c = $l.GetContext()
      $bytes = [Text.Encoding]::ASCII.GetBytes("'served-ok'")
      $c.Response.ContentType = 'application/octet-stream'
      $c.Response.OutputStream.Write($bytes, 0, $bytes.Length)
      $c.Response.Close()
    }
    $l.Stop()
  }
  $waited = 0
  while ($waited -lt 50 -and -not (@(Receive-Job $listener -Keep -ErrorAction SilentlyContinue) -contains 'ready') -and $listener.State -eq 'Running') {
    Start-Sleep -Milliseconds 200; $waited++
  }
  if (@(Receive-Job $listener -Keep -ErrorAction SilentlyContinue) -contains 'ready') {
    $url = "http://localhost:$port/get.ps1"
    Invoke-Command2 "irm $url | iex"
    Check 'irm | iex runs the served script' { $script:last -match 'served-ok' }
    Invoke-Command2 "& ([scriptblock]::Create((irm $url)))"
    Check 'scriptblock::Create((irm ...)) runs the served script' { $script:last -match 'served-ok' }
    Invoke-Command2 "(irm $url).GetType().Name"
    Write-Host "     (irm returned: $($script:last.Trim()))"
  } else {
    Write-Host 'skip  could not start a local HTTP listener'
  }
  Stop-Job $listener -ErrorAction SilentlyContinue
  Remove-Job $listener -Force -ErrorAction SilentlyContinue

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
  $p = Split-Path -Parent (New-Dir (Join-Path $root 'own-core\chrome'))
  [IO.File]::WriteAllText((Join-Path $p 'chrome\userChrome.css'), '/* mine */')
  [IO.File]::WriteAllText((Join-Path $p 'chrome\userContent.css'), '/* my content */')
  Invoke-File $install @('-Parts', 'core', '-ProfilePath', $p)
  Check 'core over own chrome\: plan says it is moved' { $script:last.Contains('move your existing chrome\') }
  Check "core over own chrome\: plan doesn't call userContent.css generated" { -not $script:last.Contains('remove the generated') }
  Check 'core over own chrome\: userContent.css kept in the backup' { Test-Contains (Join-Path (Get-ChildItem -LiteralPath $p -Filter 'chrome.backup-*')[0].FullName 'userContent.css') 'my content' }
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

  Write-Host '== answering no after a get.ps1 update keeps the earlier version'
  New-Sandbox 's14'
  Invoke-Command2 "$getCall -Yes"
  $env:CLASSIC_FIREFOX_ARCHIVE = $zipV2
  foreach ($answers in @(@('', 'n'), @('d', 'n'))) {
    $what = "update, $($answers -join '|')"
    Invoke-Command2 "$getCall" -Answer $answers
    Check "$($what): earlier version back" { -not (Test-Contains (Join-Path $dest 'chrome\classic\core.css') 'changed in v2') }
    Check "$($what): says so" { $script:last.Contains('kept the earlier download') }
    Check "$($what): no .previous left" { -not (Test-Path (Join-Path $dest '.previous')) }
    Check "$($what): no .declined left" { -not (Test-Path "$dest.declined") }
    Check "$($what): profile link still valid" { Test-Path (Join-Path $pa 'chrome\classic\core.css') }
  }
  Invoke-Command2 "$getCall -Yes"
  Invoke-File (Join-Path $dest 'installer\install.ps1') -Ask -Answer '', 'n'
  Check 'install.ps1 run directly, n: no rollback' { Test-Contains (Join-Path $dest 'chrome\classic\core.css') 'changed in v2' }
  New-Sandbox 's15'
  Invoke-Command2 "$getCall" -Answer '', 'n'
  Check 'first download, n: download removed' { -not (Test-Path $dest) }
  $env:CLASSIC_FIREFOX_ARCHIVE = $zip

  Write-Host '== stopping before the question puts back the earlier download'
  New-Sandbox 's16'
  $noSuch = Join-Path $work 'no-such-profile'
  Invoke-Command2 "$getCall -Yes"
  $env:CLASSIC_FIREFOX_ARCHIVE = $zipV2
  Invoke-Command2 "$getCall -Yes -ProfilePath '$noSuch'"
  Check 'missing profile path: exits non-zero' { $script:code -ne 0 }
  Check 'missing profile path: earlier version back' { -not (Test-Contains (Join-Path $dest 'chrome\classic\core.css') 'changed in v2') }
  Check 'missing profile path: says so' { $script:last.Contains('kept the earlier download') }
  [IO.File]::WriteAllText((Join-Path $ff 'profiles.ini'), '')
  Invoke-Command2 "$getCall -Yes"
  Check 'no profile found: exits non-zero' { $script:code -ne 0 }
  Check 'no profile found: earlier version back' { -not (Test-Contains (Join-Path $dest 'chrome\classic\core.css') 'changed in v2') }
  Check 'no profile found: says so' { $script:last.Contains('kept the earlier download') }
  # The rollback's own move fails: the new version stays in place, never a missing folder.
  # A function beats the cmdlet, and get.ps1 runs in the same session.
  Invoke-Command2 "function Move-Item { throw 'locked' }; $getCall -Yes -ProfilePath '$noSuch'"
  Check 'failed rollback: it is the new version' { Test-Contains (Join-Path $dest 'chrome\classic\core.css') 'changed in v2' }
  Check 'failed rollback: says so' { $script:last.Contains('the new version is still in') }
  Check 'failed rollback: no .declined left' { -not (Test-Path "$dest.declined") }
  Check 'failed rollback: profile link still resolves' { Test-Path (Join-Path $pa 'chrome\classic\core.css') }
  New-Sandbox 's17'
  Invoke-Command2 "$getCall -Yes -ProfilePath '$noSuch'"
  Check 'first download, missing profile: download removed' { -not (Test-Path $dest) }
  New-Sandbox 's18'
  Invoke-Command2 "$getCall"
  Check 'first download, no terminal: download removed' { -not (Test-Path $dest) }
  Check 'first download, no terminal: rolled back exactly once' { ([regex]::Matches($script:last, 'removed the new download')).Count -eq 1 }
  $env:CLASSIC_FIREFOX_ARCHIVE = $zip
  New-Sandbox 's19'
  Invoke-Command2 "$getCall -Yes"
  $env:CLASSIC_FIREFOX_ARCHIVE = $zipCrlf
  Invoke-Command2 "$getCall" -Answer 'd', 'n'
  Check 'line endings only: noted under the file' { $script:last -match 'changed: chrome[\\/]classic[\\/]core\.css\r?\n  \(only line endings or the final newline changed\)' }
  $env:CLASSIC_FIREFOX_ARCHIVE = $zip

  Write-Host '== browser.nova.enabled = false is pointed out'
  New-Sandbox 's13'
  $novaFalse = 'user_pref("browser.nova.enabled", false);'
  foreach ($c in 'prefs', 'user', 'both', 'on', 'none') { New-Dir (Join-Path $root $c) | Out-Null }
  [IO.File]::WriteAllText((Join-Path $root 'prefs\prefs.js'), "$novaFalse`n")
  [IO.File]::WriteAllText((Join-Path $root 'user\user.js'), "$novaFalse`n")
  [IO.File]::WriteAllText((Join-Path $root 'both\prefs.js'), "$novaFalse`n")
  [IO.File]::WriteAllText((Join-Path $root 'both\user.js'), "user_pref(`"browser.nova.enabled`", true);`n")
  [IO.File]::WriteAllText((Join-Path $root 'on\prefs.js'), "$novaFalse`nuser_pref(`"browser.nova.enabled`", true);`n")
  Invoke-File $install @('-ProfilePath', (Join-Path $root 'prefs'))
  Check 'prefs.js false: asks to reset it in about:config' { $script:last.Contains('about:config browser.nova.enabled is false') }
  Check 'prefs.js false: left unchanged' { Test-Contains (Join-Path $root 'prefs\prefs.js') 'nova.enabled", false' }
  Invoke-File $install @('-ProfilePath', (Join-Path $root 'user'))
  Check 'user.js false: asks to remove the user.js line' { $script:last.Contains('user.js sets browser.nova.enabled to false') }
  Check 'user.js false: line left alone' { Test-Contains (Join-Path $root 'user\user.js') 'nova.enabled", false' }
  foreach ($c in 'both', 'on', 'none') {
    Invoke-File $install @('-ProfilePath', (Join-Path $root $c))
    Check "$($c): no nova note" { -not $script:last.Contains('browser.nova.enabled') }
  }
  Invoke-File $install @('-Uninstall', '-ProfilePath', (Join-Path $root 'prefs'))
  Check 'uninstall: no nova note' { -not $script:last.Contains('browser.nova.enabled') }

  Write-Host '== paths relative to the current folder'
  New-Sandbox 's8'
  Invoke-Command2 "Set-Location '$(Join-Path $ff 'Profiles')'; & '$install' -Parts core -ProfilePath (Join-Path . 'a') -Yes"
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
  Check '-AllProfiles: no single-profile hint' { -not $script:last.Contains('Root Directory of the profile in use') }
  $pn = New-Dir (Join-Path $ff 'Profiles\n')
  [IO.File]::WriteAllText((Join-Path $ff 'profiles.ini'), "[Profile0]`r`nPath=Profiles/n`r`nDefault=1`r`n")
  Invoke-File $install @('-Parts', 'core')
  Check 'Store and normal install: the normal one wins' { Test-Path (Join-Path $pn 'chrome\userChrome.css') }

  Write-Host '== the plan and the question'
  New-Sandbox 's11'
  $p = Split-Path -Parent (New-Dir (Join-Path $root 'own\chrome'))
  [IO.File]::WriteAllText((Join-Path $p 'chrome\userChrome.css'), '/* mine */')
  Invoke-File $install @('-ProfilePath', $p) -Ask
  Check 'no terminal, no -Yes: fails' { $script:code -ne 0 }
  Check 'no terminal: says to use -Yes' { $script:last.Contains('Re-run with -Yes') }
  Check 'no terminal: the plan is still shown' { $script:last.Contains("== $p") }
  Check 'no terminal: chrome\ untouched' { Test-Contains (Join-Path $p 'chrome\userChrome.css') '/* mine */' }
  Check 'no terminal: no backup made' { @(Get-ChildItem -LiteralPath $p -Filter 'chrome.backup-*').Count -eq 0 }
  Check 'no terminal: no user.js written' { -not (Test-Path (Join-Path $p 'user.js')) }
  Invoke-Command2 "$getCall -ProfilePath '$p'"
  Check 'get.ps1 without -Yes and terminal: fails' { $script:code -ne 0 }
  Check 'get.ps1 without -Yes: profile untouched' { -not (Test-Path (Join-Path $p 'user.js')) }
  Check 'get.ps1 without -Yes, first download: download removed' { -not (Test-Path $dest) }
  Invoke-File (Join-Path $clone 'installer\uninstall.ps1') @('-ProfilePath', $p) -Ask
  Check 'uninstall.ps1 without -Yes and terminal: fails' { $script:code -ne 0 }
  Invoke-File $install @('-ProfilePath', $p)
  Check 'plan: lists the profile' { $script:last.Contains("== $p") }
  Check 'plan: mentions the chrome\ backup' { $script:last.Contains('move your existing chrome\') }
  Check 'plan: shows the link' { $script:last.Contains('link chrome\classic -> ') }
  Check 'plan: shows the user.js line' { $script:last.Contains("add $prefLine to user.js") }
  Check 'plan: names the about:config pref' { $script:last.Contains('about:config toolkit.legacyUserProfileCustomizations.stylesheets = true') }
  Check 'plan: says how to check the profile' { $script:last.Contains('Root Directory of the profile in use') }
  Invoke-File $install @('-ProfilePath', $p)
  Check 'plan, second run: pref already on' { $script:last.Contains('already true: left as is') }
  Check 'plan, second run: no backup this time' { -not $script:last.Contains('move your existing chrome\') }
  Invoke-File $install @('-Uninstall', '-ProfilePath', $p)
  Check 'uninstall plan: restores the backup' { $script:last.Contains('restore your earlier chrome\ from chrome.backup-') }
  Check 'uninstall plan: leaves the pref alone' { $script:last.Contains('is left as it is in user.js') }
  Invoke-File $install @('-Uninstall', '-ProfilePath', $root)
  Check 'uninstall plan: nothing to do' { $script:last.Contains('nothing to do') }
  $q = New-Dir (Join-Path $root 'asked')
  Invoke-File $install @('-ProfilePath', $q) -Ask -Answer '', 'n'
  Check 'answer n: says aborted' { $script:last.Contains('aborted; nothing changed') }
  Check 'no earlier download: no d to choose' { -not $script:last.Contains('[y/d/N]') }
  Check 'the question says what y does' { $script:last.Contains('Install the Classic Firefox styles by applying the changes listed above? [y/N]') }
  Check 'answer n: profile untouched' { @(Get-ChildItem -LiteralPath $q -Force).Count -eq 0 }
  Invoke-File $install @('-ProfilePath', $q) -Ask -Answer '', 'Y'
  Check 'answer Y: installed' { Test-Contains (Join-Path $q 'chrome\userChrome.css') 'GENERATED by install.sh' }
  Invoke-File $install @('-Uninstall', '-ProfilePath', $q) -Ask -Answer ''
  Check 'empty answer: not uninstalled' { Test-Path (Join-Path $q 'chrome\userChrome.css') }
  Check 'uninstall question says what y does' { $script:last.Contains('Uninstall the Classic Firefox styles by applying') }
  Invoke-File (Join-Path $clone 'installer\uninstall.ps1') @('-ProfilePath', $q) -Ask -Answer 'yes'
  Check 'answer yes (uninstall.ps1): uninstalled' { -not (Test-Path (Join-Path $q 'chrome')) }
  Invoke-File $install @('-ProfilePath', $q) -Ask -Answer 'y', 'n'
  Check 'view: install.ps1 shown before the plan' { $script:last.Contains('Like yay: offer to read install.ps1') }
  Check 'view, then n: nothing changed' { -not (Test-Path (Join-Path $q 'chrome')) }
  # q in Out-Host -Paging needs a real console: a pseudo terminal from util-linux script,
  # with pauses so each key reaches the prompt it is meant for. Not on Windows CI.
  $hasPty = (-not $onWindows) -and (Get-Command script -ErrorAction SilentlyContinue) -and
    ((& script --version 2>&1 | Out-String) -match 'util-linux')
  if ($hasPty) {
    $q3 = New-Dir (Join-Path $root 'pager-q')
    $keys = "(sleep 5; printf 'y\r'; sleep 3; printf 'q'; sleep 2; printf 'n\r'; sleep 3)"
    $script:last = (& bash -c "$keys | script -qec `"'$ps' -NoProfile -File '$install' -ProfilePath '$q3'`" /dev/null" 2>&1 | Out-String)
    Check 'pager q: the rest of install.ps1 is not printed' { -not $script:last.Contains('Restart Firefox to apply') }
    Check 'pager q: goes on to the question' { $script:last.Contains('aborted; nothing changed') }
  } else { Skip 'pager q (needs util-linux script for a pseudo terminal)' }
  New-Sandbox 's12'
  Invoke-Command2 "$getCall -Yes"
  Check 'first download: no .previous' { -not (Test-Path (Join-Path $dest '.previous')) }
  $env:CLASSIC_FIREFOX_ARCHIVE = $zipV2
  Invoke-Command2 "$getCall" -Answer 'd', 'y'
  Check 'update: offers the changes' { $script:last.Contains('[y/d/N]') }
  Check 'update: d names the changed file' { $script:last -match 'changed: chrome[\\/]classic[\\/]core\.css' }
  Check 'update: d shows the changed line' { $script:last.Contains('+ /* changed in v2 */') }
  Check 'update: unchanged files not in the diff' { -not ($script:last -match 'changed: installer.install\.ps1') }
  Check 'update: installed after y' { Test-Contains (Join-Path $dest 'chrome\classic\core.css') 'changed in v2' }
  Invoke-Command2 "$getCall -Yes"
  Check 'next update: .previous not nested' { -not (Test-Path (Join-Path $dest '.previous\.previous')) }
  Invoke-File (Join-Path $dest 'installer\uninstall.ps1') -Ask -Answer 'n'
  Check 'uninstall: no view question' { -not $script:last.Contains('View install') }
  Check 'uninstall: the one answer goes to the real question' { $script:last.Contains('aborted; nothing changed') }
  $env:CLASSIC_FIREFOX_ARCHIVE = $zipV3
  Invoke-Command2 "$getCall" -Answer 'd', 'n'
  Check 'diff: names the file' { $script:last -match 'changed: chrome[\\/]classic[\\/]zz-diff\.css' }
  Check 'diff: case change shown' { $script:last.Contains('-   color: Red;') -and $script:last.Contains('+   color: red;') }
  Check 'diff: swapped lines shown' { ($script:last.Contains('-   x: 1;') -and $script:last.Contains('+   x: 1;')) -or ($script:last -match '(?m)^- \}\r?$' -and $script:last -match '(?m)^\+ \}\r?$') }
  Check 'diff: with line numbers' { $script:last.Contains('@@ line 2 @@') }
  $env:CLASSIC_FIREFOX_ARCHIVE = $zip
  $env:CLASSIC_FIREFOX_ARCHIVE = $zip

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
