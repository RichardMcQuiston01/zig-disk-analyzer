<#
.SYNOPSIS
Builds the Microsoft Store package and the winget manifests for a release.

.DESCRIPTION
Run on Windows after `zig build -Doptimize=ReleaseFast`. The GitHub
workflows call it; see docs/DISTRIBUTION.md.

- MSIX: copies diskmosaic.exe and packaging/msix into a folder, fills in
  AppxManifest.xml, and packs it with makeappx from the Windows SDK. The
  package is not signed: the Store signs it when it is uploaded.
- winget: fills in the three manifests in packaging/winget, ready to submit
  to microsoft/winget-pkgs. Skipped without -ZipPath and -ZipUrl.

.EXAMPLE
.\packaging\package.ps1 -Version 0.3.4 -OutDir out
#>
param(
    [Parameter(Mandatory)] [string] $Version,
    [string] $ExePath = "zig-out/bin/diskmosaic.exe",
    [string] $OutDir = "packages",
    # From Partner Center > Product identity. Placeholders build a package
    # that can be checked but not uploaded.
    [string] $IdentityName = "DiskMosaic.Placeholder",
    [string] $Publisher = "CN=Placeholder",
    [string] $PublisherDisplayName = "McQ For You Design",
    # The release zip and where it is published, for the winget manifests.
    [string] $ZipPath = "",
    [string] $ZipUrl = "",
    [string] $ReleaseDate = (Get-Date -Format "yyyy-MM-dd"),
    # Fill in the files but skip makeappx (for checking off Windows).
    [switch] $SkipPack
)

$ErrorActionPreference = "Stop"
$root = Split-Path -Parent $PSScriptRoot

if ($Version -notmatch '^\d+\.\d+\.\d+$') {
    throw "Version must look like 1.2.3, not '$Version'."
}
if (-not (Test-Path $ExePath)) {
    throw "Couldn't find $ExePath. Build it first with: zig build -Doptimize=ReleaseFast"
}

New-Item -ItemType Directory -Force -Path $OutDir | Out-Null
$OutDir = (Resolve-Path $OutDir).Path

function Fill([string] $text, [hashtable] $values) {
    foreach ($key in $values.Keys) {
        $text = $text.Replace("{{$key}}", $values[$key])
    }
    if ($text -match '\{\{([A-Z_]+)\}\}') {
        throw "No value for {{$($Matches[1])}}."
    }
    return $text
}

function Escape-Xml([string] $text) {
    return [System.Security.SecurityElement]::Escape($text)
}

# --- MSIX --------------------------------------------------------------------

$layout = Join-Path $OutDir "msix-layout"
if (Test-Path $layout) { Remove-Item -Recurse -Force $layout }
New-Item -ItemType Directory -Path $layout | Out-Null
Copy-Item $ExePath (Join-Path $layout "diskmosaic.exe")
Copy-Item (Join-Path $root "LICENSE") $layout
Copy-Item -Recurse (Join-Path $root "packaging/msix/Assets") (Join-Path $layout "Assets")

$manifest = Get-Content (Join-Path $root "packaging/msix/AppxManifest.xml") -Raw
$manifest = Fill $manifest @{
    VERSION                = $Version
    IDENTITY_NAME          = (Escape-Xml $IdentityName)
    PUBLISHER              = (Escape-Xml $Publisher)
    PUBLISHER_DISPLAY_NAME = (Escape-Xml $PublisherDisplayName)
}
[xml] $manifest | Out-Null # Fails here if the result isn't valid XML.
Set-Content -Path (Join-Path $layout "AppxManifest.xml") -Value $manifest -Encoding utf8NoBOM

if (-not $SkipPack) {
    $makeappx = Get-ChildItem "${env:ProgramFiles(x86)}\Windows Kits\10\bin\*\x64\makeappx.exe" -ErrorAction SilentlyContinue |
        Sort-Object FullName -Descending | Select-Object -First 1
    if (-not $makeappx) { throw "Couldn't find makeappx.exe. Install the Windows SDK." }
    $msix = Join-Path $OutDir "DiskMosaic-v$Version-x64.msix"
    & $makeappx.FullName pack /o /d $layout /p $msix
    if ($LASTEXITCODE -ne 0) { throw "makeappx failed with exit code $LASTEXITCODE." }
    Write-Host "Built $msix"
}

# --- winget ------------------------------------------------------------------

if ($ZipPath -and $ZipUrl) {
    $sha = (Get-FileHash -Algorithm SHA256 $ZipPath).Hash
    $wingetDir = Join-Path $OutDir "winget/manifests/m/McQForYouDesign/DiskMosaic/$Version"
    New-Item -ItemType Directory -Force -Path $wingetDir | Out-Null
    $values = @{
        VERSION      = $Version
        ZIP_URL      = $ZipUrl
        ZIP_SHA256   = $sha
        RELEASE_DATE = $ReleaseDate
    }
    Get-ChildItem (Join-Path $root "packaging/winget/*.yaml") | ForEach-Object {
        $text = Fill (Get-Content $_.FullName -Raw) $values
        Set-Content -Path (Join-Path $wingetDir $_.Name) -Value $text -Encoding utf8NoBOM -NoNewline
    }
    Write-Host "Wrote the winget manifests to $wingetDir"
} else {
    Write-Host "Skipped the winget manifests (no -ZipPath and -ZipUrl)."
}
