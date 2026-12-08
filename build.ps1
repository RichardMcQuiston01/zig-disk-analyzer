<#
.SYNOPSIS
Build DiskMosaic, asking a few questions first, then offer to start it.

.DESCRIPTION
Works in Windows PowerShell 5.1 and in PowerShell 7 on Windows, Linux and
macOS. See GETTING_STARTED.md for what each choice means.

.PARAMETER Yes
Take every default and don't start the app.

.EXAMPLE
powershell -ExecutionPolicy Bypass -File .\build.ps1

.EXAMPLE
.\build.ps1 -Yes
#>
[CmdletBinding()]
param(
    [switch]$Yes
)

$ErrorActionPreference = 'Stop'
Set-Location -LiteralPath $PSScriptRoot

# Without a console to answer from, take the defaults.
$assumeDefaults = $Yes.IsPresent -or [Console]::IsInputRedirected

# The answer typed, or $Default when it is left blank.
function Read-Answer([string]$Question, [string]$Default) {
    if ($assumeDefaults) { return $Default }
    $answer = Read-Host $Question
    if ([string]::IsNullOrWhiteSpace($answer)) { return $Default }
    return $answer.Trim()
}

# True for yes. $Default is 'y' or 'n'.
function Read-YesNo([string]$Question, [string]$Default) {
    $hint = if ($Default -eq 'y') { '[Y/n]' } else { '[y/N]' }
    return (Read-Answer "$Question $hint" $Default) -match '^[Yy]'
}

function Stop-Build([string]$Message) {
    Write-Host "Error: $Message" -ForegroundColor Red
    exit 1
}

# --- Zig -----------------------------------------------------------------------

if (-not (Get-Command zig -ErrorAction SilentlyContinue)) {
    Stop-Build 'zig was not found. Install Zig 0.16 or 0.17 with "winget install -e --id zig.zig", or download it from https://ziglang.org/download/ and add it to your PATH. Then open a new terminal and run this script again.'
}
$zigVersion = (& zig version).Trim()
if ($zigVersion -match '^0\.1[67]\.') {
    Write-Host "Zig $zigVersion"
} else {
    Write-Host "Warning: Zig $zigVersion is not tested. DiskMosaic needs Zig 0.16 or 0.17." -ForegroundColor Yellow
}

# --- What to build for -------------------------------------------------------------

# Windows PowerShell 5.1 runs only on Windows and has no $IsWindows.
if ($PSVersionTable.PSEdition -eq 'Desktop' -or $IsWindows) {
    $hostOs = 'windows'
} elseif ($IsMacOS) {
    $hostOs = 'macos'
} elseif ($IsLinux) {
    $hostOs = 'linux'
} else {
    $hostOs = 'unknown'
}

$targetOs = $hostOs
$targetArgs = @()
Write-Host ''
Write-Host "This computer runs: $hostOs"
if ($hostOs -eq 'linux' -or $hostOs -eq 'macos') {
    Write-Host '  1) Build for this computer'
    Write-Host '  2) Build for Windows (x86_64), using the raylib copy in vendor/raylib'
    $choice = Read-Answer 'Choose 1 or 2 [1]' '1'
} elseif ($hostOs -eq 'unknown') {
    $choice = '2'
} else {
    # On Windows the two are the same.
    $choice = '1'
}
switch ($choice) {
    '1' { }
    '2' {
        $targetOs = 'windows'
        $targetArgs = @('-Dtarget=x86_64-windows-gnu')
    }
    default { Stop-Build 'Please choose 1 or 2.' }
}

# --- Options -----------------------------------------------------------------------

Write-Host ''
$buildArgs = @()
if (Read-YesNo 'Release build (fast, no console window on Windows)? No makes a debug build.' 'y') {
    $buildArgs += '-Doptimize=ReleaseFast'
    $buildType = 'release'
} else {
    $buildType = 'debug'
}

# raylib: Windows has a copy in the repo; Linux and macOS need one.
Write-Host ''
Write-Host 'raylib 5.5: the folder that holds its lib and include folders.'
switch ($targetOs) {
    'windows' { Write-Host 'Leave blank to use the copy in vendor\raylib.' }
    'macos' { Write-Host 'Leave blank to use raylib from Homebrew (brew install raylib pkg-config).' }
    default { Write-Host 'Leave blank to use a raylib installed on the system (found with pkg-config).' }
}
# Drop quotes around a pasted path, and expand a leading ~.
$raylibPath = (Read-Answer 'raylib folder (optional)' '').Trim('"', "'")
if ($raylibPath.StartsWith('~')) { $raylibPath = $HOME + $raylibPath.Substring(1) }
if ($raylibPath) {
    $hasLib = Test-Path -LiteralPath (Join-Path $raylibPath 'lib') -PathType Container
    $hasInclude = Test-Path -LiteralPath (Join-Path $raylibPath 'include') -PathType Container
    if (-not ($hasLib -and $hasInclude)) { Stop-Build "`"$raylibPath`" doesn't hold lib and include folders." }
    $buildArgs += "-Draylib_path=$raylibPath"
} elseif ($targetOs -eq 'linux') {
    $found = $false
    if (Get-Command pkg-config -ErrorAction SilentlyContinue) {
        & pkg-config --exists raylib
        $found = $LASTEXITCODE -eq 0
    }
    if (-not $found) {
        Write-Host 'Warning: no raylib was found with pkg-config, so the build will likely fail.' -ForegroundColor Yellow
        Write-Host '         Download raylib-5.5_linux_amd64.tar.gz from https://github.com/raysan5/raylib/releases/tag/5.5,' -ForegroundColor Yellow
        Write-Host '         unpack it, and give its folder above. See GETTING_STARTED.md.' -ForegroundColor Yellow
    }
}

Write-Host ''
$runTests = Read-YesNo 'Run the tests before building?' 'n'

# --- Build ---------------------------------------------------------------------------

Write-Host ''
$allArgs = @($targetArgs) + @($buildArgs)
if ($runTests) {
    Write-Host "> zig build test $($allArgs -join ' ')"
    & zig build test @allArgs
    if ($LASTEXITCODE -ne 0) { Stop-Build 'The tests failed.' }
    Write-Host 'Tests passed.'
}
Write-Host "> zig build $($allArgs -join ' ')"
& zig build @allArgs
if ($LASTEXITCODE -ne 0) { Stop-Build 'The build failed. See the messages above.' }

$exeName = if ($targetOs -eq 'windows') { 'diskmosaic.exe' } else { 'diskmosaic' }
$exe = Join-Path (Join-Path 'zig-out' 'bin') $exeName
Write-Host ''
Write-Host "Built a $buildType version: $exe"

# --- Start it ------------------------------------------------------------------------

# Only an app built for this computer can run here.
if ($targetOs -ne $hostOs) {
    Write-Host "Copy it to a $targetOs computer to run it."
    exit 0
}
if ($assumeDefaults) { exit 0 }
if (Read-YesNo 'Start DiskMosaic now?' 'y') {
    # In its own process, so closing this window leaves the app open.
    $fullPath = (Resolve-Path -LiteralPath $exe).Path
    Start-Process -FilePath $fullPath -WorkingDirectory (Split-Path $fullPath)
    Write-Host 'DiskMosaic is starting.'
}
