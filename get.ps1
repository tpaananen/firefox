<#
Moved to installer\get.ps1; kept so the old one-line installer URL still works.
Fetches installer\get.ps1 and runs it with the same parameters. Never calls exit: under
iex that would close the user's PowerShell window.
#>
param(
  [ValidateSet('core', 'extended', 'all')][string]$Parts = 'all',
  [switch]$AllProfiles,
  [string]$ProfilePath,
  [switch]$Yes
)

& {
  $ErrorActionPreference = 'Stop'
  [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
  $url = 'https://raw.githubusercontent.com/tpaananen/firefox/main/installer/get.ps1'
  $get = [scriptblock]::Create((Invoke-RestMethod -Uri $url -UseBasicParsing))
  & $get -Parts $Parts -AllProfiles:$AllProfiles -ProfilePath $ProfilePath -Yes:$Yes
}
