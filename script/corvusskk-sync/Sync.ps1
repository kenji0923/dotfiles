$ErrorActionPreference = 'Stop'
$stateDirectory = $PSScriptRoot
$configPath = Join-Path $stateDirectory 'config.json'
$config = Get-Content -LiteralPath $configPath -Raw | ConvertFrom-Json
$mutex = [Threading.Mutex]::new($false, ('Local\CorvusSKK-WordSync-' + $config.machine_id))
$locked = $false
try {
    try { $locked = $mutex.WaitOne(0) } catch [Threading.AbandonedMutexException] { $locked = $true }
    if (!$locked) { exit 0 }
    $result = & $config.python (Join-Path $stateDirectory 'corvus_sync.py') sync $configPath 2>&1
    if ($LASTEXITCODE -ne 0) { throw ($result -join [Environment]::NewLine) }
    $status = [ordered]@{ time = [DateTime]::UtcNow.ToString('o'); ok = $true; result = ($result | ConvertFrom-Json) }
    $status | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath (Join-Path $stateDirectory 'status.json') -Encoding UTF8
} catch {
    $status = [ordered]@{ time = [DateTime]::UtcNow.ToString('o'); ok = $false; error = $_.Exception.Message }
    $status | ConvertTo-Json -Depth 5 | Set-Content -LiteralPath (Join-Path $stateDirectory 'status.json') -Encoding UTF8
    Write-Error $_
    exit 1
} finally {
    if ($locked) { $mutex.ReleaseMutex() }
    $mutex.Dispose()
}
