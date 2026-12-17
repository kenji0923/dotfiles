function Invoke-PackageCommand($Exe, [string[]]$Arguments) {
    Write-Host "$Exe $Arguments"
    if ($WhatIf) { return }
    & $Exe @Arguments
    if ($LASTEXITCODE -ne 0) { throw "$Exe $Arguments exited with $LASTEXITCODE" }
}

function Install-ScoopApps {
    $addingExtras = $false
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
    foreach ($name in 'git','pwsh','autohotkey','vcxsrv') {
        if (Test-Path "$scoopRoot\apps\$name\current") { continue }
        if ($name -in 'git','pwsh' -and (Get-Command "$name.exe" -ErrorAction SilentlyContinue)) { continue }
        if ($name -in 'autohotkey','vcxsrv' -and !(Test-Path "$scoopRoot\buckets\extras") -and !$addingExtras) {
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
        $copy = "$local\AutoHotkey\$file"
        if ((Test-Path "$startup\$file") -or ($links | Where-Object {
            $_.TargetPath -like "*\$file" -or $_.Arguments -like "*\$file*"
        })) {
            if ($links | Where-Object { $_.Arguments -eq ('"' + $copy + '"') }) {
                Write-Config $copy ([IO.File]::ReadAllText("$repo\AutoHotkey\$file")) -Bom
            }
            Write-Host "Already in Startup: $file"
            continue
        }
        $text = [IO.File]::ReadAllText("$repo\AutoHotkey\$file")
        Write-Config $copy $text -Bom
        New-StartupLink $name $ahk ('"' + $copy + '"')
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
