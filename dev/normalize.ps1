# Приводит файлы к нужному виду: .ps1/.psd1 - UTF-8 с BOM и CRLF, .bat - чистый ASCII и CRLF.
# Запускать после правки любых скриптов: редакторы часто теряют BOM, и кириллица в PowerShell 5.1 ломается.
param([switch]$CheckOnly)
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $PSScriptRoot
$bad = 0
foreach ($file in Get-ChildItem -LiteralPath $root -Recurse -File | Where-Object { $_.Extension -in '.ps1', '.psd1', '.bat' }) {
    $bytes = [IO.File]::ReadAllBytes($file.FullName)
    $text = [Text.Encoding]::UTF8.GetString($bytes).TrimStart([char]0xFEFF)
    $text = $text -replace "`r`n", "`n" -replace "`n", "`r`n"
    $isBat = $file.Extension -eq '.bat'
    if ($isBat -and $text -match '[^\x00-\x7F]') { throw "Не ASCII в $($file.Name)" }
    $new = (New-Object Text.UTF8Encoding((-not $isBat))).GetPreamble() + (New-Object Text.UTF8Encoding($false)).GetBytes($text)
    if ([Convert]::ToBase64String($new) -ne [Convert]::ToBase64String($bytes)) {
        if ($CheckOnly) { $bad++; "НЕПРАВИЛЬНО: $($file.Name)" }
        else { [IO.File]::WriteAllBytes($file.FullName, [byte[]]$new); "исправлен: $($file.Name)" }
    }
}
# Скрипты для WSL обязаны быть с переводами строк LF.
foreach ($file in Get-ChildItem -LiteralPath (Join-Path $root 'setup\wsl') -File) {
    $text = [IO.File]::ReadAllText($file.FullName)
    if ($text.Contains("`r")) {
        if ($CheckOnly) { $bad++; "НЕПРАВИЛЬНО: $($file.Name)" }
        else { [IO.File]::WriteAllText($file.FullName, $text.Replace("`r", ''), (New-Object Text.UTF8Encoding($false))); "исправлен: $($file.Name)" }
    }
}
if ($CheckOnly) { "Файлов с неправильной кодировкой: $bad"; exit $bad }
