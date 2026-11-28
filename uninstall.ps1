<#
Remove the classic styles from a Firefox profile on Windows. Works offline:
  powershell -ExecutionPolicy Bypass -File "$env:LOCALAPPDATA\classic-firefox\uninstall.ps1" [-AllProfiles | -ProfilePath <dir>]
Removes what install.ps1/get.ps1 generated, restores the chrome\ or userContent.css it
backed up, and deletes get.ps1's download folder once no profile uses it.
#>
param(
  [switch]$AllProfiles,
  [string]$ProfilePath
)
& (Join-Path $PSScriptRoot 'install.ps1') -Uninstall -AllProfiles:$AllProfiles -ProfilePath $ProfilePath
