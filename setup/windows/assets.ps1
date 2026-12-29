function Install-Skk {
    $rev = '0a164e6b990c5eb5b59eb7d8789f08865dc2f644'
    $dir = "$env:USERPROFILE\.skk"
    $template = [IO.File]::ReadAllText("$repo\CorvusSKK\config.xml")
    $paths = ([xml]$template).SelectNodes('/skk/section[@name="dictionary"]/list/row')
    foreach ($row in $paths) {
        $file = [IO.Path]::GetFileName($row.path)
        if (Test-Path -LiteralPath "$dir\$file" -PathType Leaf) { continue }
        Write-Host "Download: $dir\$file"
        if (!$WhatIf) {
            New-Folder $dir
            Get-Download "https://raw.githubusercontent.com/skk-dev/dict/$rev/$file" "$dir\$file"
        }
    }
    $homeXml = [Security.SecurityElement]::Escape($env:USERPROFILE)
    $text = $template.Replace('%USERPROFILE%', $homeXml) -replace '\r?\n', "`r`n"
    Write-Config "$env:APPDATA\CorvusSKK\config.xml" $text -Bom
    Write-Host 'For new dictionaries, click Import in the CorvusSKK dictionary settings.'
}

function Install-Fonts {
    $dir = "$env:LOCALAPPDATA\Microsoft\Windows\Fonts"
    $key = 'HKCU:\Software\Microsoft\Windows NT\CurrentVersion\Fonts'
    $fonts = if (Test-Path -LiteralPath $key) { Get-ItemProperty -LiteralPath $key }
    $missing = @{}
    foreach ($style in 'Regular','Bold','Italic','BoldItalic') {
        $suffix = switch ($style) { 'Regular' { '' } 'BoldItalic' { ' Bold Italic' } default { " $style" } }
        $name = "PlemolJP Console NF$suffix (TrueType)"
        $font = $fonts.$name
        if ($font -and [IO.File]::Exists($font)) { continue }
        $file = "PlemolJPConsoleNF-$style.ttf"
        if (Test-Path "$env:WINDIR\Fonts\$file") { continue }
        $missing[$file] = $name
    }
    if (!$missing.Count) { Write-Host 'PlemolJP Console NF is installed'; return }
    Write-Host "Install PlemolJP Console NF: $($missing.Keys -join ', ')"
    if ($WhatIf) { return }
    $zip = "$local\PlemolJP_NF-$stamp.zip"
    $url = 'https://github.com/yuru7/PlemolJP/releases/download/v3.1.0/PlemolJP_NF_v3.1.0.zip'
    $hash = '015142b7ce4fb497ea6eb14567c435b69450eb5028fb7d29c032d1ffb3854abb'
    New-Folder $local
    New-Folder $dir
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    Get-Download $url $zip $hash
    try {
        $archive = [IO.Compression.ZipFile]::OpenRead($zip)
        if (!(Test-Path $key)) { New-Item -Path $key -Force | Out-Null }
        foreach ($file in $missing.Keys) {
            $path = "$dir\$file"
            $entry = $archive.GetEntry("PlemolJP_NF_v3.1.0/PlemolJPConsole_NF/$file")
            if (![IO.File]::Exists($path)) {
                [IO.Compression.ZipFileExtensions]::ExtractToFile($entry, $path)
            }
            New-ItemProperty -LiteralPath $key -Name $missing[$file] -Value $path -PropertyType String -Force | Out-Null
        }
    } finally {
        if ($archive) { $archive.Dispose() }
        [IO.File]::Delete($zip)
    }
    Write-Host 'Sign out and back in to load the new fonts.'
}
