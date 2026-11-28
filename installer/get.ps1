<#
One-line installer for Windows, no git or Git Bash needed. Use the get.ps1 of a release
(the copy in the repository is not installable by itself). In PowerShell:
  irm https://github.com/tpaananen/firefox/releases/latest/download/get.ps1 | iex
  & ([scriptblock]::Create((irm https://github.com/tpaananen/firefox/releases/latest/download/get.ps1))) -Parts core
  irm https://github.com/tpaananen/firefox/releases/download/v161.0.0/get.ps1 | iex   (a fixed version)
tools/build-release.sh bakes the release tag and the archive's SHA-256 into the release's
copy. It downloads that release's classic-firefox.zip, checks the hash, unpacks
installer\install.ps1, installer\uninstall.ps1 and chrome\ into %LOCALAPPDATA%\classic-firefox
(same layout as the repo) and runs install.ps1 from there (-Parts, -AllProfiles,
-ProfilePath, -Yes pass through), which lists its changes and asks first. Run it again to
update.
The unbaked copy in the repository (and the old raw .../main/installer/get.ps1 URL) fetches
the latest release's get.ps1 and runs that with the same parameters.
$env:CLASSIC_FIREFOX_ARCHIVE = <url or local .zip> overrides the download;
$env:CLASSIC_FIREFOX_SHA256 = <hash> checks it.
Never calls exit: under iex that would close the user's PowerShell window.
#>
param(
  [ValidateSet('core', 'extended', 'all')][string]$Parts = 'all',
  [switch]$AllProfiles,
  [string]$ProfilePath,
  [switch]$Yes
)

& {
  $ErrorActionPreference = 'Stop'
  $ProgressPreference = 'SilentlyContinue'  # Invoke-WebRequest is very slow with it on (5.1)
  [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12

  # Baked in by tools/build-release.sh. Unbaked values look like @...@, and are tested with
  # a pattern, since the baking would replace the placeholder text itself.
  $version = '@VERSION@'
  $sha256 = '@SHA256_ZIP@'
  if ($env:CLASSIC_FIREFOX_ARCHIVE) {
    $archive = $env:CLASSIC_FIREFOX_ARCHIVE
    $sha256 = $env:CLASSIC_FIREFOX_SHA256
  } elseif ($version -like '@*@') {
    # Not a release copy: hand over to the latest release's (baked, so no loop).
    $url = 'https://github.com/tpaananen/firefox/releases/latest/download/get.ps1'
    Write-Host "this is not a release copy of get.ps1; using the latest release's: $url"
    try { $text = Invoke-RestMethod -Uri $url -UseBasicParsing } catch { throw "could not download $($url): $($_.Exception.Message)" }
    # A release asset may come back as bytes (application/octet-stream), not text.
    if ($text -is [byte[]]) { $text = [Text.Encoding]::UTF8.GetString($text).TrimStart([char]0xFEFF) }
    & ([scriptblock]::Create($text)) -Parts $Parts -AllProfiles:$AllProfiles -ProfilePath $ProfilePath -Yes:$Yes
    return
  } else {
    $archive = "https://github.com/tpaananen/firefox/releases/download/$version/classic-firefox.zip"
  }
  $dest = Join-Path $env:LOCALAPPDATA 'classic-firefox'
  # Short name: 5.1 has no long-path support, so keep every path well under 260 chars.
  $tmp = Join-Path ([IO.Path]::GetTempPath()) ('cf-' + ([guid]::NewGuid().ToString().Substring(0, 8)))
  New-Item -ItemType Directory -Path $tmp | Out-Null
  try {
    Write-Host "downloading $archive"
    $zip = Join-Path $tmp 'a.zip'
    if (Test-Path -LiteralPath $archive -PathType Leaf) { Copy-Item -LiteralPath $archive -Destination $zip }
    else { Invoke-WebRequest -Uri $archive -OutFile $zip -UseBasicParsing }
    if ($sha256) {
      $actual = (Get-FileHash -LiteralPath $zip -Algorithm SHA256).Hash
      if ($actual -ne $sha256) { throw "checksum mismatch: expected $sha256, got $actual; nothing installed" }
    }

    # Same path every time, so the profile's chrome\classic junction survives updates.
    # $dest holds only plain files (no links), so a recursive delete is safe.
    $new = "$dest.new"
    if (Test-Path -LiteralPath $new) { Remove-Item -LiteralPath $new -Recurse -Force }
    New-Item -ItemType Directory -Path $new | Out-Null

    # Unpack only installer/install.ps1, installer/uninstall.ps1 and chrome/ (not the deep
    # reference/ paths, which can pass 260 chars), dropping the archive's top folder
    # (classic-firefox/).
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $z = [IO.Compression.ZipFile]::OpenRead($zip)
    try {
      foreach ($e in $z.Entries) {
        $rel = $e.FullName -replace '\\', '/' -replace '^[^/]+/', ''
        if ($rel -match '(^|/)\.\.(/|$)') { continue }  # never write outside $new
        if (-not ($rel -eq 'installer/install.ps1' -or $rel -eq 'installer/uninstall.ps1' -or $rel -like 'chrome/*')) { continue }
        $out = Join-Path $new ($rel -replace '/', '\')
        if ($rel.EndsWith('/')) { New-Item -ItemType Directory -Force -Path $out | Out-Null; continue }
        New-Item -ItemType Directory -Force -Path (Split-Path -Parent $out) | Out-Null
        [IO.Compression.ZipFileExtensions]::ExtractToFile($e, $out, $true)
      }
    } finally {
      $z.Dispose()
    }
    if (-not (Test-Path -LiteralPath (Join-Path $new 'installer\install.ps1')) -or
        -not (Test-Path -LiteralPath (Join-Path $new 'chrome\classic'))) {
      throw 'archive is missing installer\install.ps1 or chrome\'
    }

    # Keep the replaced download in .previous, so install.ps1 can show what changed (not
    # the older .previous itself, so they don't nest).
    if (Test-Path -LiteralPath $dest) {
      $keep = New-Item -ItemType Directory -Path (Join-Path $new '.previous')
      foreach ($item in @(Get-ChildItem -LiteralPath $dest -Force | Where-Object { $_.Name -ne '.previous' })) {
        Copy-Item -LiteralPath $item.FullName -Destination $keep.FullName -Recurse
      }
    }
    if (Test-Path -LiteralPath $dest) {
      try { Remove-Item -LiteralPath $dest -Recurse -Force }
      catch { throw "could not replace $dest (a file is in use?): close Firefox and run this again" }
    }
    Rename-Item -LiteralPath $new -NewName (Split-Path -Leaf $dest)
    Write-Host "installed files to $dest (run this command again to update)"
  } finally {
    Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
  }

  # When the installer stops before changing any profile (a no, no one to ask, or an
  # error before its question), put back what was there before this run (the profile
  # links into $dest): the earlier download from .previous, or nothing. Runs at most once,
  # and moves the folders before printing anything (printing may fail while Ctrl+C stops
  # the pipeline).
  # If a step fails, $dest keeps the new version rather than vanishing. Only plain folders
  # this script unpacked are removed, never a link. The installer runs from memory, so
  # nothing in $dest is locked by it.
  $state = @{ Done = $false }
  $onDecline = {
    if ($state.Done) { return }
    $state.Done = $true
    $still = "could not restore the earlier download; the new version is still in $($dest): run get again"
    if (-not (Test-Path -LiteralPath (Join-Path $dest '.previous') -PathType Container)) {
      $removed = $true
      try { Remove-Item -LiteralPath $dest -Recurse -Force } catch { $removed = $false }
      if ($removed) { Write-Host "removed the new download in $dest" }
      else { Write-Warning "could not remove the new download in $($dest): delete it by hand" }
      return
    }
    $declined = "$dest.declined"
    try {
      if (Test-Path -LiteralPath $declined) { Remove-Item -LiteralPath $declined -Recurse -Force }
      Rename-Item -LiteralPath $dest -NewName (Split-Path -Leaf $declined)
    } catch { Write-Warning $still; return }
    try {
      Move-Item -LiteralPath (Join-Path $declined '.previous') -Destination $dest
    } catch {
      $back = $true
      try { Rename-Item -LiteralPath $declined -NewName (Split-Path -Leaf $dest) } catch { $back = $false }
      if ($back) { Write-Warning $still }
      else { Write-Warning "could not restore the earlier download; the new version is in $($declined): rename it to $(Split-Path -Leaf $dest)" }
      return
    }
    try { Remove-Item -LiteralPath $declined -Recurse -Force } catch { Write-Warning "could not remove $($declined): delete it by hand" }
    Write-Host "kept the earlier download in $dest"
  }.GetNewClosure()

  # A scriptblock, not a file: the default execution policy blocks running .ps1 files.
  $installer = [scriptblock]::Create([IO.File]::ReadAllText((Join-Path $dest 'installer\install.ps1')))
  & $installer -Parts $Parts -AllProfiles:$AllProfiles -ProfilePath $ProfilePath -Yes:$Yes -OnDecline $onDecline -Source $dest
}
