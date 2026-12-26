#!/usr/bin/env pwsh
# Link the AccessKit shared library for windows-amd64 from the static library
# of the pinned accesskit-c release into lib/windows-amd64/accesskit.dll.
# Requires: Visual Studio Build Tools (MSVC x64), tar (Windows' bsdtar).
# Usage: pwsh scripts/build-accesskit.ps1 [-Vendor]
#   -Vendor  also copy the header into vendor/accesskit/ and the archive's
#            licence files into LICENSES/.
# Env: DEST_DIR (optional): stage there and not into lib/windows-amd64/.
#
# scripts/fetch-accesskit.ps1 gets and checks the archive; it is the only thing
# that downloads. No Rust code is compiled here: the archive's DLL imports
# VCRUNTIME140.dll, which a clean Windows lacks, so its static library is linked
# again with the C runtime inside. One C function is added,
# cl_stack_accesskit_version: the C interface has no version of its own.
#
# To move to another release change the pins below and those of
# fetch-accesskit.ps1 together, run with -Vendor, regenerate the binding, and
# collect the licence texts of what Cargo.lock then names (LICENSES/ORIGIN).
param([switch]$Vendor)
$ErrorActionPreference = "Stop"

$Root = (Resolve-Path (Join-Path $PSScriptRoot "..")).Path
$Version = "0.24.0"
$Os = "windows"
$Arch = "amd64"
$Out = if ($env:DEST_DIR) { $env:DEST_DIR } else { Join-Path $Root "lib\$Os-$Arch" }
$Zip = Join-Path $Root "build\download-$Version\accesskit-c-$Version.zip"
$Prefix = "accesskit-c-$Version"

# Every file taken out of the archive, with its size and SHA-256.
$StaticLib = "lib/windows/x86_64/msvc/static/accesskit.lib"
$Pins = [ordered]@{
  $StaticLib            = 9834342, "3b15dca16e9c497a77aeb72a08b5deddff3d6d12b086ae6c6fe983a85afb319a"
  "include/accesskit.h" = 108341, "5bb8f709a6548f8e7318d362e633e84579cbbd71a935c0f942f45acf36e25b65"
  "LICENSE-APACHE"      = 9723, "62c7a1e35f56406896d7aa7ca52d0cc0d272ac022b5d2796e7d6905db8a3636a"
  "LICENSE-MIT"         = 1023, "23f18e03dc49df91622fe2a76176497404e46ced8a715d9d2b67a7446571cca3"
  "LICENSE.chromium"    = 1559, "845022e0c1db1abb41a6ba4cd3c4b674ec290f3359d9d3c78ae558d4c0ed9308"
  "AUTHORS"             = 337, "b7e5fc95eb3b8d2c44f2a56e924c24ffe59f644182592983ecd2826beb530996"
}

# The libraries the archive holds for the other pairs cl-stack ships, declared
# for slice UI6. Nothing here takes, links or ships them. The archive has no
# library for linux-arm64.
$OtherPlatforms = [ordered]@{
  "lib/linux/x86_64/shared/libaccesskit.so" = "linux-amd64", 23653376, "9b2df9b4d289d74777e54294517c92c682e8f0933b5b3cce7fbe91aa88a7b751"
  "lib/linux/x86_64/static/libaccesskit.a" = "linux-amd64", 47372488, "be0aefc5468e7e7e5a5ba91e2f24ed8f59d85380140c39a430050ac4491e648c"
  "lib/macos/arm64/shared/libaccesskit.dylib" = "darwin-arm64", 846032, "e0d91d46c2435d59bc71cb6099c9bc4333e6f1c69d1dd00a1be63622e8eb182d"
  "lib/macos/arm64/static/libaccesskit.a" = "darwin-arm64", 10689160, "f73174f8861135003301e1e8547ced0f43103ca4b387cc69dd6e19765afa59fc"
  "lib/macos/x86_64/shared/libaccesskit.dylib" = "darwin-amd64", 827024, "c1c3b99eabe74712035ff716f3d78f6aecfb7488758d61352205e8f4aaccb323"
  "lib/macos/x86_64/static/libaccesskit.a" = "darwin-amd64", 10852624, "3ec178be2a04315765cb6b4a10a72cd2146671dde7a08bd4a8b5bec7a91dafb2"
  "lib/windows/arm64/msvc/shared/accesskit.dll" = "windows-arm64", 350208, "05a1034b972ebb1907904f8ff5628ac3b82dc63abaa0ec4c125f10924a1927f9"
  "lib/windows/arm64/msvc/static/accesskit.lib" = "windows-arm64", 9445174, "9042a7147f2d90569bbdaf5aba5bede32b6f18f12a9b4913151f93e100bf56dc"
}

function Assert-Pinned([string]$File, [string]$Name, [long]$Bytes, [string]$Sha256) {
  $size = (Get-Item -LiteralPath $File).Length
  $got = (Get-FileHash -LiteralPath $File -Algorithm SHA256).Hash.ToLowerInvariant()
  if ($size -ne $Bytes -or $got -ne $Sha256) {
    throw "$Name is not the pinned file`n  expected $Bytes bytes $Sha256`n  got      $size bytes $got"
  }
}

& (Join-Path $PSScriptRoot "fetch-accesskit.ps1")

# --- unpack into a new, empty directory -------------------------------------
$Build = Join-Path $Root "build\link-$Version-$Os-$Arch"
if (Test-Path -LiteralPath $Build) { Remove-Item -Recurse -Force -LiteralPath $Build }
$Unpacked = Join-Path $Build "archive"
$Work = Join-Path $Build "work"
New-Item -ItemType Directory -Path $Unpacked, $Work | Out-Null
# Windows' own bsdtar reads zip files; a GNU tar earlier on PATH does not.
$tar = Join-Path $env:SystemRoot "System32\tar.exe"
& $tar -xf $Zip -C $Unpacked @($Pins.Keys | ForEach-Object { "$Prefix/$_" })
if ($LASTEXITCODE -ne 0) { throw "tar failed: $Zip" }
$Src = Join-Path $Unpacked $Prefix
foreach ($name in $Pins.Keys) { Assert-Pinned (Join-Path $Src $name) $name $Pins[$name][0] $Pins[$name][1] }
Write-Host "==> the $($Pins.Count) files taken from the archive are the pinned ones"

# --- the functions of the header for Windows --------------------------------
# What stands under a condition other than _WIN32 (Android, iOS, macOS, Unix)
# is not in the library.
$text = (Get-Content -Raw -LiteralPath (Join-Path $Src "include\accesskit.h")) -replace '\\\r?\n', ' '
$text = [regex]::Replace($text, '(?s)/\*.*?\*/', ' ')
$keep = [System.Collections.Generic.Stack[bool]]::new()
$kept = foreach ($line in $text -split '\r?\n') {
  if ($line -match '^\s*#\s*(ifdef|ifndef|if)\b(.*)$') {
    $rest = $matches[2]
    $keep.Push(-not ($rest -match '__ANDROID__|ACCESSKIT_(IOS|TVOS|WATCHOS|VISIONOS|MACOS)|__linux__|__APPLE__|__cplusplus') -or $matches[1] -eq 'ifndef')
  } elseif ($line -match '^\s*#\s*endif\b') { [void]$keep.Pop() }
  elseif ($line -notmatch '^\s*#' -and -not $keep.Contains($false)) { $line }
}
$Functions = @([regex]::Matches(($kept -join "`n"), '\b(accesskit_[a-z0-9_]+)\s*\((?!\s*\*)') |
    ForEach-Object { $_.Groups[1].Value } | Sort-Object -Unique -CaseSensitive)
if ($Functions.Count -ne 448) { throw "the header declares $($Functions.Count) functions for Windows, expected 448" }

# --- MSVC x64 environment ----------------------------------------------------
$vswhere = "${env:ProgramFiles(x86)}\Microsoft Visual Studio\Installer\vswhere.exe"
if (Test-Path -LiteralPath $vswhere) {
  $vsPath = & $vswhere -latest -products * -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath
  if ($vsPath) {
    $devCmd = Join-Path $vsPath "Common7\Tools\VsDevCmd.bat"
    if (Test-Path -LiteralPath $devCmd) {
      Write-Host "==> enter VS x64 env via VsDevCmd.bat ($vsPath)"
      cmd /c "`"$devCmd`" -arch=amd64 -host_arch=amd64 >nul 2>&1 && set" | ForEach-Object {
        if ($_ -match '^(.*?)=(.*)$') { Set-Item -Path "env:$($matches[1])" -Value $matches[2] }
      }
    }
  }
}
foreach ($tool in "cl", "link", "dumpbin") {
  $found = Get-Command $tool -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
  if (-not $found -or $found.Source -notmatch '\\VC\\') { throw "$tool.exe of MSVC not found: install the Visual Studio Build Tools C++ workload" }
}

# --- link --------------------------------------------------------------------
$c = Join-Path $Work "version.c"
Set-Content -LiteralPath $c -Encoding ascii -Value @"
/* Added by cl-stack-accesskit (MIT): the accesskit-c release this library was linked from. */
const char *cl_stack_accesskit_version(void) { return "$Version"; }
"@
$def = Join-Path $Work "accesskit.def"
Set-Content -LiteralPath $def -Encoding ascii -Value (@("LIBRARY accesskit", "EXPORTS") + @($Functions + "cl_stack_accesskit_version" | ForEach-Object { "  $_" }))
$dll = Join-Path $Work "accesskit.dll"
Push-Location $Work
try {
  # /Brepro: no time stamps, so one tool set gives one file.
  & cl /nologo /c /O2 /MT /Brepro /Foversion.obj version.c
  if ($LASTEXITCODE -ne 0) { throw "cl failed" }
  # The static C runtime and nothing dynamic: the objects of the archive ask
  # for msvcrt.lib, which stands for VCRUNTIME140.dll.
  & link /NOLOGO /DLL /MACHINE:X64 /OUT:accesskit.dll /DEF:accesskit.def /OPT:REF /OPT:ICF /Brepro `
    /NODEFAULTLIB:msvcrt.lib version.obj (Join-Path $Src $StaticLib) `
    libcmt.lib libvcruntime.lib libucrt.lib kernel32.lib ntdll.lib user32.lib ole32.lib oleaut32.lib userenv.lib ws2_32.lib dbghelp.lib synchronization.lib
  if ($LASTEXITCODE -ne 0) { throw "link failed" }
} finally { Pop-Location }

# --- check what it imports and exports ---------------------------------------
$deps = @(& dumpbin /nologo /dependents $dll | ForEach-Object { $_.Trim() } | Where-Object { $_ -match '(?i)\.dll$' -and $_ -notmatch '(?i)^Dump of file' })
Write-Host "==> imports: $($deps -join ', ')"
$system = "kernel32.dll", "ntdll.dll", "user32.dll", "ole32.dll", "oleaut32.dll", "combase.dll", "uiautomationcore.dll", "api-ms-win-core-synch-l1-2-0.dll"
$bad = @($deps | Where-Object { $_.ToLowerInvariant() -notin $system })
if (-not $deps.Count -or $bad.Count) { throw "accesskit.dll must import system libraries only; not known as one: $($bad -join ', ')" }
$exports = @(& dumpbin /nologo /exports $dll | ForEach-Object { if ($_ -match '^\s+\d+\s+[0-9A-F]+\s+[0-9A-F]{8}\s+(\S+)') { $matches[1] } } | Sort-Object -CaseSensitive)
$expected = @($Functions + "cl_stack_accesskit_version" | Sort-Object -CaseSensitive)
$diff = @(Compare-Object -CaseSensitive $expected $exports)
if ($diff.Count) { throw "the exports are not the header's functions: $(($diff | ForEach-Object { "$($_.SideIndicator) $($_.InputObject)" }) -join ', ')" }
Write-Host "==> exports: $($exports.Count) ($($Functions.Count) functions of the header, cl_stack_accesskit_version)"

# --- stage -------------------------------------------------------------------
if (Test-Path -LiteralPath $Out) { Remove-Item -Recurse -Force -LiteralPath $Out }
New-Item -ItemType Directory -Force -Path $Out | Out-Null
Copy-Item -LiteralPath $dll -Destination $Out

if ($Vendor) {
  $v = Join-Path $Root "vendor\accesskit\include"
  $l = Join-Path $Root "LICENSES"
  New-Item -ItemType Directory -Force -Path $v, $l | Out-Null
  Copy-Item -Force -LiteralPath (Join-Path $Src "include\accesskit.h") -Destination $v
  foreach ($pair in @("LICENSE-APACHE", "accesskit-LICENSE-APACHE.txt"), @("LICENSE-MIT", "accesskit-LICENSE-MIT.txt"),
    @("LICENSE.chromium", "accesskit-LICENSE.chromium.txt"), @("AUTHORS", "accesskit-c-AUTHORS.txt")) {
    Copy-Item -Force -LiteralPath (Join-Path $Src $pair[0]) -Destination (Join-Path $l $pair[1])
  }
  Write-Host "==> vendored accesskit.h into $v and the archive's licence files into $l"
}

$staged = Get-Item -LiteralPath (Join-Path $Out "accesskit.dll")
Write-Host "==> staged: $($staged.FullName), $($staged.Length) bytes, sha256 $((Get-FileHash -LiteralPath $staged.FullName).Hash.ToLowerInvariant())"
Write-Host "OK: AccessKit $Version -> $Os/$Arch"
