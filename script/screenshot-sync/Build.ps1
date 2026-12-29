param([switch]$Test)
$ErrorActionPreference = 'Stop'
Push-Location $PSScriptRoot
try {
    if ($Test) {
        dotnet build -c Release -p:TrayTests=true
        if ($LASTEXITCODE) { throw 'Test build failed' }
        & '.\bin\Release\net10.0-windows\ScreenshotSyncTests.exe'
        if ($LASTEXITCODE) { throw 'Tests failed' }
    }
    dotnet publish -c Release -o bin --no-self-contained
    if ($LASTEXITCODE) { throw 'Publish failed' }
} finally { Pop-Location }
