<#
Kept for the old one-line installer URL; runs the latest release's get.ps1.
Fetches the latest release's get.ps1 and runs it with the same parameters. Never calls exit: under
iex that would close the user's PowerShell window.
#>
param(
  [ValidateSet('core', 'extended', 'all')][string]$Parts = 'all',
  [switch]$AllProfiles,
  [string]$ProfilePath,
  [switch]$Yes,
  [string]$Version
)

& {
  $ErrorActionPreference = 'Stop'
  [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
  $url = 'https://github.com/tpaananen/firefox/releases/latest/download/get.ps1'
  $text = Invoke-RestMethod -Uri $url -UseBasicParsing
  # A release asset may come back as bytes (application/octet-stream), not text.
  if ($text -is [byte[]]) { $text = [Text.Encoding]::UTF8.GetString($text).TrimStart([char]0xFEFF) }
  $get = [scriptblock]::Create($text)
  $get_args = @{ Parts = $Parts; AllProfiles = $AllProfiles; ProfilePath = $ProfilePath; Yes = $Yes }
  if ($Version) { $get_args.Version = $Version }
  & $get @get_args
}
