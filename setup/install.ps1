#requires -Version 5.1
<#
.SYNOPSIS
Set up a Windows workstation for WSL from a non-elevated PowerShell.
.EXAMPLE
.\setup\install.ps1 -WhatIf
.EXAMPLE
.\setup\install.ps1 -Backup
.EXAMPLE
.\setup\install.ps1 -Component Terminal,Agents
.DESCRIPTION
Install missing apps, download dictionaries and terminal fonts, and configure
the current user. Existing conflicting files are skipped unless -Backup is
specified. See setup/windows/README.html for prerequisites and manual steps.
#>
[CmdletBinding()]
param(
    [ValidateSet('Apps','Terminal','Fonts','Skk','WordSync','Agents','Startup')]
    [string[]] $Component = @('Apps','Fonts','Skk','WordSync','Terminal','Agents','Startup'),
    [Alias('DryRun')][switch] $WhatIf,
    [string] $SharedRoot,
    [switch] $Backup
)

$ErrorActionPreference = 'Stop'
if ($env:OS -ne 'Windows_NT') { throw 'Run this script in Windows PowerShell or pwsh on Windows.' }
$repo = Split-Path $PSScriptRoot -Parent
$scoopRoot = if ($env:SCOOP) { $env:SCOOP } else { "$env:USERPROFILE\scoop" }
$local = "$env:LOCALAPPDATA\dotfiles"
$stamp = Get-Date -Format 'yyyyMMdd-HHmmss-fff'
$terminal = "$env:LOCALAPPDATA\Packages\Microsoft.WindowsTerminal_8wekyb3d8bbwe\LocalState"
$portable = "$scoopRoot\apps\windows-terminal\current"
$ProgressPreference = 'SilentlyContinue'

function New-Folder($Path) {
    [void][IO.Directory]::CreateDirectory($Path)
}

function Get-Download($Url, $Destination, $Hash) {
    $temp = "$Destination.$([guid]::NewGuid()).part"
    try {
        [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
        Invoke-WebRequest -UseBasicParsing -Uri $Url -OutFile $temp
        if ($Hash -and (Get-FileHash -LiteralPath $temp -Algorithm SHA256).Hash -ne $Hash) {
            throw "SHA256 mismatch: $Url"
        }
        [IO.File]::Move($temp, $Destination)
    } finally {
        if ([IO.File]::Exists($temp)) { [IO.File]::Delete($temp) }
    }
}

# Replace the link itself, never its target. Backups stay beside the file.
function Write-Config($Path, $Text, [switch]$Bom, [switch]$Merge) {
    $item = Get-Item -LiteralPath $Path -Force -ErrorAction SilentlyContinue
    $backupPath = "$Path.$stamp.bak"
    if ($item) {
        if ($item.PSIsContainer) { throw "Expected a file: $Path" }
        if ([IO.File]::Exists($Path) -and [IO.File]::ReadAllText($Path).Replace("`r`n","`n") -ceq $Text.Replace("`r`n","`n")) {
            Write-Host "Up to date: $Path"
            return
        }
        if (!$Backup -and (!$Merge -or $item.LinkType)) {
            Write-Warning "Keeping $Path (use -Backup to replace)"
            return
        }
        Write-Host "Back up: $backupPath"
    }
    Write-Host "Write: $Path"
    if ($WhatIf) { return }
    New-Folder (Split-Path $Path -Parent)
    $temp = "$Path.$stamp.tmp"
    [IO.File]::WriteAllText($temp, $Text, [Text.UTF8Encoding]::new([bool]$Bom))
    try {
        if ($item) { [IO.File]::Move($Path, $backupPath) }
        try { [IO.File]::Move($temp, $Path) }
        catch {
            if ($item) { [IO.File]::Move($backupPath, $Path) }
            throw
        }
    } finally {
        if ([IO.File]::Exists($temp)) { [IO.File]::Delete($temp) }
    }
}

function Install-Terminal {
    $dir = $terminal
    if (!(Test-Path "$env:LOCALAPPDATA\Packages\Microsoft.WindowsTerminal_8wekyb3d8bbwe") -and
        (Test-Path "$portable\.portable")) { $dir = "$portable\settings" }
    $settings = Get-Content -Raw -Encoding UTF8 -LiteralPath "$repo\WindowsTerminal\settings.json" | ConvertFrom-Json
    $ubuntu = $settings.profiles.list | Where-Object name -eq Ubuntu
    $ubuntu.PSObject.Properties.Remove('source')
    $ubuntu | Add-Member -Force NoteProperty commandline 'wsl.exe -d Ubuntu --cd ~'
    $msys = "$scoopRoot\apps\msys2\current"
    $settings.profiles.list = @(foreach ($profile in $settings.profiles.list) {
        if ($profile.name -eq 'MSYS2 Bash') {
            if (!(Test-Path "$msys\msys2_shell.cmd")) { continue }
            $profile.commandline = '"' + $msys + '\msys2_shell.cmd" -defterm -here -no-start -msys'
            $profile.icon = "$msys\msys2.ico"
            $profile.startingDirectory = "$msys\home\%USERNAME%"
        }
        $profile
    })
    Write-Config "$dir\settings.json" (($settings | ConvertTo-Json -Depth 30) + "`r`n")
}

function Install-Agents {
    $path = "$env:USERPROFILE\.codex\AGENTS.md"
    $start = '<!-- dotfiles:windows begin -->'
    $end = '<!-- dotfiles:windows end -->'
    $body = (Get-Content -LiteralPath "$repo\CodingAgent\AGENTS.windows.md" -Raw -Encoding UTF8).Trim()
    $block = "$start`n$body`n$end"
    $text = ''
    if ([IO.File]::Exists($path)) { $text = [IO.File]::ReadAllText($path) }
    if ($text.Contains($start) -or $text.Contains($end)) {
        $first = $text.IndexOf($start)
        $last = $text.IndexOf($end)
        if ($first -lt 0 -or $last -lt $first -or $first -ne $text.LastIndexOf($start) -or $last -ne $text.LastIndexOf($end)) {
            throw "Invalid managed section: $path"
        }
        $text = $text.Substring(0,$first) + $block + $text.Substring($last + $end.Length)
    } else {
        if ($text) { $text += "`n`n" }
        $text += "$block`n"
    }
    Write-Config $path $text -Merge
}

. "$PSScriptRoot\windows\apps.ps1"
. "$PSScriptRoot\windows\assets.ps1"

if ($WhatIf) { Write-Host 'Preview only. No changes will be made.' }
$failed = @()
foreach ($part in 'Apps','Fonts','Skk','WordSync','Terminal','Agents','Startup') {
    if ($part -notin $Component) { continue }
    Write-Host "[$part]"
    try { & "Install-$part" }
    catch {
        Write-Warning "$part failed: $_"
        $failed += $part
    }
}
if ($failed) { throw "Failed: $($failed -join ', ')" }
