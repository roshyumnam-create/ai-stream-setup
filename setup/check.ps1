# Проверка: всё ли установлено и работает. Запускается файлом 2_Check.bat и мастером в конце установки.
# Для мастера код выхода = число красных строк.

[CmdletBinding()]
param([switch]$FromInstaller)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

. (Join-Path $PSScriptRoot 'lib\common.ps1')
. (Join-Path $PSScriptRoot 'lib\voice.ps1')
. (Join-Path $PSScriptRoot 'lib\llm.ps1')
. (Join-Path $PSScriptRoot 'lib\wsl.ps1')
. (Join-Path $PSScriptRoot 'lib\body.ps1')

$script:Report = @()
$script:FailCount = 0
$script:WarnCount = 0

function Add-Result {
    # Kind: ok (зелёный), bad (красный), warn (жёлтый, не мешает работать).
    param([ValidateSet('ok', 'bad', 'warn')][string]$Kind, [string]$Text, [string]$Fix = '')
    switch ($Kind) {
        'ok' { Write-Ok $Text }
        'bad' { $script:FailCount++; Write-Bad $Text }
        'warn' { $script:WarnCount++; Write-Note $Text }
    }
    if ($Fix -and $Kind -ne 'ok') { Write-Host "         Что делать: $Fix" -ForegroundColor Gray }
    $script:Report += "[$Kind] $Text"
    if ($Fix -and $Kind -ne 'ok') { $script:Report += "       -> $Fix" }
}

function Invoke-PyJson {
    # Скрипт на Python печатает строку AIS_JSON:{...}. Возвращаем её таблицей.
    param([string]$Python, [string]$Script)
    Set-PythonEnv
    $run = Invoke-NativeText $Python @((Join-Path $script:P.Py $Script))
    $script:Report += @($run.Lines | ForEach-Object { "       | $_" })
    $line = @($run.Lines | Where-Object { $_ -like 'AIS_JSON:*' })
    if (-not $line.Count) { return @{ error = "скрипт не ответил: $($run.Text)" } }
    return (ConvertTo-Table ($line[-1].Substring(9) | ConvertFrom-Json))
}

function Test-Section {
    # Сбой одной проверки не должен ронять остальные.
    param([string]$Title, [scriptblock]$Body)
    Write-Host ''
    Write-Host "  $Title" -ForegroundColor Cyan
    $script:Report += "== $Title"
    try { & $Body }
    catch { Add-Result -Kind bad -Text "Проверка сломалась: $($_.Exception.Message)" -Fix 'Пришлите нам логи (3_Collect_Logs.bat).' }
}

function Test-TorchIn {
    param([string]$Name, [string]$Python, [string]$StepNo)
    if (-not (Test-Path -LiteralPath $Python)) {
        Add-Result -Kind bad -Text "${Name}: не установлено" -Fix "Запустите 1_Install.bat: мастер доделает шаг $StepNo."
        return
    }
    $t = Invoke-PyJson -Python $Python -Script 'check_torch.py'
    if ($t['error'] -and -not $t['cuda']) { Add-Result -Kind bad -Text "${Name}: torch не запускается. $($t['error'])" -Fix 'Запустите 1_Install.bat -> "Проверить и починить всё".'; return }
    if (-not $t['cuda']) { Add-Result -Kind bad -Text "${Name}: torch не видит видеокарту" -Fix 'Обновите драйвер NVIDIA (570 или новее) и перезагрузите компьютер.'; return }
    if ($t['capability'] -ne '12.0') { Add-Result -Kind bad -Text "${Name}: видеокарта $($t['name']) поколения $($t['capability']), а нужна RTX 50 (12.0)" -Fix 'Набор рассчитан на RTX 5090.'; return }
    if (-not $t['works']) { Add-Result -Kind bad -Text "${Name}: вычисление на видеокарте не удалось. $($t['error'])" -Fix 'Перезагрузите компьютер. Если не поможет, пришлите нам логи.'; return }
    Add-Result -Kind ok -Text "${Name}: torch $($t['version']) считает на $($t['name'])"
}

# --- Подготовка --------------------------------------------------------------

$root = Split-Path -Parent $PSScriptRoot
if (-not $FromInstaller) {
    # Проверку могли запустить из скачанной папки. Проверять надо ту, куда установлено.
    $installed = Get-InstalledRoot
    if ($installed -and $installed.TrimEnd('\') -ine $root.TrimEnd('\') -and (Test-Path -LiteralPath (Join-Path $installed 'setup\check.ps1'))) {
        & (Join-Path $installed 'setup\check.ps1')
        exit $LASTEXITCODE
    }
}
Initialize-PathTable $root
Initialize-Console -Title 'Проверка ИИ-стрима'
Update-EnvPath
New-Folder $script:P.Logs

Write-Title 'Проверка: всё ли работает'
Write-Info 'Зелёное [ ОК ] - хорошо.  Красное [НЕТ] - надо исправить.  Жёлтое [ ! ] - просто знайте.'

# --- Проверки ----------------------------------------------------------------

Test-Section 'Видеокарта' {
    $gpus = @(Get-GpuInfo)
    if (-not $gpus.Count) {
        Add-Result -Kind bad -Text 'Видеокарта NVIDIA или её драйвер не найдены' -Fix 'Установите драйвер с сайта nvidia.com и перезагрузите компьютер.'
        return
    }
    $gpu = $gpus[0]
    Add-Result -Kind ok -Text "$($gpu.Name), память $([math]::Round($gpu.MemoryMb / 1024)) ГБ, занято сейчас $([math]::Round($gpu.UsedMb / 1024, 1)) ГБ"
    if ($gpu.DriverMajor -ge $script:Cfg.MinDriver) { Add-Result -Kind ok -Text "Драйвер $($gpu.Driver)" }
    else { Add-Result -Kind bad -Text "Драйвер $($gpu.Driver) слишком старый" -Fix "Нужен $($script:Cfg.MinDriver) или новее: скачайте с сайта nvidia.com." }
}

Test-Section 'Программы' {
    if (Test-VcRedist) { Add-Result -Kind ok -Text 'Библиотеки Microsoft Visual C++' } else { Add-Result -Kind bad -Text 'Нет библиотек Microsoft Visual C++: без них не запустится ни лицо, ни голос' -Fix 'Запустите 1_Install.bat -> "Проверить и починить всё".' }
    if (Find-Python312) { Add-Result -Kind ok -Text 'Python 3.12' } else { Add-Result -Kind bad -Text 'Нет Python 3.12' -Fix 'Запустите 1_Install.bat -> "Проверить и починить всё".' }
    if (Find-Ffmpeg) { Add-Result -Kind ok -Text 'FFmpeg' } else { Add-Result -Kind bad -Text 'Нет FFmpeg' -Fix 'Запустите 1_Install.bat -> "Проверить и починить всё".' }
    if (Find-Obs) { Add-Result -Kind ok -Text 'OBS Studio' } else { Add-Result -Kind bad -Text 'Нет OBS Studio' -Fix 'Установите с сайта obsproject.com/ru' }
}

Test-Section 'Замена лица (Deep-Live-Cam)' {
    Test-TorchIn -Name 'Окружение лица' -Python $script:P.PyDlc -StepNo '4'
    if (Test-Path -LiteralPath $script:P.PyDlc) {
        Write-Dim 'Проверяю расчёт на видеокарте. В первый раз это может занять до 10 минут, не закрывайте окно...'
        $o = Invoke-PyJson -Python $script:P.PyDlc -Script 'check_onnx.py'
        if ($o['cuda'] -and $o['ran']) { Add-Result -Kind ok -Text "onnxruntime $($o['version']) считает на видеокарте ($($o['seconds']) с)" }
        elseif ([string]$o['error'] -match 'driver version is insufficient|no CUDA-capable') { Add-Result -Kind bad -Text 'onnxruntime не видит видеокарту' -Fix 'Обновите драйвер NVIDIA (570 или новее) и перезагрузите компьютер.' }
        elseif ($o['error']) { Add-Result -Kind bad -Text "onnxruntime: $($o['error'])" -Fix 'Перезагрузите компьютер. Если не поможет, пришлите нам логи.' }
        else { Add-Result -Kind bad -Text 'onnxruntime считает на процессоре, а не на видеокарте: картинка будет тормозить' -Fix 'Запустите 1_Install.bat -> "Проверить и починить всё". Не помогло - пришлите логи.' }
    }
    $bad = Test-ModelList (Get-DlcModelList)
    if ($bad.Count) { Add-Result -Kind bad -Text "Нет моделей: $($bad -join ', ')" -Fix 'Запустите 1_Install.bat -> "Проверить и починить всё": недостающее докачается.' }
    else { Add-Result -Kind ok -Text 'Модели лица на месте' }
    if (Test-NsfwFilterOn) { Add-Result -Kind ok -Text 'NSFW-фильтр включён' }
    else { Add-Result -Kind bad -Text 'NSFW-фильтр выключен' -Fix 'Запустите "Замена лица": фильтр включится сам.' }
}

Test-Section 'Замена голоса (RVC)' {
    Test-TorchIn -Name 'Окружение голоса' -Python $script:P.PyRvc -StepNo '5'
    $bad = Test-ModelList (Get-RvcModelList)
    if ($bad.Count) { Add-Result -Kind bad -Text "Нет моделей: $($bad -join ', ')" -Fix 'Запустите 1_Install.bat -> "Проверить и починить всё": недостающее докачается.' }
    else { Add-Result -Kind ok -Text 'Базовые модели голоса на месте' }

    if ([string](Get-Setting 'audioMode' '') -eq 'app') { Add-Result -Kind ok -Text 'Звук без VB-CABLE: OBS берёт голос прямо из программы' }
    elseif (Test-CableInstalled) { Add-Result -Kind ok -Text 'Виртуальный кабель: CABLE Input и CABLE Output видны' }
    else { Add-Result -Kind bad -Text 'Виртуальный кабель VB-CABLE не виден' -Fix 'Перезагрузите компьютер. Не помогло - 1_Install.bat -> "Виртуальный кабель заново".' }

    if (Test-Path -LiteralPath $script:P.PyRvc) {
        $voice = Test-VoiceConfig
        $problems = @($voice['problems'])
        if ($problems -contains 'config' -or $problems -contains 'input' -or $problems -contains 'output') {
            Add-Result -Kind bad -Text 'Микрофон или выход в настройках голоса не найдены' -Fix 'Подключите микрофон и запустите "Настройки голоса".'
        }
        else {
            $config = ConvertTo-Table $voice['config']
            Add-Result -Kind ok -Text "Микрофон: $($config['sg_input_device'])"
            Add-Result -Kind ok -Text "Выход голоса: $($config['sg_output_device'])"
        }
        if (-not @(Get-VoiceModelList).Count) { Add-Result -Kind warn -Text 'Голосовой модели ещё нет' -Fix 'Обучите её: рабочий стол -> "ИИ-стрим" -> "5. Обучить голос".' }
        elseif ($problems -contains 'pth' -or $problems -contains 'ascii' -or $problems -contains 'index') { Add-Result -Kind warn -Text 'Голос обучен, но ещё не выбран' -Fix 'Запустите "3. Голос": он выберется сам.' }
        else { Add-Result -Kind ok -Text 'Голосовая модель выбрана' }
    }
}

Test-Section 'ИИ-чат (Ollama)' {
    if (-not (Find-Ollama)) { Add-Result -Kind bad -Text 'Ollama не установлена' -Fix 'Запустите 1_Install.bat -> "Проверить и починить всё".'; return }
    Add-Result -Kind ok -Text 'Ollama установлена'
    if (-not (Start-OllamaServer -WaitSec 60)) { Add-Result -Kind bad -Text 'Ollama не запускается' -Fix 'Нажмите "Пуск", введите Ollama и откройте её. Затем повторите проверку.'; return }
    $tags = @(Get-Setting 'llmTags' @())
    if (-not $tags.Count) { Add-Result -Kind bad -Text 'Модель ИИ-чата не выбрана' -Fix 'Запустите 1_Install.bat: мастер доделает шаг 6.'; return }
    foreach ($tag in $tags) {
        if (Test-OllamaModel "$($script:Cfg.LlmRepo):$tag") { Add-Result -Kind ok -Text "Модель ИИ-чата $tag на месте" }
        else { Add-Result -Kind bad -Text "Нет модели ИИ-чата $tag" -Fix 'Запустите 1_Install.bat -> "Скачать другую модель ИИ-чата".' }
    }
}

if (Get-Setting 'bodyEnabled' $false) {
    Test-Section 'Замена тела' {
        $fix = 'Запустите 1_Install.bat -> "Проверить и починить всё" и на шаге 8 ответьте "Да".'
        if (-not (Test-WslReady)) { Add-Result -Kind bad -Text 'Компонент Windows "WSL2" не работает' -Fix $fix; return }
        if (Test-BodyBuilt) { Add-Result -Kind ok -Text 'Движок тела установлен' }
        else { Add-Result -Kind bad -Text 'Движок тела установлен не до конца' -Fix $fix; return }
        if ((Invoke-BodyShell '/usr/lib/wsl/lib/nvidia-smi -L').Code -eq 0) { Add-Result -Kind ok -Text 'Движок тела видит видеокарту' }
        else { Add-Result -Kind bad -Text 'Движок тела не видит видеокарту' -Fix 'Обновите драйвер NVIDIA с сайта nvidia.com и перезагрузите компьютер.' }
        if (Test-PyCode $script:P.PyDlc 'import websockets, pyvirtualcam, opennsfw2') { Add-Result -Kind ok -Text 'Мост замены тела и проверка содержимого на месте' }
        else { Add-Result -Kind bad -Text 'Мост замены тела не запускается' -Fix $fix }
        if (@(Get-CameraList) -contains 'OBS Virtual Camera') { Add-Result -Kind ok -Text 'Камера "OBS Virtual Camera" есть' }
        else { Add-Result -Kind bad -Text 'Нет камеры "OBS Virtual Camera"' -Fix 'Переустановите OBS с сайта obsproject.com/ru' }
        if ((Find-BodyCameraIndex) -ge 0) { Add-Result -Kind ok -Text "Ваша камера: $(Get-Setting 'bodyCameraName' '')" }
        else { Add-Result -Kind warn -Text 'Камера для замены тела сейчас не подключена' -Fix 'Подключите её или выберите другую: запустите "7. Замена тела".' }
    }
}

# --- Итог --------------------------------------------------------------------

$stamp = Get-Date -Format 'yyyy-MM-dd_HH-mm-ss'
$reportFile = Join-Path $script:P.Logs "check-$stamp.log"
Write-Utf8File -Path $reportFile -Text ((@("Проверка $stamp, набор $($script:Cfg.SetupVersion)") + $script:Report) -join "`r`n")

Write-Host ''
Write-Line
if ($script:FailCount -eq 0) {
    Write-Host '  ВСЁ РАБОТАЕТ' -ForegroundColor Green
    if ($script:WarnCount) { Write-Info "Жёлтых замечаний: $($script:WarnCount). Они не мешают." }
}
else {
    Write-Host "  НУЖНО ИСПРАВИТЬ: $($script:FailCount)" -ForegroundColor Red
    Write-Info 'Под каждой красной строкой написано, что делать.'
    Write-Info 'Не получается? Запустите 3_Collect_Logs.bat и пришлите нам архив с рабочего стола.'
}
Write-Line

if ($FromInstaller) { exit $script:FailCount }
Wait-Enter 'Нажмите Enter, чтобы закрыть окно'
exit 0
