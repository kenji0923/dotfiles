[CmdletBinding(SupportsShouldProcess)]
param([switch]$Remove)
$ErrorActionPreference = 'Stop'
$exe = Join-Path $PSScriptRoot 'bin\ScreenshotSync.exe'
$link = Join-Path ([Environment]::GetFolderPath('Startup')) 'Dotfiles Screenshot Sync.lnk'
if ($Remove) {
    if ((Test-Path -LiteralPath $link) -and $PSCmdlet.ShouldProcess($link, 'Remove startup shortcut')) {
        Remove-Item -LiteralPath $link
    }
} elseif ($PSCmdlet.ShouldProcess($link, 'Register Screenshot Sync at logon')) {
    if (!(Test-Path -LiteralPath $exe)) { & "$PSScriptRoot\Build.ps1" }
    $shell = New-Object -ComObject WScript.Shell
    $shortcut = $shell.CreateShortcut($link)
    $shortcut.TargetPath = $exe
    $shortcut.Arguments = '"' + (Join-Path $PSScriptRoot 'sync.toml') + '"'
    $shortcut.WorkingDirectory = $PSScriptRoot
    $shortcut.Save()
}
