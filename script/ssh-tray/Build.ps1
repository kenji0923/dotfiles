[CmdletBinding()]
param([switch]$Test, [switch]$Framework)
$ErrorActionPreference = 'Stop'
Push-Location $PSScriptRoot
try {
    [void][IO.Directory]::CreateDirectory("$PSScriptRoot\bin")
    $compiler = "$env:WINDIR\Microsoft.NET\Framework64\v4.0.30319\csc.exe"
    $sources = @('Profile.cs','Tunnel.cs','Tray.cs','Desktop.cs')
    $classic = $false
    if (!$Framework -and (Get-Command dotnet -ErrorAction SilentlyContinue) -and
        (dotnet --list-sdks | Select-String '^10\.')) {
        dotnet publish SshTray.csproj -c Release --no-self-contained -o bin/stage
    } else {
        $classic = $true
        & $compiler /nologo /win32icon:SshTray.ico /win32manifest:app.manifest /target:winexe /optimize+ /out:bin\SshTray.next.exe @sources
    }
    if ($LASTEXITCODE) { throw 'Build failed. Close SSH Tray before rebuilding.' }
    if ($classic) { Copy-Item Framework.config bin\SshTray.exe.config }
    if ($Test -and !$classic) {
        dotnet publish SshTray.csproj -c Release -p:TrayTests=true --no-self-contained -o bin/check
        if ($LASTEXITCODE) { throw "Test build failed" }
        & .\bin\check\SshTrayTests.exe
        if ($LASTEXITCODE) { throw "Tests failed" }
    } elseif ($Test) {
        Copy-Item Framework.config bin\Tests.exe.config
        & $compiler /nologo /win32icon:SshTray.ico /win32manifest:app.manifest /target:exe /main:Tests /out:bin\Tests.exe @sources tests\Tests.cs
        if ($LASTEXITCODE) { throw 'Test build failed' }
        & .\bin\Tests.exe
        if ($LASTEXITCODE) { throw 'Tests failed' }
    }
    if (!$classic) {
        foreach ($extension in "dll","deps.json","runtimeconfig.json","pdb") {
            Copy-Item -LiteralPath "bin\stage\SshTray.$extension" -Destination bin -Force
        }
        Copy-Item bin\stage\SshTray.exe bin\SshTray.next.exe -Force
    }
    $running = Get-Process SshTray -ErrorAction SilentlyContinue | Where-Object { $_.Path -eq "$PSScriptRoot\bin\SshTray.exe" }
    if ($running -and !(Test-Path -LiteralPath ("bin\SshTray.old-{0}.exe" -f $running[0].Id))) {
        Rename-Item -LiteralPath bin\SshTray.exe -NewName ("SshTray.old-{0}.exe" -f $running[0].Id)
        Write-Warning "Exit and reopen SSH Tray to use the new build."
    }
    Move-Item -LiteralPath bin\SshTray.next.exe -Destination bin\SshTray.exe -Force
} finally { Pop-Location }
