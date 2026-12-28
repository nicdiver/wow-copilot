[CmdletBinding()]
param(
    [string]$WoWForeverPath,
    [string]$AccountName,
    [string]$WorkspacePath,
    [switch]$ResetAdvice
)

$ErrorActionPreference = "Stop"
$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$addonSource = Join-Path $scriptDir "CoPilotExport"
$templatePath = Join-Path $scriptDir "GEMINI.md.template"

Write-Host "=== WoW Forever Co-Pilot Installer (v2.0.0) ===" -ForegroundColor Cyan
Write-Host ""

if (-not (Test-Path $addonSource)) {
    throw "Missing CoPilotExport folder next to Install-CoPilot.ps1: $addonSource"
}
if (-not (Test-Path $templatePath)) {
    throw "Missing GEMINI.md.template next to Install-CoPilot.ps1: $templatePath"
}

# 1. Locate WoW Forever (_forever_) directory
if (-not $WoWForeverPath) {
    $candidates = @()
    foreach ($drive in @("C", "D", "E", "F", "G")) {
        $root = "${drive}:\"
        if (-not (Test-Path $root)) { continue }
        $paths = @(
            "${drive}:\World of Warcraft\_forever_",
            "${drive}:\Program Files (x86)\World of Warcraft\_forever_",
            "${drive}:\Program Files\World of Warcraft\_forever_",
            "${drive}:\Games\World of Warcraft\_forever_",
            "${drive}:\Battle.net\World of Warcraft\_forever_"
        )
        foreach ($p in $paths) {
            if ((Test-Path $p) -and ($candidates -notcontains $p)) {
                $candidates += $p
            }
        }
    }

    if ($candidates.Count -eq 1) {
        $WoWForeverPath = $candidates[0]
        Write-Host "Detected WoW Forever folder: $WoWForeverPath" -ForegroundColor Green
    } elseif ($candidates.Count -gt 1) {
        Write-Host "Multiple WoW Forever folders found:" -ForegroundColor Yellow
        for ($i = 0; $i -lt $candidates.Count; $i++) {
            Write-Host "  [$($i + 1)] $($candidates[$i])"
        }
        $choice = Read-Host "Select folder number"
        $idx = 0
        if ([int]::TryParse($choice, [ref]$idx) -and $idx -ge 1 -and $idx -le $candidates.Count) {
            $WoWForeverPath = $candidates[$idx - 1]
        } else {
            throw "Invalid selection."
        }
    } else {
        $WoWForeverPath = Read-Host "Enter full path to your WoW Forever _forever_ folder (e.g. C:\World of Warcraft\_forever_)"
    }
}

$WoWForeverPath = $WoWForeverPath.Trim().Trim('"').TrimEnd('\')
if (-not (Test-Path $WoWForeverPath)) {
    throw "WoW Forever path not found: $WoWForeverPath"
}

# 2. Locate WTF\Account\<ACCOUNT>
$wtfAccountRoot = Join-Path $WoWForeverPath "WTF\Account"
if (-not $AccountName) {
    if (-not (Test-Path $wtfAccountRoot)) {
        throw "Could not find WTF\Account under $WoWForeverPath. Launch WoW Forever once and log in first."
    }
    $accounts = Get-ChildItem -Path $wtfAccountRoot -Directory |
        Where-Object { $_.Name -ne "SavedVariables" } |
        Select-Object -ExpandProperty Name

    if ($accounts.Count -eq 0) {
        $AccountName = Read-Host "Enter your WoW account folder name under $wtfAccountRoot"
    } elseif ($accounts.Count -eq 1) {
        $AccountName = $accounts[0]
        Write-Host "Detected WoW account: $AccountName" -ForegroundColor Green
    } else {
        Write-Host "Multiple WoW accounts found:" -ForegroundColor Yellow
        for ($i = 0; $i -lt $accounts.Count; $i++) {
            Write-Host "  [$($i + 1)] $($accounts[$i])"
        }
        $choice = Read-Host "Select account number"
        $idx = 0
        if ([int]::TryParse($choice, [ref]$idx) -and $idx -ge 1 -and $idx -le $accounts.Count) {
            $AccountName = $accounts[$idx - 1]
        } else {
            throw "Invalid selection."
        }
    }
}

$AccountName = $AccountName.Trim()
$svPath = Join-Path $wtfAccountRoot "$AccountName\SavedVariables\CoPilotExport.lua"

# 3. Install CoPilotExport addon (preserve existing CoPilotAdvice.lua on upgrades)
$addonsRoot = Join-Path $WoWForeverPath "Interface\AddOns"
$addonDest = Join-Path $addonsRoot "CoPilotExport"
New-Item -ItemType Directory -Path $addonDest -Force | Out-Null

$existingAdvice = Join-Path $addonDest "CoPilotAdvice.lua"
$preserveAdvice = (Test-Path $existingAdvice) -and (-not $ResetAdvice)

Get-ChildItem -Path $addonSource -File | ForEach-Object {
    if ($_.Name -eq "CoPilotAdvice.lua" -and $preserveAdvice) {
        Write-Host "Preserving existing CoPilotAdvice.lua (use -ResetAdvice to overwrite)." -ForegroundColor Yellow
    } else {
        Copy-Item -Path $_.FullName -Destination (Join-Path $addonDest $_.Name) -Force
    }
}
Write-Host "Installed addon to: $addonDest" -ForegroundColor Green

# 4. Configure Gemini CLI workspace & GEMINI.md
if (-not $WorkspacePath) {
    $defaultWs = Join-Path $env:USERPROFILE "wow-copilot"
    $inputWs = Read-Host "Gemini CLI workspace folder [$defaultWs]"
    $WorkspacePath = if ([string]::IsNullOrWhiteSpace($inputWs)) { $defaultWs } else { $inputWs.Trim().Trim('"') }
}

New-Item -ItemType Directory -Path $WorkspacePath -Force | Out-Null
$rendered = (Get-Content -Path $templatePath -Raw) `
    -replace '\{\{WOW_FOREVER_PATH\}\}', $WoWForeverPath `
    -replace '\{\{ACCOUNT_NAME\}\}', $AccountName

$geminiMd = Join-Path $WorkspacePath "GEMINI.md"
if (Test-Path $geminiMd) {
    $stamp = Get-Date -Format "yyyyMMdd-HHmmss"
    $backup = "$geminiMd.bak-$stamp"
    Copy-Item -Path $geminiMd -Destination $backup -Force
    $existingContent = Get-Content -Path $geminiMd -Raw
    if ($existingContent -match "WoW Forever Co-Pilot") {
        $confirm = Read-Host "GEMINI.md already contains a Co-Pilot section. Append fresh copy? (y/N)"
        if ($confirm -match '^[Yy]') {
            Add-Content -Path $geminiMd -Value "`r`n`r`n$rendered" -Encoding UTF8
            Write-Host "Appended Co-Pilot instructions to $geminiMd (backup: $backup)" -ForegroundColor Green
        } else {
            Write-Host "Kept existing $geminiMd unchanged (backup: $backup)" -ForegroundColor Yellow
        }
    } else {
        Add-Content -Path $geminiMd -Value "`r`n`r`n$rendered" -Encoding UTF8
        Write-Host "Appended Co-Pilot instructions to $geminiMd (backup: $backup)" -ForegroundColor Green
    }
} else {
    Set-Content -Path $geminiMd -Value $rendered -Encoding UTF8
    Write-Host "Created $geminiMd" -ForegroundColor Green
}

# 5. Summary & Next Steps
Write-Host ""
Write-Host "=== Setup Complete! ===" -ForegroundColor Cyan
Write-Host "1. Launch WoW Forever, enable 'CoPilotExport' on the Character Select screen, and log in."
Write-Host "2. Type /reload in-game to write your first export to:"
Write-Host "   $svPath"
Write-Host "3. Open a terminal in:"
Write-Host "   $WorkspacePath"
Write-Host "   Run 'gemini' and type:  sync"
Write-Host "4. Back in WoW, type /reload and then /cp to view your live route, gear verdicts, and wishlist!"
Write-Host ""
Write-Host "Multi-character tip: Log into any alt, /reload, then say 'sync' (or 'sync <AltName>' / 'sync all')." -ForegroundColor Gray
Write-Host "Optional companion addons: TomTom (waypoints), ForeverDungeonJournal (Forever dungeon loot/quests)." -ForegroundColor Gray
