if (Get-Command Set-PSReadLineOption -ErrorAction SilentlyContinue) {
    Set-PSReadLineOption -EditMode Emacs
}
if (Test-Path -LiteralPath 'C:\local\root\bin\thisroot.ps1') {
    & 'C:\local\root\bin\thisroot.ps1'
}
