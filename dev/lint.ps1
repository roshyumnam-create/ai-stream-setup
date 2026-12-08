# Проверка всех скриптов: синтаксис (парсер) и PSScriptAnalyzer. Код выхода = число проблем.
param([string]$AnalyzerPath = 'PSScriptAnalyzer')
$ErrorActionPreference = 'Stop'
Import-Module $AnalyzerPath
$root = Split-Path -Parent $PSScriptRoot
$count = 0
foreach ($file in Get-ChildItem -LiteralPath $root -Recurse -Filter '*.ps1') {
    $errors = $null
    $null = [Management.Automation.Language.Parser]::ParseFile($file.FullName, [ref]$null, [ref]$errors)
    foreach ($e in $errors) { $count++; "ПАРСЕР $($file.Name):$($e.Extent.StartLineNumber) $($e.Message)" }
    foreach ($w in Invoke-ScriptAnalyzer -Path $file.FullName -Settings (Join-Path $PSScriptRoot 'PSScriptAnalyzerSettings.psd1')) {
        $count++
        "$($w.Severity) $($file.Name):$($w.Line) $($w.RuleName): $($w.Message)"
    }
}
"Проблем: $count"
exit $count
