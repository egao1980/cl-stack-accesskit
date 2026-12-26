#!/usr/bin/env pwsh
# Download the pinned accesskit-c release archive into a new, empty directory
# and check it before anything opens it.
# Usage: pwsh scripts/fetch-accesskit.ps1 [-Zip FILE]
#   -Zip FILE  use a file that is already here; it gets the same checks.
#
# The archive is one zip for all platforms. Pins: the release asset's size and
# the SHA-256 digest GitHub lists for it (read 2026-12-26). To move to another
# release change all of them together.
param([string]$Zip)
$ErrorActionPreference = "Stop"

$Root = (Resolve-Path (Join-Path $PSScriptRoot "..")).Path
$Version = "0.24.0"
$ZipBytes = 71763891
$ZipSha256 = "648da01c966ad94aef91d15b3af3ffb1f988c137368608b441e3ca4e949cc186"
$Url = "https://github.com/AccessKit/accesskit-c/releases/download/$Version/accesskit-c-$Version.zip"
$Download = Join-Path $Root "build\download-$Version"

if (-not $Zip) {
  $Zip = Join-Path $Download "accesskit-c-$Version.zip"
  if (-not (Test-Path -LiteralPath $Zip)) {
    if (Test-Path -LiteralPath $Download) { throw "$Download exists without the archive; look at it and remove it first" }
    New-Item -ItemType Directory -Path $Download | Out-Null
    Write-Host "==> download $Url"
    $ProgressPreference = "SilentlyContinue"
    Invoke-WebRequest -Uri $Url -OutFile $Zip
  }
}

$size = (Get-Item -LiteralPath $Zip).Length
$sha = (Get-FileHash -LiteralPath $Zip -Algorithm SHA256).Hash.ToLowerInvariant()
if ($size -ne $ZipBytes -or $sha -ne $ZipSha256) {
  throw "size or digest mismatch: $Zip`n  expected $ZipBytes bytes sha256 $ZipSha256`n  got      $size bytes sha256 $sha`nNothing was unpacked."
}
Write-Host "==> sha256 ok: $Zip ($size bytes)"
