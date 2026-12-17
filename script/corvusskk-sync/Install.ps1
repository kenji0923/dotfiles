param(
    [string]$SharedRoot,
    [string]$PythonExe,
    [switch]$NoSchedule,
    [switch]$CheckOnly
)
$ErrorActionPreference = 'Stop'
Write-Output 'CorvusSKK WordSync installer revision 3 (recovery revision 2)'
if (!$SharedRoot) {
    $savedConfig = Join-Path $env:LOCALAPPDATA 'CorvusSKKSync\config.json'
    if ((Split-Path -Leaf $PSScriptRoot) -eq 'sync-tools') {
        $SharedRoot = Split-Path -Parent $PSScriptRoot
    } elseif (Test-Path -LiteralPath $savedConfig) {
        $SharedRoot = (Get-Content -LiteralPath $savedConfig -Raw | ConvertFrom-Json).shared
    } else {
        $oneDriveRoot = if ($env:OneDriveConsumer) { $env:OneDriveConsumer } else { $env:OneDrive }
        if (!$oneDriveRoot) { throw 'Specify the shared dictionary folder with -SharedRoot.' }
        $SharedRoot = Join-Path $oneDriveRoot 'data\CorvusSKK'
    }
}
$SharedRoot = [IO.Path]::GetFullPath($SharedRoot).TrimEnd('\')
$localDirectory = Join-Path $env:APPDATA 'CorvusSKK'
$stateDirectory = Join-Path $env:LOCALAPPDATA 'CorvusSKKSync'
$managerExe = Join-Path $env:WINDIR 'System32\IME\IMCRVSKK\imcrvmgr.exe'
if (!$PythonExe) { $PythonExe = (Get-Command python.exe -ErrorAction Stop).Source }
$pythonwExe = Join-Path (Split-Path -Parent $pythonExe) 'pythonw.exe'
if (!$NoSchedule -and !(Test-Path -LiteralPath $pythonwExe -PathType Leaf)) { throw 'pythonw.exe is required for windowless scheduled synchronization.' }
# Pass a file path and a command, never Python source through native argument quoting.
& $pythonExe (Join-Path $PSScriptRoot 'corvus_sync.py') preflight
if ($LASTEXITCODE -ne 0) { throw 'Installation preflight failed; see the error above. No dictionary or task was changed.' }
# A PowerShell 7 parent can leave incompatible modules first in PSModulePath.
Import-Module (Join-Path $PSHOME 'Modules\Microsoft.PowerShell.Security\Microsoft.PowerShell.Security.psd1') -ErrorAction Stop
if (!(Test-Path -LiteralPath $SharedRoot -PathType Container)) { throw 'Shared folder does not exist.' }
if (!(Test-Path -LiteralPath $managerExe -PathType Leaf)) { throw 'CorvusSKK is not installed.' }
$configPath = Join-Path $stateDirectory 'config.json'
$existingConfig = $null
if (Test-Path -LiteralPath $configPath) {
    $existingConfig = Get-Content -LiteralPath $configPath -Raw | ConvertFrom-Json
    if ($existingConfig.shared -ne $SharedRoot -or $existingConfig.local -ne $localDirectory) {
        throw 'An existing installation uses different paths; no changes were made.'
    }
    if ((Get-Item -LiteralPath $localDirectory -Force).LinkType) {
        throw 'An existing installation unexpectedly points to a link; inspect it before retrying.'
    }
}
if ($CheckOnly) {
    Write-Output 'Preflight checks passed. No dictionary, manager process, or task was changed.'
    return
}
$backupDirectory = $null
$renamedOriginal = $null
$wasRunning = $false
$stopped = $false
$switched = $false
$previousTask = Get-ScheduledTask -TaskName 'CorvusSKK-WordSync' -ErrorAction SilentlyContinue
$taskWasEnabled = $previousTask -and $previousTask.State -ne 'Disabled'
if ($previousTask) {
    Disable-ScheduledTask -TaskName 'CorvusSKK-WordSync' | Out-Null
    for ($attempt = 0; $attempt -lt 60; $attempt++) {
        if ((Get-ScheduledTask -TaskName 'CorvusSKK-WordSync').State -ne 'Running') { break }
        Start-Sleep -Milliseconds 500
    }
    if ((Get-ScheduledTask -TaskName 'CorvusSKK-WordSync').State -eq 'Running') {
        if ($taskWasEnabled) { Enable-ScheduledTask -TaskName 'CorvusSKK-WordSync' | Out-Null }
        throw 'Synchronization is still running; retry after it finishes.'
    }
}
New-Item -ItemType Directory -Path $stateDirectory -Force | Out-Null
try {
    if ($existingConfig) {
        $stamp = [DateTime]::UtcNow.ToString('yyyyMMddTHHmmssZ') + '-' + [Guid]::NewGuid().ToString('N').Substring(0,8)
        $backupDirectory = Join-Path $stateDirectory ('backups\upgrade-' + $stamp)
        New-Item -ItemType Directory -Path $backupDirectory | Out-Null
        $currentProcesses = @(Get-Process imcrvmgr -ErrorAction SilentlyContinue)
        $wasRunning = $currentProcesses.Count -gt 0
        if ($wasRunning) {
            & $pythonExe (Join-Path $PSScriptRoot 'corvus_sync.py') manager R
            if ($LASTEXITCODE -ne 0) { throw 'Cannot flush the running dictionary manager.' }
            & $pythonExe (Join-Path $PSScriptRoot 'corvus_sync.py') manager X
            if ($LASTEXITCODE -ne 0) { throw 'Cannot gracefully stop the dictionary manager.' }
            $stopped = $true
            foreach ($process in $currentProcesses) {
                if (!$process.WaitForExit(10000)) { throw 'The dictionary manager did not exit.' }
            }
        }
        if (Get-Process imcrvmgr -ErrorAction SilentlyContinue) { throw 'The dictionary manager restarted; retry without typing.' }
        foreach ($name in @('userdict.txt','config.xml','init.lua')) {
            $path = Join-Path $localDirectory $name
            if (Test-Path -LiteralPath $path) { Copy-Item -LiteralPath $path -Destination $backupDirectory }
        }
        $runtimeBackup = Join-Path $backupDirectory 'runtime'
        New-Item -ItemType Directory -Path $runtimeBackup | Out-Null
        Get-ChildItem -LiteralPath $stateDirectory -File | Copy-Item -Destination $runtimeBackup
    }
    if (!$existingConfig) {
        $original = Get-Item -LiteralPath $localDirectory -Force
        if ($original.LinkType -and [IO.Path]::GetFullPath([string](@($original.Target)[0])).TrimEnd('\') -ne $SharedRoot) {
            throw 'CorvusSKK links to an unexpected target; no dictionary was changed.'
        }
        $stamp = [DateTime]::UtcNow.ToString('yyyyMMddTHHmmssZ') + '-' + [Guid]::NewGuid().ToString('N').Substring(0,8)
        $backupDirectory = Join-Path $stateDirectory ('backups\' + $stamp)
        New-Item -ItemType Directory -Path $backupDirectory | Out-Null
        Get-ChildItem -LiteralPath $SharedRoot -File |
            Where-Object { $_.Name -like 'userdict*' -or $_.Name -in @('config.xml','skkdict.txt') } |
            Copy-Item -Destination $backupDirectory
        $currentProcesses = @(Get-Process imcrvmgr -ErrorAction SilentlyContinue)
        $wasRunning = $currentProcesses.Count -gt 0
        if ($wasRunning) {
            # Native backup is synchronous; native exit also flushes pending learning.
            & $pythonExe (Join-Path $PSScriptRoot 'corvus_sync.py') manager R
            if ($LASTEXITCODE -ne 0) { throw 'Cannot flush the running dictionary manager.' }
            & $pythonExe (Join-Path $PSScriptRoot 'corvus_sync.py') manager X
            if ($LASTEXITCODE -ne 0) { throw 'Cannot gracefully stop the dictionary manager.' }
            $stopped = $true
            foreach ($process in $currentProcesses) {
                if (!$process.WaitForExit(10000)) { throw 'The dictionary manager did not exit.' }
            }
        }
        if (Get-Process imcrvmgr -ErrorAction SilentlyContinue) { throw 'The dictionary manager restarted; retry without typing.' }
        $currentUser = Join-Path $localDirectory 'userdict.txt'
        $seed = Join-Path $backupDirectory 'userdict.txt'
        if (Test-Path -LiteralPath $currentUser) {
            Copy-Item -LiteralPath $currentUser -Destination $seed -Force
        } elseif (!(Test-Path -LiteralPath $seed)) {
            # CorvusSKK creates its user dictionary on first use.
            [IO.File]::WriteAllText($seed, ";; okuri-ari entries.`r`n;; okuri-nasi entries.`r`n", [Text.Encoding]::Unicode)
        }
        $restored = Join-Path $backupDirectory 'recovered.txt'
        $recoveryJson = & $pythonExe (Join-Path $PSScriptRoot 'corvus_sync.py') recover $backupDirectory $restored
        if ($LASTEXITCODE -ne 0) { throw 'Recovery validation failed; original files remain in place.' }
        $recovery = ($recoveryJson -join [Environment]::NewLine) | ConvertFrom-Json
        Write-Output ('Recovered: {0} headwords, {1} candidates.' -f $recovery.headwords,$recovery.candidates)
        Write-Output ('Recovery report: ' + $recovery.report_file)
        if ($recovery.rejected_files.Count -gt 0) {
            Write-Warning ('読み取れない競合コピー {0} 件を退避し、正常な辞書から復旧しました。元ファイルと詳細は復旧レポートの場所に保存しています。' -f $recovery.rejected_files.Count)
            foreach ($rejected in $recovery.rejected_files) { Write-Output ('  Preserved: ' + $rejected.file) }
        }
        $staging = $localDirectory + '.staging-' + $stamp
        New-Item -ItemType Directory -Path $staging | Out-Null
        # Preserve custom local scripts and settings, if present, as ordinary files.
        Get-ChildItem -LiteralPath $localDirectory -File |
            Where-Object { $_.Name -notlike 'userdict*' } | Copy-Item -Destination $staging
        Copy-Item -LiteralPath $restored -Destination (Join-Path $staging 'userdict.txt')
        $sourceConfig = Join-Path $localDirectory 'config.xml'
        $stageConfig = Join-Path $staging 'config.xml'
        $document = [xml]::new()
        $document.PreserveWhitespace = $true
        $document.Load($stageConfig)
        $document.SelectSingleNode('/skk/section[@name="userdict"]/key[@name="backupdir"]').SetAttribute('value','%APPDATA%\CorvusSKK\backups')
        $document.SelectSingleNode('/skk/section[@name="userdict"]/key[@name="backupgen"]').SetAttribute('value','30')
        $document.Save($stageConfig)
        Set-Acl -LiteralPath $stageConfig -AclObject (Get-Acl -LiteralPath $sourceConfig)
        $base = Join-Path $localDirectory 'skkdict.txt'
        if (!(Test-Path -LiteralPath $base)) {
            $base = Join-Path $env:WINDIR 'IME\IMCRVSKK\skkdict.txt'
            Copy-Item -LiteralPath $base -Destination (Join-Path $staging 'skkdict.txt')
        }
        Copy-Item -LiteralPath $base -Destination (Join-Path $stateDirectory 'base-skkdict.txt')
        if (Get-Process imcrvmgr -ErrorAction SilentlyContinue) { throw 'The dictionary manager restarted; no directory switch was performed.' }
        # Both rename targets remain in the explicitly verified Roaming directory.
        $renamedOriginal = $localDirectory + '.before-sync-' + $stamp
        $parent = [IO.Path]::GetFullPath($env:APPDATA).TrimEnd('\')
        foreach ($candidate in @($localDirectory,$staging,$renamedOriginal)) {
            if ([IO.Path]::GetDirectoryName([IO.Path]::GetFullPath($candidate)) -ne $parent) { throw 'Unsafe directory target.' }
        }
        Rename-Item -LiteralPath $localDirectory -NewName ([IO.Path]::GetFileName($renamedOriginal))
        try {
            Rename-Item -LiteralPath $staging -NewName 'CorvusSKK'
            $switched = $true
        } catch {
            Rename-Item -LiteralPath $renamedOriginal -NewName 'CorvusSKK'
            $renamedOriginal = $null
            throw
        }
        $machineId = $env:COMPUTERNAME + '-' + [Guid]::NewGuid().ToString('N').Substring(0,12)
        $existingConfig = [pscustomobject]@{
            local = $localDirectory
            shared = $SharedRoot
            machine_id = $machineId
            python = $pythonExe
            backup = $backupDirectory
            previous_directory = $renamedOriginal
        }
    }
    $existingConfig.python = $pythonExe
    foreach ($name in @('corvus_sync.py','deletion_sync.py','SyncHook.lua','Sync.ps1','Sync.pyw')) {
        $from = Join-Path $PSScriptRoot $name
        $to = Join-Path $stateDirectory $name
        if ([IO.Path]::GetFullPath($from) -ne [IO.Path]::GetFullPath($to)) { Copy-Item -LiteralPath $from -Destination $to -Force }
    }
    $existingConfig | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath $configPath -Encoding UTF8
    & $pythonExe (Join-Path $stateDirectory 'corvus_sync.py') install-hook $configPath
    if ($LASTEXITCODE -ne 0) { throw 'Cannot install the word operation hook.' }
    & $pythonExe (Join-Path $stateDirectory 'corvus_sync.py') sync $configPath
    if ($LASTEXITCODE -ne 0) { throw 'Initial sync failed. The restored local dictionary and backups remain available.' }
    if (!$NoSchedule) {
        $action = New-ScheduledTaskAction -Execute $pythonwExe -Argument ('"' + (Join-Path $stateDirectory 'Sync.pyw') + '"') -WorkingDirectory $stateDirectory
        $repeat = New-ScheduledTaskTrigger -Once -At (Get-Date).AddMinutes(1) -RepetitionInterval (New-TimeSpan -Minutes 5)
        $logon = New-ScheduledTaskTrigger -AtLogOn -User ([Security.Principal.WindowsIdentity]::GetCurrent().Name)
        $principal = New-ScheduledTaskPrincipal -UserId ([Security.Principal.WindowsIdentity]::GetCurrent().Name) -LogonType Interactive -RunLevel Limited
        $settings = New-ScheduledTaskSettingsSet -MultipleInstances IgnoreNew -ExecutionTimeLimit (New-TimeSpan -Minutes 3) -StartWhenAvailable -AllowStartIfOnBatteries -DontStopIfGoingOnBatteries
        Register-ScheduledTask -TaskName 'CorvusSKK-WordSync' -Action $action -Trigger @($repeat,$logon) -Principal $principal -Settings $settings -Description '各マシンの単語と削除・再登録の差分を共有します。' -Force | Out-Null
    }
    Write-Output ('Installed. Local dictionary: ' + $localDirectory)
    Write-Output ('Recovery backup: ' + $existingConfig.backup)
    Write-Output ('Shared snapshot: ' + (Join-Path $SharedRoot ('machines\' + $existingConfig.machine_id + '\userdict.txt')))
} finally {
    if ($taskWasEnabled) { Enable-ScheduledTask -TaskName 'CorvusSKK-WordSync' | Out-Null }
    if ($stopped -and !(Get-Process imcrvmgr -ErrorAction SilentlyContinue)) {
        Start-Process -FilePath $managerExe -WindowStyle Hidden
    }
}
