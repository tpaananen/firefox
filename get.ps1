<#
One-line installer for Windows, no git or Git Bash needed. In PowerShell:
  irm https://raw.githubusercontent.com/tpaananen/firefox/main/get.ps1 | iex
  & ([scriptblock]::Create((irm https://raw.githubusercontent.com/tpaananen/firefox/main/get.ps1))) -Parts core
Downloads install.ps1, uninstall.ps1 and chrome\ from the main branch into %LOCALAPPDATA%\classic-firefox
and runs install.ps1 from there (-Parts, -AllProfiles, -ProfilePath pass through). Run it
again to update. $env:CLASSIC_FIREFOX_ARCHIVE = <url or local .zip> overrides the download.
Never calls exit: under iex that would close the user's PowerShell window.
#>
param(
  [ValidateSet('core', 'extended', 'all')][string]$Parts = 'all',
  [switch]$AllProfiles,
  [string]$ProfilePath
)

& {
  $ErrorActionPreference = 'Stop'
  $ProgressPreference = 'SilentlyContinue'  # Invoke-WebRequest is very slow with it on (5.1)
  [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12

  $archive = if ($env:CLASSIC_FIREFOX_ARCHIVE) { $env:CLASSIC_FIREFOX_ARCHIVE } else { 'https://codeload.github.com/tpaananen/firefox/zip/refs/heads/main' }
  $dest = Join-Path $env:LOCALAPPDATA 'classic-firefox'
  # Short name: 5.1 has no long-path support, so keep every path well under 260 chars.
  $tmp = Join-Path ([IO.Path]::GetTempPath()) ('cf-' + ([guid]::NewGuid().ToString().Substring(0, 8)))
  New-Item -ItemType Directory -Path $tmp | Out-Null
  try {
    Write-Host "downloading $archive"
    $zip = Join-Path $tmp 'a.zip'
    if (Test-Path -LiteralPath $archive -PathType Leaf) { Copy-Item -LiteralPath $archive -Destination $zip }
    else { Invoke-WebRequest -Uri $archive -OutFile $zip -UseBasicParsing }

    # Same path every time, so the profile's chrome\classic junction survives updates.
    # $dest holds only plain files (no links), so a recursive delete is safe.
    $new = "$dest.new"
    if (Test-Path -LiteralPath $new) { Remove-Item -LiteralPath $new -Recurse -Force }
    New-Item -ItemType Directory -Path $new | Out-Null

    # Unpack only install.ps1, uninstall.ps1 and chrome/ (not the deep reference/ paths,
    # which can pass 260 chars), dropping the archive's top folder (firefox-main/).
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    $z = [IO.Compression.ZipFile]::OpenRead($zip)
    try {
      foreach ($e in $z.Entries) {
        $rel = $e.FullName -replace '\\', '/' -replace '^[^/]+/', ''
        if ($rel -match '(^|/)\.\.(/|$)') { continue }  # never write outside $new
        if (-not ($rel -eq 'install.ps1' -or $rel -eq 'uninstall.ps1' -or $rel -like 'chrome/*')) { continue }
        $out = Join-Path $new ($rel -replace '/', '\')
        if ($rel.EndsWith('/')) { New-Item -ItemType Directory -Force -Path $out | Out-Null; continue }
        New-Item -ItemType Directory -Force -Path (Split-Path -Parent $out) | Out-Null
        [IO.Compression.ZipFileExtensions]::ExtractToFile($e, $out, $true)
      }
    } finally {
      $z.Dispose()
    }
    if (-not (Test-Path -LiteralPath (Join-Path $new 'install.ps1')) -or
        -not (Test-Path -LiteralPath (Join-Path $new 'chrome\classic'))) {
      throw 'archive is missing install.ps1 or chrome\'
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

  # A scriptblock, not a file: the default execution policy blocks running .ps1 files.
  $installer = [scriptblock]::Create([IO.File]::ReadAllText((Join-Path $dest 'install.ps1')))
  & $installer -Parts $Parts -AllProfiles:$AllProfiles -ProfilePath $ProfilePath -Source $dest
}
