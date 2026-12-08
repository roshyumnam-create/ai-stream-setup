# Настройка голоса: выбор микрофона и голосовой модели, запись configs\config.json.
# Подключается после common.ps1.

function Invoke-VoiceTool {
    # Запускает setup\py\voice_setup.py и возвращает его ответ.
    param([Parameter(Mandatory)][string]$Command, [string[]]$Arguments = @(), [hashtable]$Names = @{})
    Set-PythonEnv
    New-Folder $script:P.State
    $out = Join-Path $script:P.State 'voice-out.json'
    Remove-Item -LiteralPath $out -Force -ErrorAction SilentlyContinue
    $all = @((Join-Path $script:P.Py 'voice_setup.py'), $Command, '--out', $out) + $Arguments
    if ($Names.Count) {
        # Имена устройств передаём через файл: кириллица в командной строке ненадёжна.
        $file = Join-Path $script:P.State 'voice-names.json'
        Write-Utf8File -Path $file -Text ($Names | ConvertTo-Json)
        $all += @('--names', $file)
    }
    $run = Invoke-NativeText $script:P.PyRvc $all
    if (-not (Test-Path -LiteralPath $out)) {
        Stop-Install -Code '7-3' -Message "Не удалось прочитать список звуковых устройств: $($run.Text)" -Fix @(
            'Перезагрузите компьютер и повторите.',
            'Если не помогло, пришлите нам логи (3_Collect_Logs.bat).'
        )
    }
    return (ConvertTo-Table ([IO.File]::ReadAllText($out) | ConvertFrom-Json))
}

function Get-VoiceConfigPath { return (Join-Path $script:P.Rvc 'configs\config.json') }

function Set-VoiceConfig {
    # Меняет в config.json только переданные значения, остальное сохраняет.
    param([Parameter(Mandatory)][hashtable]$Values, [switch]$Fresh)
    $file = Join-Path $script:P.State 'voice-values.json'
    Write-Utf8File -Path $file -Text ($Values | ConvertTo-Json)
    $arguments = @('--config', (Get-VoiceConfigPath), '--values', $file)
    if (-not $Fresh) { $arguments += '--keep' }
    $result = Invoke-VoiceTool -Command 'write' -Arguments $arguments
    if (-not $result['ok']) {
        Stop-Install -Code '7-3' -Message "Не удалось записать настройки голоса: $($result['error'])" -Fix @(
            'Закройте окно программы голоса (RVC - GUI), если оно открыто.', 'Повторите попытку.'
        )
    }
}

function Test-VoiceConfig { return (Invoke-VoiceTool -Command 'verify' -Arguments @('--config', (Get-VoiceConfigPath))) }

# --- Голосовые модели --------------------------------------------------------

function Get-VoiceModelList {
    $weights = Join-Path $script:P.Rvc 'assets\weights'
    if (-not (Test-Path -LiteralPath $weights)) { return @() }
    return @(Get-ChildItem -LiteralPath $weights -Filter '*.pth' -File | Sort-Object LastWriteTime -Descending)
}

function Find-VoiceIndex {
    # Файл .index для модели: сначала ищем по имени, потом берём единственный подходящий.
    param([Parameter(Mandatory)][string]$ModelName)
    $found = @()
    $indices = Join-Path $script:P.Rvc 'assets\indices'
    if (Test-Path -LiteralPath $indices) { $found += @(Get-ChildItem -LiteralPath $indices -Filter '*.index' -File) }
    $trainDir = Join-Path $script:P.Rvc "logs\$ModelName"
    if (Test-Path -LiteralPath $trainDir) { $found += @(Get-ChildItem -LiteralPath $trainDir -Filter 'added_*.index' -File) }
    $hit = @($found | Where-Object { $_.Name -like "*$ModelName*" -and $_.Name -notlike 'trained_*' } | Sort-Object LastWriteTime -Descending)
    if ($hit.Count) { return $hit[0].FullName }
    return $null
}

function Rename-ModelToAscii {
    # RVC не принимает кириллицу в пути. Переименовываем файл в voice1.pth, voice2.pth...
    param([Parameter(Mandatory)][IO.FileInfo]$File)
    if (Test-AsciiText $File.Name) { return $File }
    $n = 1
    while (Test-Path -LiteralPath (Join-Path $File.DirectoryName "voice$n$($File.Extension)")) { $n++ }
    $newName = "voice$n$($File.Extension)"
    Rename-Item -LiteralPath $File.FullName -NewName $newName
    Write-Note "Файл '$($File.Name)' переименован в '$newName': программа голоса не понимает русские буквы в именах."
    return (Get-Item -LiteralPath (Join-Path $File.DirectoryName $newName))
}

function Show-NoVoiceModelHelp {
    Write-Host ''
    Write-Note 'Голосовой модели пока нет. Это нормально: её обучают после установки.'
    Write-Host ''
    Write-Info 'Голосовая модель - это "слепок" голоса вашего персонажа. Как её получить:'
    Write-Numbered @(
        'Подготовьте 10-30 минут чистой записи голоса персонажа (без музыки, шума и других людей).',
        "Положите записи в папку $($script:P.Dataset)",
        'На рабочем столе откройте папку "ИИ-стрим" и запустите "Обучить голос".',
        'Дальше окно само подскажет каждый шаг. Обучение идёт примерно 30-90 минут.',
        'После обучения запустите "Голос": новая модель подхватится сама.'
    )
    Write-Host ''
    Write-Info 'Чей голос можно брать: сгенерированный или голос человека, который дал ПИСЬМЕННОЕ согласие.'
    Write-Info 'Подробно, с картинками: ИНСТРУКЦИЯ.html, раздел "Обучение голоса".'
    Write-Host ''
    Write-Info "Уже есть готовая модель? Положите файл .pth в $($script:P.Rvc)\assets\weights"
    Write-Info "и файл .index в $($script:P.Rvc)\assets\indices"
}

function Select-VoiceModel {
    # Возвращает $true, если модель выбрана и записана в настройки.
    param([switch]$Quiet)
    $models = @(Get-VoiceModelList)
    if (-not $models.Count) {
        if (-not $Quiet) { Show-NoVoiceModelHelp }
        return $false
    }
    $choice = 1
    if ($models.Count -gt 1) {
        $labels = @($models | ForEach-Object { '{0}   (создана {1:dd.MM.yyyy HH:mm})' -f $_.BaseName, $_.LastWriteTime })
        $choice = Read-Menu -Question 'Какой голос использовать?' -Options $labels
    }
    $model = Rename-ModelToAscii $models[$choice - 1]
    $index = Find-VoiceIndex $model.BaseName
    $values = @{ pth_path = $model.FullName }
    if ($index -and (Test-AsciiText $index)) {
        $values['index_path'] = $index
        $values['index_rate'] = 0.3
    }
    else {
        # Окно RVC требует, чтобы поле .index было заполнено, но при Index Rate = 0 файл не читает.
        $values['index_path'] = 'no-index'
        $values['index_rate'] = 0.0
    }
    Set-VoiceConfig $values
    Write-Ok "Голос: $($model.BaseName)"
    if ($values['index_rate'] -eq 0.0) {
        Write-Note 'Файла .index для этого голоса нет. Работать будет, но ползунок "Темп индекса" (Index Rate) не двигайте с нуля.'
    }
    return $true
}

# --- Микрофон и выход --------------------------------------------------------

function Show-MicLevel {
    # Слушает микрофон 4 секунды. $true = слышно.
    param([Parameter(Mandatory)][string]$Name)
    Write-Host ''
    Write-Info 'Сейчас проверю микрофон. После нажатия Enter говорите обычным голосом 4 секунды:'
    Write-Info '"Раз, два, три, проверка микрофона, раз, два, три".'
    Wait-Enter 'Нажмите Enter и сразу говорите'
    Write-Host '  ... слушаю ...' -ForegroundColor Cyan
    $result = Invoke-VoiceTool -Command 'level' -Names @{ device = $Name }
    if (-not $result['ok']) {
        Write-Bad "Микрофон не открылся: $($result['error'])"
        return $false
    }
    $db = [double]$result['peak_db']
    $filled = [int][math]::Max(0, [math]::Min(30, ($db + 60) / 2))
    Write-Host ('  Громкость: [' + ('#' * $filled) + ('.' * (30 - $filled)) + "]  $db дБ")
    if ($db -gt -45) {
        Write-Ok 'Микрофон вас слышит'
        if ($db -gt -1) { Write-Note 'Слишком громко, звук может хрипеть. Отодвиньте микрофон или убавьте его громкость в Windows.' }
        return $true
    }
    Write-Bad 'Почти ничего не слышно'
    return $false
}

function Show-MicHelp {
    Write-Info 'Что проверить:'
    Write-Numbered @(
        'Микрофон воткнут, и на нём не нажата кнопка "Mute" (выключить звук).',
        'Параметры Windows -> Конфиденциальность и защита -> Микрофон: включены "Доступ к микрофону" и, ниже, "Разрешить классическим приложениям доступ к микрофону".',
        'Параметры Windows -> Система -> Звук -> Ввод: громкость микрофона около 80-100.'
    )
}

function Select-AudioDevice {
    # Вопросы про микрофон и выход. Записывает результат в config.json и в state\progress.json.
    $list = Invoke-VoiceTool -Command 'list'
    if ($list.ContainsKey('error')) {
        Stop-Install -Code '7-1' -Message "Windows не отдаёт список звуковых устройств: $($list['error'])" -Fix @('Перезагрузите компьютер и повторите.')
    }
    # Виртуальный кабель и "стерео микшер" микрофонами не являются.
    $mics = @($list['inputs'] | Where-Object { $_ -notmatch '^CABLE |VB-Audio|VoiceMeeter|[Сс]терео микшер|Stereo Mix|Steam Streaming' } | Select-Object -Unique)
    if (-not $mics.Count) {
        Show-MicHelp
        Stop-Install -Code '7-1' -Message 'Не нашёл ни одного микрофона.' -Fix @(
            'Подключите микрофон или гарнитуру.',
            'Проверьте: Параметры Windows -> Система -> Звук -> Ввод. Микрофон должен быть в списке.',
            'Повторите шаг.'
        )
    }

    $mic = $null
    while ($null -eq $mic) {
        Write-Host ''
        Write-Info 'Выберите микрофон, в который вы говорите. Не знаете, какой? Обычно это название вашей гарнитуры или микрофона.'
        $options = @($mics) + @('Обновить список (я только что подключил микрофон)')
        $number = Read-Menu -Question 'Какой у вас микрофон?' -Options $options -Default 1
        if ($number -gt $mics.Count) {
            $list = Invoke-VoiceTool -Command 'list'
            $mics = @($list['inputs'] | Where-Object { $_ -notmatch '^CABLE |VB-Audio|VoiceMeeter|[Сс]терео микшер|Stereo Mix|Steam Streaming' } | Select-Object -Unique)
            continue
        }
        $candidate = $mics[$number - 1]
        if (Show-MicLevel $candidate) { $mic = $candidate; break }
        Show-MicHelp
        $next = Read-Menu -Question 'Что делаем?' -Options @('Попробовать ещё раз', 'Открыть настройки микрофона Windows и попробовать ещё раз', 'Оставить этот микрофон как есть') -Default 1
        if ($next -eq 2) { Open-ForUser 'ms-settings:privacy-microphone'; Wait-Enter 'Исправьте настройки и нажмите Enter' }
        if ($next -eq 3) { $mic = $candidate }
    }

    $mode = [string](Get-Setting 'audioMode' 'cable')
    $outputs = @($list['outputs'])
    if ($mode -eq 'cable') {
        $cable = @($outputs | Where-Object { $_ -like 'CABLE Input*' })
        if (-not $cable.Count) {
            Stop-Install -Code '7-2' -Message 'Виртуальный кабель (CABLE Input) не найден среди звуковых устройств.' -Fix @(
                'Перезагрузите компьютер: после установки кабеля это часто нужно.',
                'Снова запустите 1_Install.bat: мастер продолжит с этого места.',
                'Если не помогло, в меню мастера выберите "Виртуальный кабель заново".'
            )
        }
        $output = $cable[0]
        Write-Ok "Выход: $output (так голос попадёт в OBS)"
    }
    else {
        Write-Host ''
        Write-Info 'Вы выбрали вариант без виртуального кабеля: изменённый голос будет звучать у вас в наушниках,'
        Write-Info 'а OBS заберёт его прямо из программы. Выбирайте именно НАУШНИКИ: с колонками будет эхо.'
        $pick = Read-Menu -Question 'Где ваши наушники?' -Options $outputs -Default 1
        $output = $outputs[$pick - 1]
    }

    Write-Sub 'Подбираю настройки звука (несколько секунд)'
    $choice = Invoke-VoiceTool -Command 'choose' -Names @{ mic = $mic; output = $output }
    if (-not $choice['ok']) {
        Stop-Install -Code '7-3' -Message "Не удалось одновременно открыть микрофон и выход: $(@($choice['errors']) -join '; ')" -Fix @(
            'Закройте программы, которые могут занимать микрофон: Discord, Zoom, Skype, браузер, OBS.',
            'Повторите шаг.',
            'Если не помогло, перезагрузите компьютер.'
        )
    }
    Set-Setting 'mic' $mic
    Set-Setting 'voiceOutput' $output
    Set-VoiceConfig @{
        sg_hostapi       = $choice['sg_hostapi']
        sg_input_device  = $choice['sg_input_device']
        sg_output_device = $choice['sg_output_device']
        sr_type          = $choice['sr_type']
        sg_wasapi_exclusive = $false
    }
    Write-Ok "Микрофон: $mic"
    Write-Ok "Звуковая система: $($choice['sg_hostapi'])"
}

function Select-Pitch {
    Write-Host ''
    Write-Info 'Высота голоса (pitch): насколько поднять или опустить ваш голос.'
    Write-Info '   мужчина говорит за женского персонажа:  +12  (пробуйте от +8 до +12)'
    Write-Info '   женщина говорит за мужского персонажа:  -12  (пробуйте от -8 до -12)'
    Write-Info '   голос того же пола:                       0'
    Write-Info 'Потом это легко поменять прямо в окне программы, ползунком.'
    $pitch = Read-Number -Question 'Какую высоту поставить?' -Min -16 -Max 16 -Default 12
    Set-VoiceConfig @{ pitch = $pitch }
    Set-Setting 'pitch' $pitch
    Write-Ok "Высота голоса: $pitch"
}
