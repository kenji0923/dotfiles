[CmdletBinding(SupportsShouldProcess)]
param([switch]$Remove)
$ErrorActionPreference = 'Stop'
$exe = Join-Path $PSScriptRoot 'bin\SshTray.exe'
$link = Join-Path ([Environment]::GetFolderPath('Startup')) 'Dotfiles SSH Tray.lnk'
if ($Remove) {
    if ((Test-Path -LiteralPath $link) -and $PSCmdlet.ShouldProcess($link, 'Remove startup shortcut')) {
        Remove-Item -LiteralPath $link
    }
} elseif ($PSCmdlet.ShouldProcess($link, 'Register SSH Tray at logon')) {
    if (!(Test-Path -LiteralPath $exe)) { & "$PSScriptRoot\Build.ps1" }
    $shell = New-Object -ComObject WScript.Shell
    $shortcut = $shell.CreateShortcut($link)
    $shortcut.TargetPath = $exe
    $shortcut.Arguments = '"' + (Join-Path $PSScriptRoot 'tunnels.toml') + '"'
    $shortcut.WorkingDirectory = $PSScriptRoot
    $shortcut.Save()
}
