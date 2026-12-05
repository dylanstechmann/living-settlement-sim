<#
.SYNOPSIS
Registers or removes a per-user Windows Task Scheduler logon task for the
Local Settlement Hub (no administrator elevation required).

.DESCRIPTION
Creates a user-level AtLogOn Scheduled Task named "LivingSettlementHub" that
runs hub/start-hub.ps1 in a hidden PowerShell window with -NoBrowser so the
Local Settlement Hub is ready in the background whenever you sign in to
Windows. Defaults strictly to owner-only loopback (127.0.0.1:8700).

Personal hobby and learning project (AI-assisted development).
Compatible with Windows PowerShell 5.1 and PowerShell 7+.

.PARAMETER TaskName
Scheduled Task name (default: LivingSettlementHub).

.PARAMETER Workspace
Optional workspace directory forwarded to start-hub.ps1 -Workspace.

.PARAMETER Port
TCP port forwarded to start-hub.ps1 -Port (default: 8700).

.PARAMETER DataDir
Optional external hub data directory forwarded to start-hub.ps1 -DataDir.

.PARAMETER Uninstall
Remove the per-user Scheduled Task instead of registering it.

.PARAMETER DryRun
Print the exact ScheduledTask action, trigger, principal, and settings without
modifying Windows Task Scheduler.

.EXAMPLE
.\hub\install-task-scheduler.ps1 -DryRun

.EXAMPLE
.\hub\install-task-scheduler.ps1

.EXAMPLE
.\hub\install-task-scheduler.ps1 -Port 8750 -Workspace "D:\dev\projects"

.EXAMPLE
.\hub\install-task-scheduler.ps1 -Uninstall
#>

[CmdletBinding()]
param(
    [string]$TaskName = "LivingSettlementHub",

    [string]$Workspace = "",

    [ValidateRange(1, 65535)]
    [int]$Port = 8700,

    [string]$DataDir = "",

    [switch]$Uninstall,

    [switch]$DryRun
)

Set-StrictMode -Version Latest
$ErrorActionPreference = "Stop"

function Quote-PsArgument {
    param([string]$Value)
    if ($null -eq $Value) {
        return '""'
    }
    $escaped = ($Value -replace '(\\*)"', '$1$1\"') -replace '(\\+)$', '$1$1'
    return '"' + $escaped + '"'
}

function Resolve-CurrentUserId {
    try {
        $ident = [System.Security.Principal.WindowsIdentity]::GetCurrent()
        if ($null -ne $ident -and -not [string]::IsNullOrWhiteSpace($ident.Name)) {
            return $ident.Name
        }
    } catch {
        # Fallback to environment variables below when not on Windows.
    }
    if (-not [string]::IsNullOrWhiteSpace($env:USERDOMAIN) -and -not [string]::IsNullOrWhiteSpace($env:USERNAME)) {
        return ($env:USERDOMAIN + "\" + $env:USERNAME)
    }
    if (-not [string]::IsNullOrWhiteSpace($env:USERNAME)) {
        return $env:USERNAME
    }
    return "CURRENT_USER"
}

function Resolve-ExpectedTokenPath {
    param([string]$ExplicitDataDir)
    if (-not [string]::IsNullOrWhiteSpace($ExplicitDataDir)) {
        $dir = [System.IO.Path]::GetFullPath($ExplicitDataDir.Trim())
        return (Join-Path $dir "owner.token")
    }
    if (-not [string]::IsNullOrWhiteSpace($env:SETTLEMENT_HUB_DATA_DIR)) {
        $dir = [System.IO.Path]::GetFullPath($env:SETTLEMENT_HUB_DATA_DIR.Trim())
        return (Join-Path $dir "owner.token")
    }
    if (-not [string]::IsNullOrWhiteSpace($env:APPDATA)) {
        $dir = Join-Path $env:APPDATA "living-settlement-hub"
        return (Join-Path $dir "owner.token")
    }
    return "%APPDATA%\living-settlement-hub\owner.token"
}

$CleanTaskName = $TaskName.Trim()
if ([string]::IsNullOrWhiteSpace($CleanTaskName) -or $CleanTaskName -notmatch '^[A-Za-z0-9_.-]{1,64}$') {
    throw "Invalid TaskName '$TaskName'. Use 1-64 ASCII characters matching [A-Za-z0-9_.-]."
}

$ScriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$RepoRoot = Split-Path -Parent $ScriptDir
$StartHubScript = Join-Path $ScriptDir "start-hub.ps1"

if (-not $Uninstall -and -not (Test-Path -LiteralPath $StartHubScript -PathType Leaf)) {
    throw "Expected launcher script not found: $StartHubScript"
}

if ($Uninstall) {
    Write-Host "=== Living Settlement Hub Task Scheduler (Uninstall) ==="
    Write-Host "TaskName : $CleanTaskName"
    if ($DryRun) {
        Write-Host "DryRun   : Would run Unregister-ScheduledTask -TaskName $CleanTaskName -Confirm:`$false"
        exit 0
    }
    $existing = Get-ScheduledTask -TaskName $CleanTaskName -ErrorAction SilentlyContinue
    if ($null -eq $existing) {
        Write-Host "Task '$CleanTaskName' is not currently registered."
        exit 0
    }
    Unregister-ScheduledTask -TaskName $CleanTaskName -Confirm:$false
    Write-Host "Removed per-user Scheduled Task '$CleanTaskName'."
    exit 0
}

$ArgParts = New-Object System.Collections.Generic.List[string]
[void]$ArgParts.Add("-NoProfile")
[void]$ArgParts.Add("-WindowStyle")
[void]$ArgParts.Add("Hidden")
[void]$ArgParts.Add("-ExecutionPolicy")
[void]$ArgParts.Add("Bypass")
[void]$ArgParts.Add("-File")
[void]$ArgParts.Add((Quote-PsArgument -Value $StartHubScript))
[void]$ArgParts.Add("-NoBrowser")
[void]$ArgParts.Add("-Port")
[void]$ArgParts.Add($Port.ToString())

if (-not [string]::IsNullOrWhiteSpace($Workspace)) {
    $ResolvedWorkspace = [System.IO.Path]::GetFullPath($Workspace.Trim())
    [void]$ArgParts.Add("-Workspace")
    [void]$ArgParts.Add((Quote-PsArgument -Value $ResolvedWorkspace))
}

if (-not [string]::IsNullOrWhiteSpace($DataDir)) {
    $ResolvedDataDir = [System.IO.Path]::GetFullPath($DataDir.Trim())
    [void]$ArgParts.Add("-DataDir")
    [void]$ArgParts.Add((Quote-PsArgument -Value $ResolvedDataDir))
}

$ArgumentString = ($ArgParts.ToArray() -join " ")
$CurrentUser = Resolve-CurrentUserId
$ExpectedTokenPath = Resolve-ExpectedTokenPath -ExplicitDataDir $DataDir
$TaskDescription = "Starts the owner-only loopback Living Settlement Hub (127.0.0.1:$Port) at user logon."

Write-Host "=== Living Settlement Hub Task Scheduler (Per-User AtLogOn) ==="
Write-Host "TaskName         : $CleanTaskName"
Write-Host "User             : $CurrentUser (LogonType=Interactive, RunLevel=Limited, no admin required)"
Write-Host "Trigger          : AtLogOn"
Write-Host "Execute          : powershell.exe"
Write-Host "Arguments        : $ArgumentString"
Write-Host "WorkingDirectory : $RepoRoot"
Write-Host "Settings         : AllowStartIfOnBatteries, DontStopIfGoingOnBatteries, ExecutionTimeLimit=0, RestartCount=3, RestartInterval=1m, StartWhenAvailable"
Write-Host "Owner token path : $ExpectedTokenPath (never printed by installer)"

if ($DryRun) {
    Write-Host "DryRun enabled: Windows Task Scheduler was not modified."
    exit 0
}

$Action = New-ScheduledTaskAction `
    -Execute "powershell.exe" `
    -Argument $ArgumentString `
    -WorkingDirectory $RepoRoot

$Trigger = New-ScheduledTaskTrigger -AtLogOn -User $CurrentUser

$Principal = New-ScheduledTaskPrincipal `
    -UserId $CurrentUser `
    -LogonType Interactive `
    -RunLevel Limited

$Settings = New-ScheduledTaskSettingsSet `
    -AllowStartIfOnBatteries `
    -DontStopIfGoingOnBatteries `
    -ExecutionTimeLimit ([TimeSpan]::Zero) `
    -RestartCount 3 `
    -RestartInterval (New-TimeSpan -Minutes 1) `
    -StartWhenAvailable

Register-ScheduledTask `
    -TaskName $CleanTaskName `
    -Action $Action `
    -Trigger $Trigger `
    -Principal $Principal `
    -Settings $Settings `
    -Description $TaskDescription `
    -Force | Out-Null

Write-Host "Registered per-user Scheduled Task '$CleanTaskName'."
Write-Host "To remove later, run: .\hub\install-task-scheduler.ps1 -Uninstall"
exit 0
