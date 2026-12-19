<#
.SYNOPSIS
    Deploys or disables the standalone FemmeEnhancement UE4SS Lua mod.

.DESCRIPTION
    Copies the mod package into:
      <GameRoot>\PUKEY_GODDESS_SHOT_TRICK\Binaries\Win64\ue4ss\Mods\FemmeEnhancement
    and, when the bundled copy is present, also copies ModSettingsMenu and its
    shared client library into the Mods directory. Both mods are enabled before
    the built-in Keybinds entry in mods.txt. Existing FemmeEnhancement entries
    are replaced. On deployment, the legacy Femme_Enhancement deployment
    directory and its entries are removed.

    This script does not install RE-UE4SS and does not start the game.
#>
param(
    [string]$GameRoot = "",
    [switch]$Disable
)

$ErrorActionPreference = "Stop"

$repoRoot = (Resolve-Path (Join-Path $PSScriptRoot "..")).Path
if ([string]::IsNullOrWhiteSpace($GameRoot)) {
    $GameRoot = Split-Path -Parent $repoRoot
}
$GameRoot = (Resolve-Path $GameRoot).Path

$running = Get-Process | Where-Object {
    $_.ProcessName -like "*PUKEY*" -or $_.ProcessName -like "*Bacchus*"
}
if ($running) {
    throw "PUKEY GODDESS SHOT TRICK is running. Close it cleanly before deploying FemmeEnhancement."
}

$win64Dir = Join-Path $GameRoot "PUKEY_GODDESS_SHOT_TRICK\Binaries\Win64"
$modsDir = Join-Path $win64Dir "ue4ss\Mods"
$modsTxt = Join-Path $modsDir "mods.txt"
if (-not (Test-Path -LiteralPath $modsDir)) {
    throw "RE-UE4SS Mods directory not found: $modsDir. Install RE-UE4SS for this game first."
}

$modName = "FemmeEnhancement"
$legacyModNames = @("Femme_Enhancement")
$srcModDir = Join-Path $repoRoot "ue4ss_mod\$modName"
$srcScriptsDir = Join-Path $srcModDir "Scripts"
$dstModDir = Join-Path $modsDir $modName
$dstScriptsDir = Join-Path $dstModDir "Scripts"
$dstAssetsDir = Join-Path $dstModDir "assets"

if (-not (Test-Path -LiteralPath $srcScriptsDir)) {
    throw "Source Scripts directory not found: $srcScriptsDir"
}

$srcSettingsMenuDir = Join-Path $repoRoot "ue4ss_mod\ModSettingsMenu"
$srcSharedSettingsMenuDir = Join-Path $repoRoot "ue4ss_mod\shared\ModSettingsMenu"
$srcSharedUEHelpersDir = Join-Path $repoRoot "ue4ss_mod\shared\UEHelpers"
$dstSettingsMenuDir = Join-Path $modsDir "ModSettingsMenu"
$dstSharedModsDir = Join-Path $modsDir "shared"
$dstSharedSettingsMenuDir = Join-Path $dstSharedModsDir "ModSettingsMenu"
$dstSharedUEHelpersDir = Join-Path $dstSharedModsDir "UEHelpers"

if (-not $Disable) {
    foreach ($requiredName in @("Scripts", "enabled.txt", "mod.json", "README.md")) {
        $requiredPath = Join-Path $srcModDir $requiredName
        if (-not (Test-Path -LiteralPath $requiredPath)) {
            throw "Required mod package file not found: $requiredPath"
        }
    }

    New-Item -ItemType Directory -Force -Path $dstModDir | Out-Null
    if (Test-Path -LiteralPath $dstScriptsDir) {
        Remove-Item -LiteralPath $dstScriptsDir -Recurse -Force
    }
    Copy-Item -LiteralPath $srcScriptsDir -Destination $dstModDir -Recurse -Force

    if (Test-Path -LiteralPath $dstAssetsDir) {
        Remove-Item -LiteralPath $dstAssetsDir -Recurse -Force
    }
    $srcAssetsDir = Join-Path $srcModDir "assets"
    if (Test-Path -LiteralPath $srcAssetsDir) {
        Copy-Item -LiteralPath $srcAssetsDir -Destination $dstModDir -Recurse -Force
    }

    Copy-Item -LiteralPath (Join-Path $srcModDir "mod.json") -Destination (Join-Path $dstModDir "mod.json") -Force
    Copy-Item -LiteralPath (Join-Path $srcModDir "README.md") -Destination (Join-Path $dstModDir "README.md") -Force
    $utf8NoBom = New-Object System.Text.UTF8Encoding($false)
    [System.IO.File]::WriteAllText((Join-Path $dstModDir "enabled.txt"), "", $utf8NoBom)

    if (Test-Path -LiteralPath $srcSettingsMenuDir) {
        if (Test-Path -LiteralPath $dstSettingsMenuDir) {
            Remove-Item -LiteralPath $dstSettingsMenuDir -Recurse -Force
        }
        Copy-Item -LiteralPath $srcSettingsMenuDir -Destination $modsDir -Recurse -Force
    }
    if (Test-Path -LiteralPath $srcSharedSettingsMenuDir) {
        New-Item -ItemType Directory -Force -Path $dstSharedModsDir | Out-Null
        if (Test-Path -LiteralPath $dstSharedSettingsMenuDir) {
            Remove-Item -LiteralPath $dstSharedSettingsMenuDir -Recurse -Force
        }
        Copy-Item -LiteralPath $srcSharedSettingsMenuDir -Destination $dstSharedModsDir -Recurse -Force
    }
    if (Test-Path -LiteralPath $srcSharedUEHelpersDir) {
        New-Item -ItemType Directory -Force -Path $dstSharedModsDir | Out-Null
        if (Test-Path -LiteralPath $dstSharedUEHelpersDir) {
            Remove-Item -LiteralPath $dstSharedUEHelpersDir -Recurse -Force
        }
        Copy-Item -LiteralPath $srcSharedUEHelpersDir -Destination $dstSharedModsDir -Recurse -Force
    }
} else {
    $enabledPath = Join-Path $dstModDir "enabled.txt"
    if (Test-Path -LiteralPath $enabledPath) {
        Remove-Item -LiteralPath $enabledPath -Force
    }
}

$desiredValue = if ($Disable) { "0" } else { "1" }
$desiredLine = "${modName} : $desiredValue"
$settingsMenuLine = "ModSettingsMenu : 1"

$lines = @()
if (Test-Path -LiteralPath $modsTxt) {
    $lines = Get-Content -LiteralPath $modsTxt -Encoding UTF8
}

$outLines = New-Object System.Collections.Generic.List[string]
$removedNames = @($modName) + $legacyModNames
$removedPattern = ($removedNames | ForEach-Object { [regex]::Escape($_) }) -join "|"
$removedLinePattern = "^\s*(?:$removedPattern)\s*:\s*[01]\s*$"
$settingsMenuLinePattern = "^\s*ModSettingsMenu\s*:\s*[01]\s*$"
foreach ($line in $lines) {
    if ($line -match $removedLinePattern -or (-not $Disable -and $line -match $settingsMenuLinePattern)) {
        continue
    }
    $outLines.Add($line)
}

$insertAt = -1
for ($i = 0; $i -lt $outLines.Count; $i++) {
    if ($outLines[$i] -match "^\s*;\s*Built-in keybinds") {
        $insertAt = $i
        break
    }
}
if ($insertAt -lt 0) {
    for ($i = 0; $i -lt $outLines.Count; $i++) {
        if ($outLines[$i] -match "^\s*Keybinds\s*:\s*[01]\s*$") {
            $insertAt = $i
            break
        }
    }
}
if ($insertAt -lt 0) {
    if (-not $Disable) {
        $outLines.Add($settingsMenuLine)
    }
    $outLines.Add($desiredLine)
} else {
    $outLines.Insert($insertAt, $desiredLine)
    if (-not $Disable) {
        $outLines.Insert($insertAt, $settingsMenuLine)
    }
}

$utf8NoBom = New-Object System.Text.UTF8Encoding($false)
[System.IO.File]::WriteAllText($modsTxt, ($outLines -join "`r`n") + "`r`n", $utf8NoBom)

foreach ($legacyName in $legacyModNames) {
    $legacyDstDir = Join-Path $modsDir $legacyName
    if ((Test-Path -LiteralPath $legacyDstDir) -and ($legacyDstDir -ne $dstModDir)) {
        Remove-Item -LiteralPath $legacyDstDir -Recurse -Force
        Write-Host "[FemmeEnhancement] Removed legacy deployment: $legacyDstDir"
    }
}

$otherEnabled = $false
foreach ($line in $outLines) {
    if ($line -match "^\s*TipsyGoddessMCP\s*:\s*1\s*$") {
        $otherEnabled = $true
    }
}
if (-not $Disable -and $otherEnabled) {
    Write-Warning "TipsyGoddessMCP is also enabled. Disable it before playing; both mods hook GA_Fam_SelectGlass_C:Select."
}

if ($Disable) {
    Write-Host "[FemmeEnhancement] Disabled in $modsTxt"
} else {
    Write-Host "[FemmeEnhancement] Deployed to $dstModDir"
    Write-Host "[FemmeEnhancement] Enabled in $modsTxt"
}
