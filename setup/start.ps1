# Запуск программ набора. Вызывается из Start_*.bat, Train_Voice.bat и Voice_Settings.bat.

[CmdletBinding()]
param(
    [Parameter(Mandatory)]
    [ValidateSet('Stream', 'FaceSwap', 'Voice', 'VoiceSettings', 'Train', 'LLM')]
    [string]$Mode
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

. (Join-Path $PSScriptRoot 'lib\common.ps1')
. (Join-Path $PSScriptRoot 'lib\voice.ps1')
. (Join-Path $PSScriptRoot 'lib\llm.ps1')
. (Join-Path $PSScriptRoot 'lib\guide.ps1')

# --- Общее -------------------------------------------------------------------

function Invoke-Logged {
    # Запускает программу с окном, показывает её сообщения и пишет их в журнал.
    param([string]$File, [string[]]$Arguments, [string]$WorkDir, [string]$LogName, [string]$Hide = '')
    New-Folder $script:P.Logs
    $log = Join-Path $script:P.Logs ('{0}-{1:yyyy-MM-dd_HH-mm-ss}.log' -f $LogName, (Get-Date))
    $writer = New-Object IO.StreamWriter($log, $false, (New-Object Text.UTF8Encoding($false)))
    $writer.AutoFlush = $true
    $env:PYTHONUNBUFFERED = '1'
    $started = Get-Date
    $seen = @{ Traceback = $false }
    $previous = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    Push-Location -LiteralPath $WorkDir
    try {
        & $File @Arguments 2>&1 | ForEach-Object {
            $line = "$_"
            if (-not ($Hide -and $line -match $Hide)) {
                $writer.WriteLine($line)
                if ($line -match '^Traceback') { $seen.Traceback = $true }
                Write-Host "  $line" -ForegroundColor DarkGray
            }
        }
        $code = $LASTEXITCODE
    }
    finally {
        Pop-Location
        $ErrorActionPreference = $previous
        $writer.Dispose()
    }
    $seconds = ((Get-Date) - $started).TotalSeconds
    # Обычное закрытие окна тоже может вернуть не ноль. Сбоем считаем быстрый выход или ошибку Python в конце.
    # Выход за несколько секунд без окна тоже сбой, даже если код нулевой.
    $failed = (($code -ne 0) -and ($seen.Traceback -or $seconds -lt 60)) -or ($seconds -lt 8)
    return [pscustomobject]@{ Code = $code; Log = $log; Failed = $failed }
}

function Assert-Installed {
    param([string]$Python, [string]$KeyFile)
    if (-not (Test-Path -LiteralPath $Python) -or -not (Test-Path -LiteralPath $KeyFile)) {
        Stop-Install -Code '9-1' -Message 'Эта программа ещё не установлена.' -Fix @('Запустите 1_Install.bat и пройдите все шаги мастера.')
    }
}

function Assert-Ffmpeg {
    # Без ffmpeg обе программы молча закрываются или ломаются посреди работы.
    Add-FfmpegToPath
    if (-not (Find-Ffmpeg)) {
        Stop-Install -Code '9-1' -Message 'Не найдена программа FFmpeg, без неё ничего не заработает.' -Fix @('Запустите 1_Install.bat -> "Проверить и починить всё": мастер поставит её сам.')
    }
}

function Find-AppWindow {
    # Есть ли на экране окно с таким заголовком.
    param([string]$TitlePattern)
    return (@(Get-Process -ErrorAction SilentlyContinue | Where-Object { $_.MainWindowTitle -match $TitlePattern }).Count -gt 0)
}

function Wait-AppWindow {
    param([string]$TitlePattern, [int]$Seconds)
    for ($i = 0; $i -lt $Seconds; $i++) {
        if (Find-AppWindow $TitlePattern) { return $true }
        if ($i % 10 -eq 0) { Write-Host '.' -NoNewline -ForegroundColor DarkGray }
        Start-Sleep -Seconds 1
    }
    return $false
}

$script:VoiceWindow = '^RVC - GUI$'
$script:FaceWindow = '^Deep-Live-Cam'

# --- Замена лица -------------------------------------------------------------

function Invoke-ModeFaceSwap {
    Assert-Installed -Python $script:P.PyDlc -KeyFile (Join-Path $script:P.Dlc 'run.py')
    Set-PythonEnv
    Assert-Ffmpeg
    Set-FaceSwapSettings
    Write-Title 'Замена лица'
    Show-FaceGuide
    Write-Host ''
    Write-Note 'Это чёрное окно НЕ закрывайте: вместе с ним закроется и программа. Можно свернуть.'
    Write-Info 'Запускаю программу, окно появится через 10-60 секунд...'
    $run = Invoke-Logged -File $script:P.PyDlc -WorkDir $script:P.Dlc -LogName 'faceswap' -Arguments @(
        'run.py', '--execution-provider', 'cuda', '--nsfw-filter', '--lang', 'ru'
    )
    if ($run.Failed) {
        Stop-Install -Code '9-2' -Message 'Программа замены лица закрылась с ошибкой.' -Fix @(
            'Запустите ещё раз.',
            'Запустите 2_Check.bat: он покажет, что сломалось.',
            "Не помогло? Запустите 3_Collect_Logs.bat и пришлите нам архив. Журнал: $($run.Log)"
        )
    }
}

# --- Голос -------------------------------------------------------------------

function Initialize-Voice {
    # Проверяет настройки перед запуском. $true = можно запускать.
    $check = Test-VoiceConfig
    $problems = @($check['problems'])
    if ($problems -contains 'config') { Set-VoiceConfig -Values @{ pth_path = ''; index_path = '' } -Fresh; $problems = @('input', 'output', 'pth') }
    if ($problems -contains 'input' -or $problems -contains 'output') {
        Write-Note 'Микрофон или выход, которые вы выбирали раньше, сейчас не найдены. Выберем заново.'
        Select-AudioDevice
    }

    $models = @(Get-VoiceModelList)
    $config = ConvertTo-Table $check['config']
    $current = ''
    if ($config.ContainsKey('pth_path')) { $current = [string]$config['pth_path'] }
    $needSelect = ($problems -contains 'pth') -or ($problems -contains 'ascii') -or ($problems -contains 'index')
    if (-not $needSelect -and $models.Count) {
        # После выбора появился новый обученный голос?
        $seen = [string](Get-Setting 'newestVoice' '')
        if ($models[0].FullName -ine $current -and $models[0].Name -ne $seen) {
            Write-Note "Появился новый голос: $($models[0].BaseName)"
            $needSelect = Read-YesNo 'Выбрать другой голос?'
        }
    }
    if ($models.Count) { Set-Setting 'newestVoice' $models[0].Name }
    if ($needSelect) { return (Select-VoiceModel) }
    return $true
}

function Invoke-ModeVoice {
    Assert-Installed -Python $script:P.PyRvc -KeyFile (Join-Path $script:P.Rvc 'realtime_gui.py')
    Set-PythonEnv
    Add-FfmpegToPath
    Write-Title 'Голос персонажа'
    if (-not (Initialize-Voice)) {
        $pick = Read-Menu -Question 'Что делаем?' -Options @('Обучить голос сейчас', 'Выйти') -Default 1
        if ($pick -eq 1) { Invoke-ModeTrain }
        return
    }
    Show-VoiceGuide
    Write-Host ''
    Write-Note 'Это чёрное окно НЕ закрывайте: вместе с ним закроется и программа. Можно свернуть.'
    Write-Info 'Запускаю программу, окно появится через 20-60 секунд...'
    # RVC по десять раз в секунду печатает служебные строки: их не показываем и не пишем.
    $run = Invoke-Logged -File $script:P.PyRvc -WorkDir $script:P.Rvc -LogName 'voice' -Arguments @('realtime_gui.py') -Hide 'SOLA|инференс|[Ii]nference time|Infer time|推理耗时'
    if ($run.Failed) {
        Stop-Install -Code '9-3' -Message 'Программа голоса закрылась с ошибкой.' -Fix @(
            'Закройте Discord, Zoom и другие программы, которые могут занимать микрофон.',
            'Запустите "Настройки голоса" и выберите микрофон заново.',
            "Не помогло? Запустите 3_Collect_Logs.bat и пришлите нам архив. Журнал: $($run.Log)"
        )
    }
}

function Invoke-ModeVoiceSettings {
    Assert-Installed -Python $script:P.PyRvc -KeyFile (Join-Path $script:P.Rvc 'realtime_gui.py')
    if (Find-AppWindow $script:VoiceWindow) {
        Write-Note 'Программа голоса сейчас открыта. Закройте окно "RVC - GUI": иначе она затрёт новые настройки.'
        Wait-Enter 'Когда закроете, нажмите Enter'
    }
    if (-not (Get-Setting 'voiceConfigCreated' $false)) {
        Set-VoiceConfig -Values @{ pth_path = ''; index_path = '' } -Fresh
        Set-Setting 'voiceConfigCreated' $true
    }
    while ($true) {
        Write-Title 'Настройки голоса'
        $pick = Read-Menu -Question 'Что меняем?' -Options @('Микрофон', 'Высота голоса', 'Голос персонажа', 'Готово, выйти') -Default 4
        if ($pick -eq 1) { Select-AudioDevice }
        if ($pick -eq 2) { Select-Pitch }
        if ($pick -eq 3) { $null = Select-VoiceModel }
        if ($pick -eq 4) { return }
    }
}

# --- Обучение голоса ---------------------------------------------------------

function Invoke-ModeTrain {
    Assert-Installed -Python $script:P.PyRvc -KeyFile (Join-Path $script:P.Rvc 'webui.py')
    Set-PythonEnv
    Assert-Ffmpeg
    New-Folder $script:P.Dataset
    Write-Title 'Обучение голоса'
    Write-Info 'Обучаем один раз. Потом голос готов, и его можно использовать сколько угодно.'

    while ($true) {
        $files = @(Get-ChildItem -LiteralPath $script:P.Dataset -Recurse -File -ErrorAction SilentlyContinue | Where-Object { $_.Extension -match '^\.(wav|mp3|m4a|flac|ogg|aac|wma)$' })
        $other = @(Get-ChildItem -LiteralPath $script:P.Dataset -File -ErrorAction SilentlyContinue | Where-Object { $_.Extension -notmatch '^\.(wav|mp3|m4a|flac|ogg|aac|wma)$' })
        if ($files.Count) { break }
        Show-DatasetGuide
        Start-Process -FilePath (Join-Path $env:SystemRoot 'explorer.exe') -ArgumentList "`"$($script:P.Dataset)`""
        $pick = Read-Menu -Question "Сейчас в папке $($script:P.Dataset) нет записей. Что делаем?" -Options @('Я положил записи, проверить ещё раз', 'Выйти, вернусь позже') -Default 1
        if ($pick -eq 2) { return }
    }
    $mb = [math]::Round((($files | Measure-Object -Property Length -Sum).Sum) / 1MB)
    Write-Ok "Нашёл записей: $($files.Count), всего $mb МБ"
    if ($other.Count) { Write-Note "В папке есть лишние файлы: $(($other | Select-Object -First 3 | ForEach-Object { $_.Name }) -join ', '). Лучше их убрать: обучение читает всё подряд." }

    # Чтобы обучению хватило видеопамяти.
    if (@(Get-LoadedModelList).Count) { Write-Info 'Выгружаю ИИ-чат из видеопамяти, чтобы обучению хватило места.'; Stop-OllamaModel }

    try { Set-Clipboard -Value $script:P.Dataset; $copied = $true } catch { $copied = $false }
    Show-TrainGuide -Copied $copied
    Wait-Enter 'Прочитали? Нажмите Enter, и откроется страница обучения'
    Write-Note 'Это чёрное окно НЕ закрывайте, пока идёт обучение. Здесь видно, как оно продвигается.'
    Write-Info "Страница сама откроется в браузере через 20-60 секунд. Если нет, откройте: http://127.0.0.1:$($script:Cfg.TrainPort)"
    $run = Invoke-Logged -File $script:P.PyRvc -WorkDir $script:P.Rvc -LogName 'train' -Arguments @('webui.py', '--pycmd', $script:P.PyRvc, '--port', "$($script:Cfg.TrainPort)")
    if ($run.Failed) {
        Stop-Install -Code '9-4' -Message 'Программа обучения закрылась с ошибкой.' -Fix @(
            'Закройте другие программы набора и запустите обучение ещё раз.',
            "Не помогло? Запустите 3_Collect_Logs.bat и пришлите нам архив. Журнал: $($run.Log)"
        )
    }
}

# --- ИИ-чат ------------------------------------------------------------------

function Invoke-ModeLlm {
    Write-Title 'ИИ-чат'
    if (-not (Find-Ollama)) { Stop-Install -Code '9-1' -Message 'Ollama ещё не установлена.' -Fix @('Запустите 1_Install.bat и пройдите все шаги мастера.') }
    Write-Info 'Запускаю Ollama...'
    if (-not (Start-OllamaServer)) {
        Stop-Install -Code '9-6' -Message 'Ollama не запускается.' -Fix @('Нажмите "Пуск", введите Ollama и откройте её.', 'Если не помогло, перезагрузите компьютер.')
    }
    Write-Ok 'Ollama работает'

    $cfg = $script:Cfg
    $models = @()
    foreach ($pair in @(@($cfg.LlmAliasStream, $cfg.LlmTagStream), @($cfg.LlmAliasMax, $cfg.LlmTagMax))) {
        if (Test-OllamaModel $pair[0]) { $models += $pair[0] }
        elseif (Test-OllamaModel "$($cfg.LlmRepo):$($pair[1])") { $models += "$($cfg.LlmRepo):$($pair[1])" }
    }
    if (-not $models.Count) { Stop-Install -Code '9-6' -Message 'Модель ИИ-чата ещё не скачана.' -Fix @('Запустите 1_Install.bat -> "Скачать другую модель ИИ-чата".') }

    Show-LlmGuide -Models $models
    $pick = Read-Menu -Question 'Где открыть чат?' -Options @('В окне программы Ollama (удобно, можно прикладывать картинки)', 'Прямо здесь, в этом чёрном окне') -Default 1
    if ($pick -eq 1) {
        $app = Find-OllamaApp
        if ($app) { Start-Process -FilePath $app; Write-Ok 'Окно Ollama открывается. Если его не видно, нажмите на значок ламы рядом с часами -> Open Ollama.'; return }
        Write-Note 'Окно Ollama не нашлось, открываю чат здесь.'
    }
    $model = $models[0]
    if ($models.Count -gt 1) { $model = $models[(Read-Menu -Question 'Какая модель?' -Options @('Обычная, подходит для стрима', 'Умнее, но только когда стрим не идёт') -Default 1) - 1] }
    Write-Info 'Пишите сообщение и нажимайте Enter. Чтобы выйти, напишите /bye и нажмите Enter.'
    & (Find-Ollama) run $model
}

# --- Стрим -------------------------------------------------------------------

function Open-BatWindow {
    param([string]$File)
    Start-Process -FilePath (Join-Path $script:P.Root $File) -WorkingDirectory $script:P.Root
}

function Open-Obs {
    $obs = Find-Obs
    if (-not $obs) { Stop-Install -Code '9-5' -Message 'OBS Studio не найдена.' -Fix @('Запустите 1_Install.bat -> "Проверить и починить всё".') }
    if (@(Get-Process -Name 'obs64' -ErrorAction SilentlyContinue).Count) { Write-Ok 'OBS уже открыта'; return }
    # OBS обязана запускаться из своей папки, иначе не находит свои файлы.
    Start-Process -FilePath $obs -WorkingDirectory (Split-Path -Parent $obs)
    Write-Ok 'OBS открывается'
}

function Invoke-ModeStream {
    Assert-Installed -Python $script:P.PyDlc -KeyFile (Join-Path $script:P.Dlc 'run.py')
    Write-Title 'Начинаем стрим' 'Green'

    # --- Видеопамять
    $loaded = @(Get-LoadedModelList)
    $heavy = @($loaded | Where-Object { $_ -match $script:Cfg.LlmTagMax -or $_ -like "$($script:Cfg.LlmAliasMax)*" })
    if ($heavy.Count) {
        Write-Note 'В видеопамяти сейчас большая модель ИИ-чата (q6_K). Вместе со стримом она не поместится, выгружаю.'
        Stop-OllamaModel
    }

    $default = -not [bool](Get-Setting 'firstStreamDone' $false)
    $first = Read-YesNo -Question 'Запускаете впервые? (Да = проведу по всем настройкам за ручку, 15-20 минут)' -Default $default
    $hasVoice = @(Get-VoiceModelList).Count -gt 0
    if (-not $hasVoice) {
        Write-Host ''
        Write-Note 'Голос персонажа ещё не обучен: зрители будут слышать ваш обычный голос.'
        if (-not (Read-YesNo 'Продолжить без замены голоса?')) {
            Write-Info 'Обучите голос: рабочий стол -> "ИИ-стрим" -> "5. Обучить голос". Потом возвращайтесь сюда.'
            return
        }
    }

    # --- 1. Голос
    if ($hasVoice) {
        Write-Title '1 из 3.  Голос'
        if (Find-AppWindow $script:VoiceWindow) { Write-Ok 'Программа голоса уже открыта' }
        else {
            Open-BatWindow 'Start_Voice.bat'
            Write-Info 'Открылось ещё одно чёрное окно. Если оно что-то спрашивает, ответьте в нём.'
            Write-Host '  Жду окно программы "RVC - GUI" ' -NoNewline
            if (Wait-AppWindow $script:VoiceWindow 180) { Write-Host ''; Write-Ok 'Окно голоса открылось' }
            else { Write-Host ''; Write-Note 'Окно пока не появилось. Посмотрите, что написано во втором чёрном окне.' }
        }
        if ($first) { Show-FirstVoice } else { Write-Info 'В окне "RVC - GUI" нажмите "Начать конвертацию аудио".' }
        Wait-Enter 'Голос включён? Нажмите Enter'
    }

    # --- 2. Лицо
    Write-Title '2 из 3.  Лицо'
    if (Find-AppWindow $script:FaceWindow) { Write-Ok 'Программа замены лица уже открыта' }
    else {
        Open-BatWindow 'Start_FaceSwap.bat'
        Write-Host '  Жду окно программы "Deep-Live-Cam" ' -NoNewline
        if (Wait-AppWindow $script:FaceWindow 180) { Write-Host ''; Write-Ok 'Окно замены лица открылось' }
        else { Write-Host ''; Write-Note 'Окно пока не появилось. Посмотрите, что написано в новом чёрном окне.' }
    }
    if ($first) { Show-FirstFace }
    else { Write-Info 'Выберите лицо ("Выберите лицо"), камеру и нажмите "В реальном времени". Должно появиться окно "Live Preview".' }
    Wait-Enter 'Видите своё новое лицо в окне "Live Preview"? Нажмите Enter'

    # --- 3. OBS
    Write-Title '3 из 3.  OBS'
    Open-Obs
    if ($first) { Show-FirstObs -HasVoice $hasVoice -AudioMode ([string](Get-Setting 'audioMode' 'cable')) }
    Write-Title 'Проверьте перед эфиром'
    Show-LiveChecklist
    Wait-Enter 'Всё проверили? Нажмите Enter'
    Set-Setting 'firstStreamDone' $true
    Write-Host ''
    Write-Host '  Готово! Нажимайте в OBS кнопку "Начать трансляцию". Хорошего стрима!' -ForegroundColor Green
    Write-Info 'Чтобы закончить: в OBS "Остановить трансляцию", потом закройте окна программ и чёрные окна.'
    Wait-Enter 'Это окно можно закрыть: нажмите Enter'
}

# --- Запуск ------------------------------------------------------------------

try {
    $root = Split-Path -Parent $PSScriptRoot
    # Файл могли запустить из скачанной папки, а набор установлен в другую.
    $installed = Get-InstalledRoot
    if ($installed -and $installed.TrimEnd('\') -ine $root.TrimEnd('\')) {
        $other = Join-Path $installed 'setup\start.ps1'
        if (Test-Path -LiteralPath $other) { & $other -Mode $Mode; exit $LASTEXITCODE }
    }
    Initialize-PathTable $root
    $titles = @{ Stream = 'ИИ-стрим'; FaceSwap = 'ИИ-стрим: лицо'; Voice = 'ИИ-стрим: голос'; VoiceSettings = 'ИИ-стрим: настройки голоса'; Train = 'ИИ-стрим: обучение голоса'; LLM = 'ИИ-стрим: чат' }
    Initialize-Console -Title $titles[$Mode] -KeepAwake
    Update-EnvPath
    switch ($Mode) {
        'Stream' { Invoke-ModeStream }
        'FaceSwap' { Invoke-ModeFaceSwap }
        'Voice' { Invoke-ModeVoice }
        'VoiceSettings' { Invoke-ModeVoiceSettings }
        'Train' { Invoke-ModeTrain }
        'LLM' { Invoke-ModeLlm }
    }
    exit 0
}
catch {
    Show-InstallError -ErrorRecord $_ -FallbackCode '9-0'
    Wait-Enter 'Нажмите Enter, чтобы закрыть окно'
    exit 0
}
