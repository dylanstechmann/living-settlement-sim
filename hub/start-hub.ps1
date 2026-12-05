<#
.SYNOPSIS
Windows PowerShell launcher for the Local Settlement Hub server.

.DESCRIPTION
Starts hub/settlement_hub.py for the Living Settlement Sim workspace with
safe owner-only loopback defaults (127.0.0.1:8700). LAN binding, read-only
spectator tokens, and guarded git push remain OFF unless explicitly opted in.

Prints the expected owner.token path so you know where to retrieve your local
session token, and NEVER reads or prints any token file contents.

Personal hobby and learning project (AI-assisted development).
Compatible with Windows PowerShell 5.1 and PowerShell 7+.

.PARAMETER Workspace
Directory containing sibling portfolio repositories. Defaults to the parent
directory of the living-settlement-sim repository root.

.PARAMETER HostAddress
Bind host address (default: 127.0.0.1). When -Lan is passed without an
explicit -HostAddress, settlement_hub.py binds 0.0.0.0.

.PARAMETER Port
Bind TCP port (default: 8700).

.PARAMETER NoBrowser
Do not automatically open the local hub URL in the default web browser.

.PARAMETER Lan
Opt in to LAN binding (--lan). Off by default for loopback-only safety.

.PARAMETER Spectators
Opt in to read-only spectator.token authentication (--spectators). Off by default.

.PARAMETER Push
Opt in to guarded git push support (--push). Off by default.

.PARAMETER DataDir
Optional external hub data directory (--data-dir). Overrides
SETTLEMENT_HUB_DATA_DIR and the default %APPDATA%\living-settlement-hub folder.

.PARAMETER DryRun
Print resolved configuration, expected owner token path, and exact launch
command without starting the server.

.EXAMPLE
.\hub\start-hub.ps1

.EXAMPLE
.\hub\start-hub.ps1 -NoBrowser -Port 8750

.EXAMPLE
.\hub\start-hub.ps1 -DryRun
#>

[CmdletBinding()]
param(
    [string]$Workspace = "",

    [string]$HostAddress = "127.0.0.1",

    [ValidateRange(1, 65535)]
    [int]$Port = 8700,

    [switch]$NoBrowser,

    [switch]$Lan,

    [switch]$Spectators,

    [switch]$Push,

    [string]$DataDir = "",

    [switch]$DryRun
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

function Format-ArgForDisplay {
    param([string]$Arg)
    if ($null -eq $Arg) {
        return '""'
    }
    if ($Arg.Length -eq 0 -or $Arg -match '[\s"''<>&|;,]') {
        $escaped = ($Arg -replace '(\\*)"', '$1$1\"') -replace '(\\+)$', '$1$1'
        return '"' + $escaped + '"'
    }
    return $Arg
}

function Format-HostForUrl {
    param([string]$HostName)
    $clean = $HostName.Trim()
    if ($clean.Contains(":") -and -not ($clean.StartsWith("[") -and $clean.EndsWith("]"))) {
        return "[" + $clean + "]"
    }
    return $clean
}

function Format-CommandLine {
    param(
        [string]$Executable,
        [string[]]$Arguments
    )
    $parts = New-Object System.Collections.Generic.List[string]
    [void]$parts.Add((Format-ArgForDisplay -Arg $Executable))
    foreach ($item in @($Arguments)) {
        [void]$parts.Add((Format-ArgForDisplay -Arg $item))
    }
    return ($parts.ToArray() -join " ")
}

function Resolve-ExpectedDataDir {
    param([string]$ExplicitDataDir)
    if (-not [string]::IsNullOrWhiteSpace($ExplicitDataDir)) {
        return [System.IO.Path]::GetFullPath($ExplicitDataDir.Trim())
    }
    if (-not [string]::IsNullOrWhiteSpace($env:SETTLEMENT_HUB_DATA_DIR)) {
        return [System.IO.Path]::GetFullPath($env:SETTLEMENT_HUB_DATA_DIR.Trim())
    }
    if (-not [string]::IsNullOrWhiteSpace($env:APPDATA)) {
        return (Join-Path $env:APPDATA "living-settlement-hub")
    }
    $userHome = $env:USERPROFILE
    if ([string]::IsNullOrWhiteSpace($userHome)) {
        $userHome = $HOME
    }
    $appDataDir = Join-Path $userHome "AppData"
    $roamingDir = Join-Path $appDataDir "Roaming"
    return (Join-Path $roamingDir "living-settlement-hub")
}

function Resolve-HubRunner {
    param([string]$RepoRoot)

    $uvCmd = Get-Command -Name "uv" -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($null -ne $uvCmd -and -not [string]::IsNullOrWhiteSpace($uvCmd.Source)) {
        return [PSCustomObject]@{
            Kind       = "uv"
            Executable = $uvCmd.Source
            PrefixArgs = @("run", "--no-project")
            Label      = "uv (PEP 723 inline dependencies)"
        }
    }

    $venvScripts = Join-Path $RepoRoot ".venv"
    $winScriptsDir = Join-Path $venvScripts "Scripts"
    $winVenvPy = Join-Path $winScriptsDir "python.exe"
    if (Test-Path -LiteralPath $winVenvPy -PathType Leaf) {
        return [PSCustomObject]@{
            Kind       = "venv"
            Executable = $winVenvPy
            PrefixArgs = @()
            Label      = "repo .venv Python"
        }
    }

    $posixBinDir = Join-Path $venvScripts "bin"
    $posixVenvPy = Join-Path $posixBinDir "python"
    if (Test-Path -LiteralPath $posixVenvPy -PathType Leaf) {
        return [PSCustomObject]@{
            Kind       = "venv"
            Executable = $posixVenvPy
            PrefixArgs = @()
            Label      = "repo .venv Python"
        }
    }

    $pyCandidates = @(Get-Command -Name "python" -CommandType Application -All -ErrorAction SilentlyContinue)
    foreach ($pyCmd in $pyCandidates) {
        if ($null -eq $pyCmd -or [string]::IsNullOrWhiteSpace($pyCmd.Source)) {
            continue
        }
        if ($pyCmd.Source -like '*\Microsoft\WindowsApps\python.exe') {
            continue
        }
        return [PSCustomObject]@{
            Kind       = "python"
            Executable = $pyCmd.Source
            PrefixArgs = @()
            Label      = "system python"
        }
    }

    $pyLauncher = Get-Command -Name "py" -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($null -ne $pyLauncher -and -not [string]::IsNullOrWhiteSpace($pyLauncher.Source)) {
        return [PSCustomObject]@{
            Kind       = "py"
            Executable = $pyLauncher.Source
            PrefixArgs = @("-3")
            Label      = "Windows Python launcher (py -3)"
        }
    }

    return $null
}

function Write-InstallInstructions {
    Write-Host ""
    Write-Host "Could not find 'uv', '.venv\Scripts\python.exe', or 'python' on PATH."
    Write-Host "Install one of the following to run the Local Settlement Hub:"
    Write-Host ""
    Write-Host "  Option A - uv (recommended; handles Python 3.11+ and aiohttp automatically):"
    Write-Host "    winget install --id=astral-sh.uv -e"
    Write-Host "    (or: irm https://astral.sh/uv/install.ps1 | iex)"
    Write-Host ""
    Write-Host "  Option B - Python 3.11+ with local .venv:"
    Write-Host "    python -m venv .venv"
    Write-Host '    .\.venv\Scripts\python.exe -m pip install "aiohttp>=3.10,<4"'
    Write-Host ""
}

$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$RepoRoot = Split-Path -Parent $ScriptDir
$HubScript = Join-Path $ScriptDir "settlement_hub.py"

if (-not (Test-Path -LiteralPath $HubScript -PathType Leaf)) {
    throw "Expected hub server script not found: $HubScript"
}

if ([string]::IsNullOrWhiteSpace($Workspace)) {
    $ResolvedWorkspace = Split-Path -Parent $RepoRoot
} else {
    $ResolvedWorkspace = [System.IO.Path]::GetFullPath($Workspace.Trim())
}

if (-not $DryRun -and -not (Test-Path -LiteralPath $ResolvedWorkspace -PathType Container)) {
    throw "Workspace directory does not exist: $ResolvedWorkspace"
}

$ExpectedDataDir = Resolve-ExpectedDataDir -ExplicitDataDir $DataDir
$OwnerTokenPath = Join-Path $ExpectedDataDir "owner.token"
$SpectatorTokenPath = Join-Path $ExpectedDataDir "spectator.token"

$HostExplicit = $PSBoundParameters.ContainsKey("HostAddress")
$EffectiveHost = $HostAddress.Trim()
if ([string]::IsNullOrWhiteSpace($EffectiveHost)) {
    $EffectiveHost = "127.0.0.1"
}

$HubArgs = New-Object System.Collections.Generic.List[string]
[void]$HubArgs.Add($HubScript)
[void]$HubArgs.Add("--workspace")
[void]$HubArgs.Add($ResolvedWorkspace)

if ($Lan -and -not $HostExplicit) {
    [void]$HubArgs.Add("--lan")
    $DisplayBindHost = "0.0.0.0"
    $DisplayBrowseHost = "127.0.0.1"
} else {
    [void]$HubArgs.Add("--host")
    [void]$HubArgs.Add($EffectiveHost)
    if ($Lan) {
        [void]$HubArgs.Add("--lan")
    }
    $DisplayBindHost = $EffectiveHost
    if ($EffectiveHost -eq "0.0.0.0" -or $EffectiveHost -eq "::") {
        $DisplayBrowseHost = "127.0.0.1"
    } else {
        $DisplayBrowseHost = $EffectiveHost
    }
}

[void]$HubArgs.Add("--port")
[void]$HubArgs.Add($Port.ToString())

if (-not $NoBrowser) {
    [void]$HubArgs.Add("--open")
}
if ($Spectators) {
    [void]$HubArgs.Add("--spectators")
}
if ($Push) {
    [void]$HubArgs.Add("--push")
}
if (-not [string]::IsNullOrWhiteSpace($DataDir)) {
    [void]$HubArgs.Add("--data-dir")
    [void]$HubArgs.Add($ExpectedDataDir)
}

$Runner = Resolve-HubRunner -RepoRoot $RepoRoot

$DisplayBindUrlHost = Format-HostForUrl -HostName $DisplayBindHost
$DisplayBrowseUrlHost = Format-HostForUrl -HostName $DisplayBrowseHost

Write-Host "=== Living Settlement Hub (Windows Launcher) ==="
Write-Host "Repo root        : $RepoRoot"
Write-Host "Workspace        : $ResolvedWorkspace"
Write-Host "Bind address     : http://${DisplayBindUrlHost}:${Port}/ (browse: http://${DisplayBrowseUrlHost}:${Port}/)"
Write-Host "Security mode    : Lan=$($Lan.IsPresent) Spectators=$($Spectators.IsPresent) Push=$($Push.IsPresent)"
Write-Host "Owner token path : $OwnerTokenPath (never printed by launcher)"
if ($Spectators) {
    Write-Host "Spectator token  : $SpectatorTokenPath (never printed by launcher)"
}

if ($null -eq $Runner) {
    if ($DryRun) {
        $PlannedArgs = @("run", "--no-project") + $HubArgs.ToArray()
        Write-Host "Runner           : NOT FOUND (showing planned uv command)"
        Write-Host ("Command          : " + (Format-CommandLine -Executable "uv" -Arguments $PlannedArgs))
        Write-InstallInstructions
        exit 0
    }
    Write-InstallInstructions
    exit 1
}

$AllArgs = @($Runner.PrefixArgs) + $HubArgs.ToArray()
$CmdPreview = Format-CommandLine -Executable $Runner.Executable -Arguments $AllArgs
Write-Host "Runner           : $($Runner.Label)"
Write-Host "Command          : $CmdPreview"

if ($DryRun) {
    Write-Host "DryRun enabled: server not started."
    exit 0
}

Write-Host ""
Write-Host "Starting Local Settlement Hub... Press Ctrl+C to stop."
try {
    $ErrorActionPreference = "Continue"
    & $Runner.Executable @AllArgs
} finally {
    $ErrorActionPreference = "Stop"
}
$exitCode = 0
if ($null -ne $LASTEXITCODE) {
    $exitCode = [int]$LASTEXITCODE
}
exit $exitCode
