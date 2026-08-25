<#
.SYNOPSIS
    Loads the data stage of the user's REAL mod set + the current repo, headlessly.

.DESCRIPTION
    Hardlinks every zip from the real Factorio mods folder into a temp mod
    directory (no copying of multi-GB graphics packs), copies mod-list.json and
    mod-settings.dat, replaces this mod's entry with a fresh build staged from
    the repository, and runs `factorio --dump-data` there - which executes the
    complete data stage (settings + data + updates + final-fixes for every
    enabled mod) and exits.

    This is the check that catches cross-mod data-stage breakage - e.g. another
    mod's final-fixes sweep tripping over prototypes this mod added - without
    launching the real game. Works while the game is open (the instance lock
    moves into the temp folder with a throwaway config).

.PARAMETER FactorioExe
    Path to factorio.exe. Defaults to the Steam install.

.PARAMETER ModsDir
    The real mods folder to mirror. Defaults to %APPDATA%\Factorio\mods.

.PARAMETER KeepTemp
    Leave the temp folder behind for inspection; its path is printed.

.EXAMPLE
    .\dev\check-modset.ps1
#>
[CmdletBinding()]
param(
    [string]$FactorioExe = 'C:\Program Files (x86)\Steam\steamapps\common\Factorio\bin\x64\factorio.exe',
    [string]$ModsDir = (Join-Path $env:APPDATA 'Factorio\mods'),
    [switch]$KeepTemp
)

$ErrorActionPreference = 'Stop'

$RepoDir = Split-Path -Parent $PSScriptRoot
$info = Get-Content -LiteralPath (Join-Path $RepoDir 'info.json') -Raw | ConvertFrom-Json
$ModName = $info.name
$Version = $info.version

if (-not (Test-Path -LiteralPath $FactorioExe)) { throw "factorio.exe not found at '$FactorioExe'." }
if (-not (Test-Path -LiteralPath $ModsDir)) { throw "Mods folder not found at '$ModsDir'." }

$tmp = Join-Path ([System.IO.Path]::GetTempPath()) ("gt-modset-" + [System.Guid]::NewGuid().ToString('N').Substring(0, 8))
$stage = Join-Path $tmp "stage\$ModName"
$testMods = Join-Path $tmp 'mods'
$writeData = Join-Path $tmp 'wd'
New-Item -ItemType Directory -Path $stage, $testMods, $writeData -Force | Out-Null

try {
    # ---- mirror the real mods folder via hardlinks ---------------------------
    $linked = 0
    foreach ($zip in Get-ChildItem -LiteralPath $ModsDir -Filter '*.zip') {
        if ($zip.Name -like "${ModName}_*") { continue } # replaced by the fresh build
        New-Item -ItemType HardLink -Path (Join-Path $testMods $zip.Name) -Target $zip.FullName | Out-Null
        $linked++
    }
    foreach ($f in @('mod-list.json', 'mod-settings.dat')) {
        $src = Join-Path $ModsDir $f
        if (Test-Path -LiteralPath $src) { Copy-Item -LiteralPath $src -Destination $testMods }
    }
    Write-Host "Mirrored $linked mod zips (hardlinks) + mod-list/settings."

    # ---- stage + zip the current repo (shipping shape: no dev/) --------------
    $skipDirs = @('.git', '.github', '.claude', '.vscode', 'dist', 'dev')
    foreach ($item in Get-ChildItem -LiteralPath $RepoDir -Force) {
        if ($item.PSIsContainer) {
            if ($skipDirs -contains $item.Name) { continue }
            Copy-Item -LiteralPath $item.FullName -Destination (Join-Path $stage $item.Name) -Recurse -Force
        }
        elseif ($item.Name -notlike '*.zip' -and $item.Name -notlike '*.ps1' -and $item.Name -notlike '*.md' -and $item.Name -ne '.gitignore') {
            Copy-Item -LiteralPath $item.FullName -Destination (Join-Path $stage $item.Name) -Force
        }
    }
    # forward-slash entry names, same as build.ps1 (Compress-Archive writes backslashes)
    Add-Type -AssemblyName System.IO.Compression | Out-Null
    Add-Type -AssemblyName System.IO.Compression.FileSystem | Out-Null
    $stagingParent = Split-Path -Parent $stage
    $archive = [System.IO.Compression.ZipFile]::Open((Join-Path $testMods "${ModName}_${Version}.zip"), [System.IO.Compression.ZipArchiveMode]::Create)
    try {
        foreach ($file in Get-ChildItem -LiteralPath $stage -Recurse -File) {
            $rel = $file.FullName.Substring($stagingParent.Length).TrimStart('\', '/').Replace('\', '/')
            [System.IO.Compression.ZipFileExtensions]::CreateEntryFromFile(
                $archive, $file.FullName, $rel,
                [System.IO.Compression.CompressionLevel]::Optimal) | Out-Null
        }
    }
    finally {
        $archive.Dispose()
    }

    # ---- throwaway config moves the instance lock into $tmp ------------------
    $configPath = Join-Path $tmp 'fconfig.ini'
    @(
        '[path]'
        'read-data=__PATH__system-read-data__'
        "write-data=$($writeData -replace '\\', '/')"
        ''
        '[general]'
        'locale=auto'
    ) | Set-Content -LiteralPath $configPath -Encoding ascii

    # ---- run the data stage --------------------------------------------------
    Write-Host "Running the full data stage ($linked mods + $ModName $Version) ..." -ForegroundColor Cyan
    $proc = Start-Process -FilePath $FactorioExe -ArgumentList @(
        '-c', ('"{0}"' -f $configPath)
        '--dump-data'
        '--mod-directory', ('"{0}"' -f $testMods)
    ) -Wait -PassThru -RedirectStandardOutput (Join-Path $tmp 'stdout.log') -RedirectStandardError (Join-Path $tmp 'stderr.log')
    $exit = $proc.ExitCode

    $lines = @()
    foreach ($f in @((Join-Path $writeData 'factorio-current.log'), (Join-Path $tmp 'stdout.log'), (Join-Path $tmp 'stderr.log'))) {
        if (Test-Path -LiteralPath $f) { $lines += Get-Content -LiteralPath $f }
    }

    $lines | Where-Object { $_ -match '\[ghosttrees\]' } | ForEach-Object { Write-Host $_ -ForegroundColor Gray }
    $errors = $lines | Where-Object { $_ -match 'Error|error while|Failed to load' } |
        Where-Object { $_ -notmatch 'ErrorUtil\.cpp:\d+: $' }
    if ($errors) { $errors | Select-Object -First 15 | ForEach-Object { Write-Host $_ -ForegroundColor Red } }

    if ($exit -ne 0) { throw "Data stage FAILED (exit $exit) - see $(Join-Path $writeData 'factorio-current.log')" }
    if (-not ($lines | Where-Object { $_ -match 'Data.raw dumped|dump-data' })) {
        # --dump-data logs little; a zero exit after final-fixes is the real signal
    }
    Write-Host "Data stage OK across the whole mod set." -ForegroundColor Green
}
finally {
    if ($KeepTemp) {
        Write-Host "Temp kept at $tmp"
    }
    elseif (Test-Path -LiteralPath $tmp) {
        Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
    }
}
