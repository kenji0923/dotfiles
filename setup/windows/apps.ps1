function Invoke-PackageCommand($Exe, [string[]]$Arguments) {
    Write-Host "$Exe $Arguments"
    if ($WhatIf) { return }
    & $Exe @Arguments
    if ($LASTEXITCODE -ne 0) { throw "$Exe $Arguments exited with $LASTEXITCODE" }
}

function Initialize-Scoop {
    $scoop = "$scoopRoot\shims\scoop.cmd"
    if (!(Test-Path -LiteralPath $scoop)) {
        Write-Host "Install Scoop: $scoopRoot"
        if (!$WhatIf) {
            $rev = 'e983215f03f87e63e341337fe106fb5fc9c35bd1'
            $hash = '4d2e09ddc6deba5268dc8125f5234c16327cc3f39b104172e91fe3838ac9c639'
            $file = "$env:TEMP\install-scoop-$stamp.ps1"
            Get-Download "https://raw.githubusercontent.com/ScoopInstaller/Install/$rev/install.ps1" $file $hash
            try {
                Invoke-PackageCommand powershell.exe @('-NoProfile','-ExecutionPolicy','RemoteSigned','-File',$file,'-ScoopDir',$scoopRoot)
            } finally { [IO.File]::Delete($file) }
            if (!(Test-Path $scoop)) { throw 'Scoop installation failed' }
        }
    }
    if (!$WhatIf -and "$scoopRoot\shims" -notin ($env:PATH -split ';')) {
        $env:PATH = "$scoopRoot\shims;$env:PATH"
    }
}

function Install-ScoopApps {
    Initialize-Scoop
    $scoop = "$scoopRoot\shims\scoop.cmd"
    $addingExtras = $false
    $extras = @('autohotkey','vcxsrv','sumatrapdf')
    foreach ($name in @('git','pwsh','deno','neovim','tree-sitter') + $extras) {
        if (Test-Path "$scoopRoot\apps\$name\current") { continue }
        $exe = if ($name -eq 'neovim') { 'nvim.exe' } else { "$name.exe" }
        if ($name -notin $extras -and (Get-Command $exe -ErrorAction SilentlyContinue)) { continue }
        if ($name -in $extras -and !(Test-Path "$scoopRoot\buckets\extras") -and !$addingExtras) {
            Invoke-PackageCommand $scoop @('bucket','add','extras')
            $addingExtras = $true
        }
        Invoke-PackageCommand $scoop @('install',$name)
    }
}

function Install-Apps {
    $errors = @()
    try { Install-ScoopApps } catch { $errors += "$_" }
    $packages = @()
    if (!(Test-Path "$portable\.portable") -and !(Get-Command wt.exe -ErrorAction SilentlyContinue) -and
        !(Get-AppxPackage -Name Microsoft.WindowsTerminal)) {
        $packages += 'Microsoft.WindowsTerminal'
    }
    if (!(Test-Path "$env:WINDIR\IME\IMCRVSKK\config.xml")) {
        $packages += 'nathancorvussolis.corvusskk'
    }
    foreach ($id in $packages) {
        try {
            Invoke-PackageCommand winget.exe @('install','--id',$id,'--exact','--source','winget','--no-upgrade')
        } catch { $errors += "$_" }
    }
    if ($errors) { throw ($errors -join '; ') }
}

function New-StartupLink($Name, $Exe, $Arguments) {
    $path = "$startup\$Name.lnk"
    if (Test-Path -LiteralPath $path) { Write-Host "Keeping: $path"; return }
    Write-Host "Startup: $Name -> $Exe $Arguments"
    if ($WhatIf) { return }
    if (!(Test-Path -LiteralPath $Exe -PathType Leaf)) { throw "Missing: $Exe" }
    New-Folder $startup
    $shortcut = $shell.CreateShortcut($path)
    $shortcut.TargetPath = $Exe
    $shortcut.Arguments = $Arguments
    $shortcut.WorkingDirectory = Split-Path $Exe -Parent
    $shortcut.Save()
}

function Install-Startup($startup = [Environment]::GetFolderPath('Startup')) {
    if (!$startup) { throw 'Cannot locate the Startup folder' }
    $shell = New-Object -ComObject WScript.Shell
    $links = @(Get-ChildItem -LiteralPath $startup -Filter '*.lnk' | ForEach-Object {
        $shell.CreateShortcut($_.FullName)
    })
    $ahk = "$scoopRoot\apps\autohotkey\current\v2\AutoHotkey64.exe"
    if (![Environment]::Is64BitOperatingSystem) { $ahk = $ahk.Replace('64.exe','32.exe') }
    foreach ($name in 'MapShiftCtrlToCapsLock','remap_ime_for_vim','us_keyboard_on_japanese_layout') {
        $file = "$name.ahk"
        $scriptPath = "$repo\AutoHotkey\$file"
        if (![IO.File]::Exists($scriptPath)) { throw "Missing: $scriptPath" }
        $arguments = '"' + $scriptPath + '"'
        $matchesForScript = @($links | Where-Object {
            $_.TargetPath -like "*\$file" -or $_.Arguments.Trim('"') -like "*\$file"
        })
        if ((Test-Path -LiteralPath "$startup\$file") -or $matchesForScript.Count -gt 1) {
            Write-Warning "Inspect existing Startup entries for $file"
            continue
        }
        if (!$matchesForScript.Count) {
            New-StartupLink $name $ahk $arguments
            continue
        }
        $link = $matchesForScript[0]
        if ($link.TargetPath -eq $scriptPath -or
            ($link.TargetPath -eq $ahk -and $link.Arguments -eq $arguments)) {
            Write-Host "Already in Startup: $scriptPath"
            continue
        }
        if (!$Backup) {
            Write-Warning "Keeping $($link.FullName) (use -Backup to point to $scriptPath)"
            continue
        }
        # Keep the original shortcut name, including localized names. Do not
        # leave a second runnable .lnk in the Startup directory.
        $old = $link.FullName
        $backupPath = "$local\backups\$stamp\$([IO.Path]::GetFileName($old))"
        Write-Host "Back up: $old -> $backupPath"
        Write-Host "Startup: $old -> $ahk $arguments"
        if ($WhatIf) { continue }
        if (![IO.File]::Exists($ahk)) { throw "Missing: $ahk" }
        New-Folder (Split-Path $backupPath -Parent)
        [IO.File]::Copy($old, $backupPath)
        try {
            $link.TargetPath = $ahk
            $link.Arguments = $arguments
            $link.WorkingDirectory = Split-Path $scriptPath -Parent
            $link.Save()
        } catch {
            [IO.File]::Copy($backupPath, $old, $true)
            throw
        }
    }
    if ((Get-ChildItem -LiteralPath $startup -Filter '*.xlaunch') -or ($links | Where-Object {
        $_.TargetPath -match '\\(vcxsrv|xlaunch)\.exe$|\.xlaunch$'
    })) {
        Write-Host 'Keeping existing X server startup configuration'
    } else {
        # Keep X access control enabled. Do not open firewall ports.
        New-StartupLink 'VcXsrv' "$scoopRoot\apps\vcxsrv\current\vcxsrv.exe" ':0 -multiwindow -clipboard -wgl -listen tcp'
    }
}

function Get-SetupPython($Preferred, [switch]$Windowed) {
    foreach ($candidate in @($Preferred, "$scoopRoot\apps\python\current\python.exe",
        (Get-Command python.exe -ErrorAction SilentlyContinue).Source)) {
        if (!$candidate -or $candidate -like '*\WindowsApps\*' -or !(Test-Path -LiteralPath $candidate)) { continue }
        if ($Windowed -and !(Test-Path -LiteralPath (Join-Path (Split-Path $candidate) 'pythonw.exe'))) { continue }
        & $candidate -B -c 'import sys; sys.exit(sys.version_info < (3,10))'
        if (!$LASTEXITCODE) { return $candidate }
    }
    Initialize-Scoop
    Invoke-PackageCommand "$scoopRoot\shims\scoop.cmd" @('install','python') | Out-Host
    return "$scoopRoot\apps\python\current\python.exe"
}

function Install-Labbook {
    $root = "$env:USERPROFILE\labbook"
    $checkout = "$root\software\kslabbook-tools"
    $repository = 'kslabbook/kslabbook-tools'
    $command = "$scoopRoot\shims\kslb.cmd"
    foreach ($category in 'analysis','calculation','document','measurement','software') {
        $dir = "$root\$category"
        if (Test-Path -LiteralPath $dir -PathType Container) { continue }
        Write-Host "Create directory: $dir"
        if (!$WhatIf) { New-Folder $dir }
    }
    $existing = Get-Command kslb -ErrorAction SilentlyContinue
    if ($existing -and $existing.Source -ne $command) {
        Write-Warning "Keeping existing kslb: $($existing.Source)"
        return
    }
    Initialize-Scoop
    foreach ($name in 'git','gh') {
        if (!(Get-Command "$name.exe" -ErrorAction SilentlyContinue)) {
            Invoke-PackageCommand "$scoopRoot\shims\scoop.cmd" @('install',$name)
        }
    }
    $python = Get-SetupPython
    if (!$WhatIf) {
        gh.exe auth status --hostname github.com *> $null
        if ($LASTEXITCODE) { throw 'Run gh auth login on Windows, then rerun -Component Labbook.' }
    }
    if (!(Test-Path -LiteralPath $checkout)) {
        Invoke-PackageCommand gh.exe @('repo','clone',$repository,$checkout)
    } else {
        if (!(Test-Path -LiteralPath "$checkout\.git" -PathType Container)) {
            throw "Expected a standalone Git checkout: $checkout"
        }
        $origin = git.exe -C $checkout config --get remote.origin.url
        if ($LASTEXITCODE -or ($origin -replace '\.git$','') -notin @("https://github.com/$repository","git@github.com:$repository")) {
            throw "Unexpected kslabbook-tools checkout: $checkout"
        }
        $changes = git.exe --no-optional-locks -C $checkout status --porcelain
        if ($LASTEXITCODE) { throw "Cannot inspect $checkout" }
        if ($changes) {
            Write-Warning "Skipping update of modified checkout: $checkout"
        } else {
            Invoke-PackageCommand git.exe @('-C',$checkout,'-c','credential.https://github.com.helper=',
                '-c','credential.https://github.com.helper=!gh auth git-credential','pull','--ff-only','origin')
        }
    }
    if (!$WhatIf -and ![IO.File]::Exists("$checkout\kslb.py")) { throw "Missing: $checkout\kslb.py" }
    if ($python -eq "$scoopRoot\apps\python\current\python.exe") { $python = '%~dp0..\apps\python\current\python.exe' }
    $launcher = '@"{0}" "%USERPROFILE%\labbook\software\kslabbook-tools\kslb.py" %*' -f $python
    Write-Config $command ($launcher + [Environment]::NewLine)
}

function Install-WordSync {
    $runtime = "$env:LOCALAPPDATA\CorvusSKKSync"
    $config = "$runtime\config.json"
    $dir = "$env:APPDATA\CorvusSKK"
    $bundle = "$repo\script\corvusskk-sync"
    $saved = $null
    $share = $SharedRoot
    if (Test-Path -LiteralPath $config) {
        $saved = Get-Content -LiteralPath $config -Raw -Encoding UTF8 | ConvertFrom-Json
        if (!$share) { $share = $saved.shared }
        if ($share.TrimEnd('\') -ne $saved.shared -or $dir -ne $saved.local) {
            throw 'A different WordSync location is already configured.'
        }
    }
    if (!$share) {
        $cloud = if ($env:OneDriveConsumer) { $env:OneDriveConsumer } else { $env:OneDrive }
        if (!$cloud -or !(Test-Path -LiteralPath $cloud -PathType Container)) {
            Write-Warning 'Sign in to OneDrive, then rerun -Component WordSync.'
            return
        }
        $share = "$cloud\data\CorvusSKK"
    }
    if (![IO.Path]::IsPathRooted($share)) { throw 'Use an absolute -SharedRoot path.' }
    Write-Host "WordSync: $share"
    if (!(Test-Path -LiteralPath "$dir\config.xml") -and !($WhatIf -and 'Skk' -in $Component)) {
        Write-Warning 'Configure CorvusSKK, then rerun -Component WordSync.'
        return
    }
    if ($saved -and !(Test-Path -LiteralPath $share -PathType Container)) {
        throw 'Existing WordSync share is unavailable.'
    }
    $python = Get-SetupPython $saved.python -Windowed
    $files = 'SyncHook.lua','Sync.ps1','Sync.pyw','corvus_sync.py','deletion_sync.py'
    if ($saved -and $python -eq $saved.python -and
        (Test-Path "$dir\init.lua") -and
        ((Get-Content "$dir\init.lua" -TotalCount 1) -eq '-- CorvusSKK WordSync managed hook v2') -and
        (Get-ScheduledTask -TaskName CorvusSKK-WordSync -ErrorAction SilentlyContinue)) {
        $changed = $files | Where-Object {
            !(Test-Path "$runtime\$_") -or
            ([IO.File]::ReadAllText("$runtime\$_").Replace("`r`n","`n").TrimEnd() -cne
             [IO.File]::ReadAllText("$bundle\$_").Replace("`r`n","`n").TrimEnd())
        }
        if (!$changed) { Write-Host 'Keeping installed WordSync and scheduled task'; return }
    }
    Write-Host 'Install WordSync and schedule at logon and every five minutes'
    if ($WhatIf) { return }
    if ((Get-Item -LiteralPath $dir -Force).LinkType) { throw 'Inspect linked CorvusSKK directory before migration.' }
    New-Folder $share
    Invoke-PackageCommand powershell.exe @('-NoProfile','-File',"$bundle\Install.ps1",'-SharedRoot',$share,'-PythonExe',$python)
}
