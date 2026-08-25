<#
.SYNOPSIS
    Runs dev/selftest.lua headlessly against the real engine.

.DESCRIPTION
    Stages the repository into a temp folder with the selftest wired into
    control.lua (the repo itself is never modified), zips it, and has Factorio
    create a throwaway map there - which runs on_init and with it the selftest.

    A throwaway config file moves the instance lock into the temp folder, so
    this works while the real game is open, and never touches the real mods
    folder, saves or script-output.

    Prints every [GT-SELFTEST] line and fails if the run failed or the summary
    is missing/failing.

.PARAMETER FactorioExe
    Path to factorio.exe. Defaults to the Steam install.

.PARAMETER WithAlienBiomes
    Also copy alien-biomes (+graphics) from the real mods folder into the test
    mod directory, to cover mods that share variation tables between trees.

.PARAMETER KeepTemp
    Leave the temp folder behind for inspection; its path is printed.

.EXAMPLE
    .\dev\run-selftest.ps1
    .\dev\run-selftest.ps1 -WithAlienBiomes -KeepTemp
#>
[CmdletBinding()]
param(
    [string]$FactorioExe = 'C:\Program Files (x86)\Steam\steamapps\common\Factorio\bin\x64\factorio.exe',
    [switch]$WithAlienBiomes,
    [switch]$KeepTemp
)

$ErrorActionPreference = 'Stop'

$RepoDir = Split-Path -Parent $PSScriptRoot
$info = Get-Content -LiteralPath (Join-Path $RepoDir 'info.json') -Raw | ConvertFrom-Json
$ModName = $info.name
$Version = $info.version

if (-not (Test-Path -LiteralPath $FactorioExe)) {
    throw "factorio.exe not found at '$FactorioExe'. Pass -FactorioExe."
}

$tmp = Join-Path ([System.IO.Path]::GetTempPath()) ("gt-selftest-" + [System.Guid]::NewGuid().ToString('N').Substring(0, 8))
$stage = Join-Path $tmp "stage\$ModName"
$modsDir = Join-Path $tmp 'mods'
$writeData = Join-Path $tmp 'wd'
New-Item -ItemType Directory -Path $stage, $modsDir, $writeData -Force | Out-Null

try {
    # ---- stage the repo (dev/ INCLUDED, unlike build.ps1) -------------------
    $skipDirs = @('.git', '.github', '.claude', '.vscode', 'dist')
    foreach ($item in Get-ChildItem -LiteralPath $RepoDir -Force) {
        if ($item.PSIsContainer) {
            if ($skipDirs -contains $item.Name) { continue }
            Copy-Item -LiteralPath $item.FullName -Destination (Join-Path $stage $item.Name) -Recurse -Force
        }
        elseif ($item.Name -notlike '*.zip') {
            Copy-Item -LiteralPath $item.FullName -Destination (Join-Path $stage $item.Name) -Force
        }
    }

    # ---- wire the selftest into the staged control.lua ----------------------
    Add-Content -LiteralPath (Join-Path $stage 'control.lua') -Value @'

-- TEMPORARY selftest wiring (test build only, never committed)
local __selftest = require("dev.selftest")
script.on_init(function()
  init_storage()
  refresh_shortcuts()
  __selftest.run()
end)
'@

    # forward-slash entry names, same as build.ps1 (Compress-Archive writes backslashes)
    Add-Type -AssemblyName System.IO.Compression | Out-Null
    Add-Type -AssemblyName System.IO.Compression.FileSystem | Out-Null
    $stagingParent = Split-Path -Parent $stage
    $archive = [System.IO.Compression.ZipFile]::Open((Join-Path $modsDir "${ModName}_${Version}.zip"), [System.IO.Compression.ZipArchiveMode]::Create)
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

    if ($WithAlienBiomes) {
        $realMods = Join-Path $env:APPDATA 'Factorio\mods'
        $ab = @(Get-ChildItem -LiteralPath $realMods -Filter 'alien-biomes*.zip' -ErrorAction SilentlyContinue)
        if ($ab.Count -eq 0) { throw "No alien-biomes*.zip found in $realMods" }
        $ab | ForEach-Object {
            Write-Host "Adding $($_.Name)"
            Copy-Item -LiteralPath $_.FullName -Destination $modsDir
        }
    }

    # ---- throwaway config moves the instance lock into $tmp -----------------
    $configPath = Join-Path $tmp 'fconfig.ini'
    @(
        '[path]'
        'read-data=__PATH__system-read-data__'
        "write-data=$($writeData -replace '\\', '/')"
        ''
        '[general]'
        'locale=auto'
    ) | Set-Content -LiteralPath $configPath -Encoding ascii

    # ---- run ----------------------------------------------------------------
    # factorio.exe is a GUI-subsystem binary: `&` would return immediately, so
    # Start-Process -Wait it and take the exit code from the process object.
    Write-Host "Creating throwaway map with $ModName $Version ..." -ForegroundColor Cyan
    $proc = Start-Process -FilePath $FactorioExe -ArgumentList @(
        '-c', ('"{0}"' -f $configPath)
        '--create', ('"{0}"' -f (Join-Path $tmp 't.zip'))
        '--mod-directory', ('"{0}"' -f $modsDir)
    ) -Wait -PassThru -RedirectStandardOutput (Join-Path $tmp 'stdout.log') -RedirectStandardError (Join-Path $tmp 'stderr.log')
    $exit = $proc.ExitCode

    $log = Join-Path $writeData 'factorio-current.log'
    $lines = @()
    foreach ($f in @($log, (Join-Path $tmp 'stdout.log'), (Join-Path $tmp 'stderr.log'))) {
        if (Test-Path -LiteralPath $f) { $lines += Get-Content -LiteralPath $f }
    }

    $selftestLines = $lines | Where-Object { $_ -match '\[GT-SELFTEST\]' }
    $selftestLines | ForEach-Object {
        $color = if ($_ -match 'FAIL') { 'Red' } elseif ($_ -match 'PASS') { 'DarkGreen' } else { 'Gray' }
        Write-Host $_ -ForegroundColor $color
    }

    $errors = $lines | Where-Object { $_ -match 'Error(Util|\b)' -and $_ -notmatch '\[GT-SELFTEST\]' }
    if ($errors) { $errors | Select-Object -First 12 | ForEach-Object { Write-Host $_ -ForegroundColor Red } }

    $summary = $selftestLines | Where-Object { $_ -match '=== done: (\d+) passed, (\d+) failed ===' } | Select-Object -Last 1
    if ($exit -ne 0) {
        throw "Factorio exited with code $exit - see $log"
    }
    if (-not $summary) {
        throw "Selftest summary line not found - the selftest did not run to completion. See $log"
    }
    if ($summary -notmatch ', 0 failed') {
        throw "Selftest reported failures."
    }
    Write-Host "Selftest OK." -ForegroundColor Green
}
finally {
    if ($KeepTemp) {
        Write-Host "Temp kept at $tmp"
    }
    elseif (Test-Path -LiteralPath $tmp) {
        Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
    }
}
