# Пробная установка без видеокарты: выполняет настоящие шаги 4 и 5 мастера в отдельной папке.
# Запускается в GitHub Actions (workflow test-install) или вручную. Проверяет, что все пакеты
# ставятся вместе, модели скачиваются, а CUDA-часть onnxruntime загружается со всеми DLL.
param(
    [Parameter(Mandatory)][string]$Root,
    [Parameter(Mandatory)][string]$BasePython,
    [switch]$SkipModels
)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$repo = Split-Path -Parent $PSScriptRoot
foreach ($file in 'lib\common.ps1', 'lib\voice.ps1', 'lib\llm.ps1', 'steps\02-programs.ps1', 'steps\04-dlc.ps1', 'steps\05-rvc.ps1') { . (Join-Path $repo "setup\$file") }

Initialize-PathTable $Root
New-Folder @($Root, $script:P.Wheels)
Copy-Tree -From (Join-Path $repo 'setup') -To $script:P.Setup -Code 'T-1'
if (Test-Path -LiteralPath (Join-Path $repo 'wheels')) { Copy-Tree -From (Join-Path $repo 'wheels') -To $script:P.Wheels -Code 'T-1' }

# На тестовой машине Python лежит не там, где его ищет мастер.
$script:TestPython = $BasePython
function Find-Python312 { return $script:TestPython }

try {
    Install-DlcPackage
    Install-RvcPackage
    if (-not $SkipModels) {
        Install-DlcModel
        Install-RvcModel
        if (-not (Test-NsfwFilterOn)) { throw 'NSFW-фильтр не включился' }
    }
    Write-Sub 'Загружается ли CUDA-часть onnxruntime'
    Invoke-Native -File $script:P.PyDlc -Arguments @((Join-Path $repo 'dev\load_cuda_dll.py')) -Code 'T-2' -What 'CUDA-часть onnxruntime не загрузилась'
    Write-Sub 'Конфликты пакетов'
    Invoke-Native -File $script:P.PyDlc -Arguments @('-m', 'pip', 'check') -Code 'T-3' -What 'Конфликт пакетов Deep-Live-Cam'
    Invoke-Native -File $script:P.PyRvc -Arguments @('-m', 'pip', 'check') -Code 'T-3' -What 'Конфликт пакетов RVC'
    Write-Title 'ПРОБНАЯ УСТАНОВКА ПРОШЛА' 'Green'
    exit 0
}
catch {
    Show-InstallError -ErrorRecord $_
    exit 1
}
