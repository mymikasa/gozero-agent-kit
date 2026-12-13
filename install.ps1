<#
.SYNOPSIS
    Install or upgrade gozero-agent-kit into a Go-Zero API repository (local or via Git).

.DESCRIPTION
    Copies AGENTS.md, .specify/memory/constitution.md, .agents/skills/*,
    .golangci.yml, Makefile, and docs/sdd/_template.md into a target Go project.
    Automatically detects module path and Go version from <Target>/go.mod.
    Supports installing directly from a Git repository URL via -Repo and -Ref.

.EXAMPLE
    .\install.cmd -Target E:\work\order-api
    .\install.cmd -Target E:\work\order-api -LocalOnly
    .\install.cmd -Target E:\work\order-api -Repo mymikasa/gozero-agent-kit -Ref v2.0.0 -LocalOnly
    .\install.cmd -Target E:\work\order-api -Repo https://github.com/mymikasa/gozero-agent-kit.git -UpgradeSkills
    .\install.cmd -Target E:\work\order-api -Lang en -DryRun
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory = $true, Position = 0)]
    [string]$Target,

    [ValidateSet('zh', 'en')]
    [string]$Lang = 'zh',

    [string]$Repo = '',
    [string]$Ref = '',

    [string]$Module = '',
    [string]$GoVersion = '',
    [string]$AppName = '',

    [switch]$Force,
    [switch]$UpgradeSkills,
    [switch]$LocalOnly,
    [switch]$DryRun
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

$ScriptRoot = $PSScriptRoot
$Utf8NoBom  = New-Object System.Text.UTF8Encoding($false)
$TempClone  = ''
$KitRoot    = $ScriptRoot

function Read-Utf8Text([string]$Path) {
    return [System.IO.File]::ReadAllText($Path, $Utf8NoBom)
}

function Write-Utf8Text([string]$Path, [string]$Content) {
    $parent = Split-Path -Parent $Path
    if (-not (Test-Path -LiteralPath $parent)) {
        [System.IO.Directory]::CreateDirectory($parent) | Out-Null
    }
    # Normalize to LF for cross-platform safety (Makefile / Docker / Git)
    $normalized = $Content -replace "`r`n", "`n"
    [System.IO.File]::WriteAllText($Path, $normalized, $Utf8NoBom)
}

try {
    # Optional Git remote source: supports full URLs or GitHub "owner/repo" shorthand
    if ($Repo) {
        if (-not (Get-Command git -ErrorAction SilentlyContinue)) {
            throw "git is required when using -Repo."
        }
        if ((-not (Test-Path -LiteralPath $Repo)) -and ($Repo -match '^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$')) {
            $Repo = "https://github.com/$Repo.git"
        }
        $TempClone = Join-Path ([System.IO.Path]::GetTempPath()) ("gozero-agent-kit-" + [System.Guid]::NewGuid().ToString('N').Substring(0, 8))
        $gitArgs = @('clone', '--depth', '1')
        if ($Ref) {
            $gitArgs += @('--branch', $Ref)
        }
        $gitArgs += @($Repo, $TempClone)

        Write-Host "Cloning kit from Git: $Repo $(if ($Ref) { "(ref: $Ref)" }) ..." -ForegroundColor Cyan
        # PowerShell 5.1 treats native stderr progress lines from git as terminating errors under Stop
        $prevEap = $ErrorActionPreference
        $ErrorActionPreference = 'Continue'
        try {
            & git @gitArgs
            $gitExit = $LASTEXITCODE
        } finally {
            $ErrorActionPreference = $prevEap
        }
        if ($gitExit -ne 0) {
            throw "git clone failed with exit code $gitExit"
        }
        $KitRoot = $TempClone
    } elseif (-not $KitRoot) {
        throw "When running remotely via irm, -Repo <owner/repo> is required."
    }

    # Resolve target path
    if (-not (Test-Path -LiteralPath $Target)) {
        if ($DryRun) {
            Write-Host "[DRY-RUN] Would create target directory: $Target" -ForegroundColor Cyan
        } else {
            New-Item -ItemType Directory -Force -Path $Target | Out-Null
        }
    }
    $TargetRoot = if (Test-Path -LiteralPath $Target) { (Resolve-Path -LiteralPath $Target).Path } else { $Target }

    # Auto-detect module path and Go version from target go.mod
    $goModPath = Join-Path $TargetRoot 'go.mod'
    if (Test-Path -LiteralPath $goModPath) {
        $goModLines = Get-Content -LiteralPath $goModPath
        foreach ($line in $goModLines) {
            if (-not $Module -and $line -match '^\s*module\s+(\S+)') {
                $Module = $Matches[1]
            }
            if (-not $GoVersion -and $line -match '^\s*go\s+(\S+)') {
                $GoVersion = $Matches[1]
            }
        }
    }

    if (-not $AppName) {
        if ($Module) {
            $AppName = ($Module -split '/')[-1]
        } else {
            $AppName = Split-Path -Leaf $TargetRoot
        }
    }

    $EffectiveModule = if ($Module) { $Module } else { '<your-module>' }
    $EffectiveGoVer  = if ($GoVersion) { $GoVersion } else { '<按 go.mod 填写精确版本>' }

    Write-Host "=== gozero-agent-kit Installer ===" -ForegroundColor Green
    Write-Host "  Kit Source : $(if ($Repo) { "$Repo$(if ($Ref) { "@$Ref" })" } else { $KitRoot })"
    Write-Host "  Target     : $TargetRoot"
    Write-Host "  Language   : $Lang"
    Write-Host "  Module     : $EffectiveModule"
    Write-Host "  Go Version : $EffectiveGoVer"
    Write-Host "  App Name   : $AppName"
    if ($UpgradeSkills) { Write-Host "  Mode       : UpgradeSkills (only constitution & skills overwritten)" -ForegroundColor Yellow }
    elseif ($Force)     { Write-Host "  Mode       : Force (overwrite all managed kit files)" -ForegroundColor Yellow }
    else                { Write-Host "  Mode       : Safe (skip existing files)" }
    if ($DryRun)        { Write-Host "  DryRun     : ON (no files will be modified)" -ForegroundColor Cyan }
    if ($LocalOnly)     { Write-Host "  Git Ignore : LocalOnly (adds installed paths to .git/info/exclude)" -ForegroundColor Cyan }
    Write-Host ""

    $stats = @{ Added = 0; Updated = 0; Skipped = 0 }
    $excludeEntries = New-Object System.Collections.Generic.List[string]

    function Install-ManagedFile {
        param(
            [string]$SrcRelPath,
            [string]$DstRelPath,
            [bool]$IsSharedStandard = $false,
            [scriptblock]$Transform = $null
        )

        $srcFull = Join-Path $KitRoot $SrcRelPath
        if (-not (Test-Path -LiteralPath $srcFull)) {
            throw "Missing kit source file: $srcFull"
        }

        $dstFull = Join-Path $TargetRoot $DstRelPath
        $exists  = Test-Path -LiteralPath $dstFull

        if ($UpgradeSkills -and (-not $IsSharedStandard)) {
            Write-Host "  [SKIP] $DstRelPath (preserved in -UpgradeSkills mode)" -ForegroundColor DarkGray
            $stats.Skipped++
            return
        }

        $canOverwrite = $Force -or ($UpgradeSkills -and $IsSharedStandard)
        if ($exists -and (-not $canOverwrite)) {
            Write-Host "  [SKIP] $DstRelPath (already exists; use -Force or -UpgradeSkills)" -ForegroundColor DarkGray
            $stats.Skipped++
            return
        }

        $content = Read-Utf8Text $srcFull
        if ($null -ne $Transform) {
            $content = & $Transform $content
        }

        $action = if ($exists) { 'UPDATE' } else { 'ADD' }
        if ($DryRun) {
            Write-Host "  [DRY-RUN $action] $DstRelPath" -ForegroundColor Cyan
        } else {
            Write-Utf8Text $dstFull $content
            $color = if ($action -eq 'ADD') { 'Green' } else { 'Yellow' }
            Write-Host "  [$action] $DstRelPath" -ForegroundColor $color
        }

        if ($exists) { $stats.Updated++ } else {
            $stats.Added++
            $excludeEntries.Add(($DstRelPath -replace '\\', '/'))
        }
    }

    # 1. Constitution (shared standard)
    $constitutionSrc = if ($Lang -eq 'zh') { '.specify\memory\constitution.zh.md' } else { '.specify\memory\constitution.md' }
    Install-ManagedFile -SrcRelPath $constitutionSrc -DstRelPath '.specify\memory\constitution.md' -IsSharedStandard $true

    # 2. Skills (shared standards)
    $skillsSrcRoot = if ($Lang -eq 'zh') { 'skills-zh' } else { '.agents\skills' }
    $skillsSrcFull = Join-Path $KitRoot $skillsSrcRoot
    $skillFiles = Get-ChildItem -LiteralPath $skillsSrcFull -Recurse -File
    foreach ($file in $skillFiles) {
        $relFromSkills = $file.FullName.Substring($skillsSrcFull.Length).TrimStart('\', '/')
        $srcRel = Join-Path $skillsSrcRoot $relFromSkills
        $dstRel = Join-Path '.agents\skills' $relFromSkills
        Install-ManagedFile -SrcRelPath $srcRel -DstRelPath $dstRel -IsSharedStandard $true
    }

    # 3. SDD template (never touches user SDD files)
    Install-ManagedFile -SrcRelPath 'docs\sdd\_template.md' -DstRelPath 'docs\sdd\_template.md' -IsSharedStandard $false

    # 4. AGENTS.md (project-customized Go version)
    Install-ManagedFile -SrcRelPath 'AGENTS.md' -DstRelPath 'AGENTS.md' -IsSharedStandard $false -Transform {
        param($text)
        if ($GoVersion) {
            $text = $text.Replace('<按 go.mod 填写精确版本>', $GoVersion)
        }
        return $text
    }

    # 5. .golangci.yml (project-customized module path)
    Install-ManagedFile -SrcRelPath '.golangci.yml' -DstRelPath '.golangci.yml' -IsSharedStandard $false -Transform {
        param($text)
        if ($Module) {
            $text = $text.Replace('<your-module>', $Module)
        }
        return $text
    }

    # 6. Makefile (project-customized APP_NAME)
    Install-ManagedFile -SrcRelPath 'Makefile' -DstRelPath 'Makefile' -IsSharedStandard $false -Transform {
        param($text)
        if ($AppName) {
            $text = $text -replace '(?m)^APP_NAME\s*\?=\s*app$', "APP_NAME      ?= $AppName"
        }
        return $text
    }

    # Optional: hide newly installed files locally via .git/info/exclude (never touches .gitignore)
    if ($LocalOnly) {
        $excludePath = ''
        if (Test-Path -LiteralPath (Join-Path $TargetRoot '.git')) {
            if (Get-Command git -ErrorAction SilentlyContinue) {
                $prevEap = $ErrorActionPreference
                $ErrorActionPreference = 'Continue'
                try {
                    $gitExcludeRel = & git -C $TargetRoot rev-parse --git-path info/exclude 2>$null
                    if ($LASTEXITCODE -eq 0 -and $gitExcludeRel) {
                        $excludePath = if ([System.IO.Path]::IsPathRooted($gitExcludeRel)) { $gitExcludeRel } else { Join-Path $TargetRoot $gitExcludeRel }
                    }
                } finally {
                    $ErrorActionPreference = $prevEap
                }
            }
            if (-not $excludePath) {
                $excludePath = Join-Path $TargetRoot '.git\info\exclude'
            }
        }

        if (-not $excludePath) {
            Write-Host "  [WARN] -LocalOnly skipped: $TargetRoot is not a git repository." -ForegroundColor Yellow
        } else {
            $startMarker = '# >>> gozero-agent-kit (local-only)'
            $endMarker   = '# <<< gozero-agent-kit'
            $existingText = if (Test-Path -LiteralPath $excludePath) { Read-Utf8Text $excludePath } else { '' }
            $existingBlockEntries = New-Object System.Collections.Generic.List[string]
            if ($existingText -match "(?s)$([regex]::Escape($startMarker))\r?\n(.*?)\r?\n$([regex]::Escape($endMarker))") {
                foreach ($ln in ($Matches[1] -split "`r?`n")) {
                    $trimmed = $ln.Trim()
                    if ($trimmed) { $existingBlockEntries.Add($trimmed) }
                }
            }
            $merged = New-Object System.Collections.Generic.HashSet[string]
            foreach ($e in $existingBlockEntries) { [void]$merged.Add($e) }
            foreach ($e in $excludeEntries)       { [void]$merged.Add($e) }
            $sortedEntries = @($merged | Sort-Object)

            if ($sortedEntries.Count -gt 0) {
                $block = "$startMarker`n" + ($sortedEntries -join "`n") + "`n$endMarker"
                $cleaned = [regex]::Replace($existingText, "(?s)\r?\n?$([regex]::Escape($startMarker)).*?$([regex]::Escape($endMarker))\r?\n?", "`n")
                $cleaned = $cleaned.TrimEnd("`r", "`n")
                $newText = if ($cleaned) { "$cleaned`n`n$block`n" } else { "$block`n" }
                if ($DryRun) {
                    Write-Host "  [DRY-RUN UPDATE] .git/info/exclude ($($sortedEntries.Count) local-only entries)" -ForegroundColor Cyan
                } else {
                    Write-Utf8Text $excludePath $newText
                    Write-Host "  [UPDATE] .git/info/exclude ($($sortedEntries.Count) local-only entries; untracked by Git)" -ForegroundColor Cyan
                }
            }
        }
    }

    Write-Host ""
    Write-Host "Done! Added: $($stats.Added), Updated: $($stats.Updated), Skipped: $($stats.Skipped)" -ForegroundColor Green

    if (-not $Module) {
        Write-Host "Tip: go.mod was not found; remember to replace '<your-module>' in .golangci.yml." -ForegroundColor Yellow
    }
    if (-not $DryRun) {
        Write-Host "Next steps in target repo:" -ForegroundColor Cyan
        Write-Host "  1. Fill Golden References in AGENTS.md and check MAIN_FILE / CONFIG_FILE in Makefile."
        Write-Host "  2. Run: make check"
    }
}
finally {
    if ($TempClone -and (Test-Path -LiteralPath $TempClone)) {
        Remove-Item -LiteralPath $TempClone -Recurse -Force -ErrorAction SilentlyContinue
    }
}
