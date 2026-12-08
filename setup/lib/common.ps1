# Общие функции: пути, вывод на экран, вопросы, ошибки, состояние, запуск программ.
# Файл подключается из install.ps1, check.ps1, start.ps1 и collect-logs.ps1.

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

# --- Версии и адреса ---------------------------------------------------------

$script:Cfg = @{
    SetupVersion  = '1.0'
    FolderName    = 'AIStream'
    RegKey        = 'HKCU:\Software\AIStream'
    MinDriver     = 570
    MinFreeGb     = 100
    DlcTag        = '2.8'
    DlcUrl        = 'https://github.com/hacksider/Deep-Live-Cam/archive/refs/tags/2.8.zip'
    RvcTag        = '2.3.260718'
    RvcUrl        = 'https://github.com/RVC-Project/Retrieval-based-Voice-Conversion-WebUI/archive/refs/tags/2.3.260718.zip'
    TorchIndex    = 'https://download.pytorch.org/whl/cu128'
    PypiIndex     = 'https://pypi.org/simple'
    TorchVersion  = '2.7.1+cu128'
    VisionVersion = '0.22.1+cu128'
    AudioVersion  = '2.7.1+cu128'
    OrtVersion    = '1.26.0'
    LlmRepo       = 'orcarouter/Qwen3.8-27B-Uncensored'
    LlmTagStream  = 'q4_K_M'
    LlmTagMax     = 'q6_K'
    LlmAliasStream = 'ai-stream'
    LlmAliasMax   = 'ai-max'
    CableUrl      = 'https://vb-audio.com/Cable/'
    CudaCacheMax  = '4294967296'
    TrainPort     = 7865
}

# --- Пути --------------------------------------------------------------------

$script:P = @{}

function Initialize-PathTable {
    param([Parameter(Mandatory)][string]$Root)
    $script:P = @{
        Root     = $Root
        Setup    = Join-Path $Root 'setup'
        Py       = Join-Path $Root 'setup\py'
        App      = Join-Path $Root 'app'
        Dlc      = Join-Path $Root 'app\Deep-Live-Cam'
        Rvc      = Join-Path $Root 'app\RVC'
        VenvDlc  = Join-Path $Root 'venv\dlc'
        VenvRvc  = Join-Path $Root 'venv\rvc'
        PyDlc    = Join-Path $Root 'venv\dlc\Scripts\python.exe'
        PyRvc    = Join-Path $Root 'venv\rvc\Scripts\python.exe'
        State    = Join-Path $Root 'state'
        Progress = Join-Path $Root 'state\progress.json'
        Logs     = Join-Path $Root 'logs'
        Tmp      = Join-Path $Root 'tmp'
        Wheels   = Join-Path $Root 'wheels'
        Faces    = Join-Path $Root 'faces'
        Dataset  = Join-Path $Root 'voice-dataset'
        Manual   = Join-Path $Root 'ИНСТРУКЦИЯ.html'
    }
}

function Get-InstalledRoot {
    # Папка, куда мастер поставил набор (записана в реестре пользователя).
    $item = Get-ItemProperty -Path $script:Cfg.RegKey -Name 'InstallRoot' -ErrorAction SilentlyContinue
    if ($null -eq $item) { return $null }
    $path = [string]$item.InstallRoot
    if ($path -and (Test-Path -LiteralPath $path)) { return $path }
    return $null
}

function Set-InstalledRoot {
    param([Parameter(Mandatory)][string]$Path)
    if (-not (Test-Path $script:Cfg.RegKey)) { $null = New-Item -Path $script:Cfg.RegKey -Force }
    Set-ItemProperty -Path $script:Cfg.RegKey -Name 'InstallRoot' -Value $Path
}

function New-Folder {
    param([Parameter(Mandatory)][string[]]$Path)
    foreach ($item in $Path) {
        if (-not (Test-Path -LiteralPath $item)) { $null = New-Item -ItemType Directory -Path $item -Force }
    }
}

function Test-AsciiText {
    param([string]$Text)
    return ($Text -match '^[\x20-\x7E]*$')
}

function Write-Utf8File {
    # UTF-8 без BOM: так файлы читают и Python, и Ollama.
    param([Parameter(Mandatory)][string]$Path, [Parameter(Mandatory)][AllowEmptyString()][string]$Text)
    [IO.File]::WriteAllText($Path, $Text, (New-Object Text.UTF8Encoding($false)))
}

# --- Вывод на экран ----------------------------------------------------------

function Write-Line { Write-Host ('=' * 78) -ForegroundColor DarkCyan }

function Write-Info { param([string]$Text = '') Write-Host "  $Text" }
function Write-Dim { param([string]$Text = '') Write-Host "  $Text" -ForegroundColor DarkGray }
function Write-Ok { param([string]$Text) Write-Host '  [ ОК ] ' -ForegroundColor Green -NoNewline; Write-Host $Text }
function Write-Note { param([string]$Text) Write-Host '  [ ! ]  ' -ForegroundColor Yellow -NoNewline; Write-Host $Text -ForegroundColor Yellow }
function Write-Bad { param([string]$Text) Write-Host '  [НЕТ]  ' -ForegroundColor Red -NoNewline; Write-Host $Text -ForegroundColor Red }

function Write-Sub {
    # Подшаг: что делается прямо сейчас.
    param([string]$Text)
    Write-Host ''
    Write-Host "  >> $Text" -ForegroundColor Cyan
}

function Write-Title {
    param([string]$Text, [string]$Color = 'White')
    Write-Host ''
    Write-Line
    Write-Host "  $Text" -ForegroundColor $Color
    Write-Line
}

function Write-StepIntro {
    # Шапка шага: сколько ждать, что будет, что увидит человек и что ему делать.
    param(
        [string]$Number, [int]$Total, [string]$Title, [string]$Time,
        [string[]]$What = @(), [string[]]$See = @(), [string[]]$Do = @()
    )
    Write-Title "ШАГ $Number ИЗ $Total.  $Title"
    Write-Host '  Сколько ждать:   ' -ForegroundColor Gray -NoNewline
    Write-Host $Time -ForegroundColor White
    if ($What.Count) {
        Write-Host '  Что сейчас будет:' -ForegroundColor Gray
        foreach ($t in $What) { Write-Host "     - $t" }
    }
    if ($See.Count) {
        Write-Host '  Что вы увидите:' -ForegroundColor Gray
        foreach ($t in $See) { Write-Host "     - $t" }
    }
    if ($Do.Count) {
        Write-Host '  Что делать вам:' -ForegroundColor Yellow
        foreach ($t in $Do) { Write-Host "     - $t" -ForegroundColor Yellow }
    }
    Write-Host ''
}

function Split-ForConsole {
    # Переносит длинный текст по словам, чтобы строки не рвались посреди слова.
    param([string]$Text, [int]$Indent)
    $width = 100
    try { $width = [math]::Min(110, $Host.UI.RawUI.WindowSize.Width) } catch { Write-Verbose "$_" }
    $max = [math]::Max(40, $width - $Indent - 2)
    $lines = @()
    $line = ''
    foreach ($word in $Text -split ' ') {
        if ($line -and ($line.Length + 1 + $word.Length) -gt $max) { $lines += $line; $line = $word }
        elseif ($line) { $line = "$line $word" }
        else { $line = $word }
    }
    $lines += $line
    return , $lines
}

function Write-Numbered {
    # Нумерованная инструкция для человека.
    param([string[]]$Lines)
    $i = 0
    foreach ($item in $Lines) {
        $i++
        $parts = Split-ForConsole -Text $item -Indent 7
        Write-Host ('   {0,2}. ' -f $i) -ForegroundColor Cyan -NoNewline
        Write-Host $parts[0]
        for ($k = 1; $k -lt $parts.Count; $k++) { Write-Host ('       ' + $parts[$k]) }
    }
}

# --- Вопросы -----------------------------------------------------------------

function Wait-Enter {
    param([string]$Text = 'Нажмите клавишу Enter, чтобы продолжить')
    Write-Host ''
    Write-Host "  >>> $Text" -ForegroundColor Yellow -NoNewline
    $null = Read-Host ' '
}

function Read-YesNo {
    # Возвращает $true / $false. Цифры не зависят от раскладки клавиатуры.
    param([Parameter(Mandatory)][string]$Question, [bool]$Default = $true)
    $hint = if ($Default) { 'просто Enter = Да' } else { 'просто Enter = Нет' }
    while ($true) {
        Write-Host ''
        Write-Host "  $Question" -ForegroundColor Yellow
        Write-Host '     1 - Да'
        Write-Host '     2 - Нет'
        Write-Host "  Введите 1 или 2 и нажмите Enter ($hint)" -ForegroundColor Yellow -NoNewline
        $answer = ([string](Read-Host ' ')).Trim().ToLowerInvariant()
        if ($answer -eq '') { return $Default }
        if (@('1', 'д', 'да', 'l', 'y', 'yes') -contains $answer) { return $true }
        if (@('2', 'н', 'нет', 'n', 'no') -contains $answer) { return $false }
        Write-Note 'Не понял ответ. Нужна цифра 1 или 2.'
    }
}

function Read-Menu {
    # Возвращает номер выбранного пункта (1, 2, 3...).
    param(
        [Parameter(Mandatory)][string]$Question,
        [Parameter(Mandatory)][string[]]$Options,
        [int]$Default = 1
    )
    while ($true) {
        Write-Host ''
        Write-Host "  $Question" -ForegroundColor Yellow
        for ($i = 1; $i -le $Options.Count; $i++) {
            $mark = if ($i -eq $Default) { ' (рекомендую)' } else { '' }
            if ($Default -le 0) { $mark = '' }
            Write-Host ('    {0,2} - {1}{2}' -f $i, $Options[$i - 1], $mark)
        }
        $hint = if ($Default -gt 0) { " (просто Enter = $Default)" } else { '' }
        Write-Host "  Введите номер и нажмите Enter$hint" -ForegroundColor Yellow -NoNewline
        $answer = ([string](Read-Host ' ')).Trim()
        if ($answer -eq '' -and $Default -gt 0) { return $Default }
        $number = 0
        if ([int]::TryParse($answer, [ref]$number) -and $number -ge 1 -and $number -le $Options.Count) { return $number }
        Write-Note "Нужна цифра от 1 до $($Options.Count)."
    }
}

function Read-Number {
    param([string]$Question, [int]$Min, [int]$Max, [int]$Default)
    while ($true) {
        Write-Host ''
        Write-Host "  $Question" -ForegroundColor Yellow
        Write-Host "  Введите число от $Min до $Max (просто Enter = $Default)" -ForegroundColor Yellow -NoNewline
        $answer = ([string](Read-Host ' ')).Trim().TrimStart('+')
        if ($answer -eq '') { return $Default }
        $number = 0
        if ([int]::TryParse($answer, [ref]$number) -and $number -ge $Min -and $number -le $Max) { return $number }
        Write-Note "Нужно целое число от $Min до $Max."
    }
}

# --- Ошибки ------------------------------------------------------------------

function Stop-Install {
    # Понятная ошибка: код (по нему есть раздел в инструкции), что случилось, что делать.
    param(
        [Parameter(Mandatory)][string]$Code,
        [Parameter(Mandatory)][string]$Message,
        [string[]]$Fix = @()
    )
    $ex = New-Object System.InvalidOperationException($Message)
    $ex.Data['AisCode'] = $Code
    $ex.Data['AisFix'] = $Fix
    throw $ex
}

function Get-ErrorCode {
    param([Parameter(Mandatory)]$ErrorRecord)
    $data = $ErrorRecord.Exception.Data
    if ($null -ne $data -and $data.Contains('AisCode')) { return [string]$data['AisCode'] }
    return ''
}

function Show-InstallError {
    param([Parameter(Mandatory)]$ErrorRecord, [string]$LogFile = '', [string]$FallbackCode = '0-9')
    $code = Get-ErrorCode $ErrorRecord
    $fix = @()
    if ($code) { $fix = @($ErrorRecord.Exception.Data['AisFix']) }
    else {
        $code = $FallbackCode
        $fix = @(
            'Попробуйте ещё раз: часто помогает простой повтор.',
            'Если не помогло, перезагрузите компьютер и снова запустите 1_Install.bat.'
        )
    }
    Write-Host ''
    Write-Host ('!' * 78) -ForegroundColor Red
    Write-Host "  ОШИБКА $code" -ForegroundColor Red
    Write-Host ('!' * 78) -ForegroundColor Red
    Write-Host ''
    Write-Host '  Что случилось:' -ForegroundColor White
    foreach ($part in (Split-ForConsole -Text $ErrorRecord.Exception.Message -Indent 5)) { Write-Host "     $part" -ForegroundColor Red }
    Write-Host ''
    Write-Host '  Что делать:' -ForegroundColor White
    Write-Numbered $fix
    Write-Host ''
    Write-Host "  Подробнее: откройте ИНСТРУКЦИЯ.html, раздел ""Ошибка $code""." -ForegroundColor Gray
    Write-Host '  Не получилось? Запустите 3_Collect_Logs.bat: на рабочем столе появится' -ForegroundColor Gray
    Write-Host '  архив AIStream-logs-....zip. Пришлите его нам.' -ForegroundColor Gray
    if ($LogFile) { Write-Host "  Файл журнала: $LogFile" -ForegroundColor Gray }
    Write-Host ''
    # Технические детали нужны нам в журнале, поэтому печатаем их тускло.
    Write-Dim "[технические детали] $($ErrorRecord.InvocationInfo.PositionMessage -replace '\s+', ' ')"
    Write-Dim "[технические детали] $($ErrorRecord.ScriptStackTrace -replace '\s+', ' ')"
}

# --- Состояние (state\progress.json) -----------------------------------------

function ConvertTo-Table {
    # ConvertFrom-Json в PowerShell 5.1 даёт объект, а удобнее таблица.
    param($InputObject)
    $table = @{}
    if ($null -ne $InputObject) {
        foreach ($prop in $InputObject.PSObject.Properties) { $table[$prop.Name] = $prop.Value }
    }
    return $table
}

function Read-State {
    $state = @{ version = 1; steps = @{}; settings = @{} }
    $file = $script:P.Progress
    if (Test-Path -LiteralPath $file) {
        try {
            $json = [IO.File]::ReadAllText($file) | ConvertFrom-Json
            $names = @($json.PSObject.Properties | ForEach-Object { $_.Name })
            if ($names -contains 'steps') { $state.steps = ConvertTo-Table $json.steps }
            if ($names -contains 'settings') { $state.settings = ConvertTo-Table $json.settings }
        }
        catch {
            # Файл повреждён (например, выключили питание). Откладываем его и начинаем заново:
            # каждый шаг сам видит, что уже сделано, поэтому лишнего не скачаем.
            Move-Item -LiteralPath $file -Destination "$file.broken" -Force
            Write-Note 'Файл с прогрессом повреждён. Проверю все шаги заново (готовое скачивать не буду).'
        }
    }
    return $state
}

function Save-State {
    param([Parameter(Mandatory)][hashtable]$State)
    New-Folder $script:P.State
    $tmp = "$($script:P.Progress).tmp"
    Write-Utf8File -Path $tmp -Text ($State | ConvertTo-Json -Depth 6)
    Move-Item -LiteralPath $tmp -Destination $script:P.Progress -Force
}

function Test-StepDone { param([string]$Id) return (Read-State).steps.ContainsKey($Id) }

function Set-StepDone {
    param([string]$Id)
    $state = Read-State
    $state.steps[$Id] = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss')
    Save-State $state
}

function Reset-Step {
    param([string[]]$Id)
    $state = Read-State
    foreach ($item in $Id) { if ($state.steps.ContainsKey($item)) { $state.steps.Remove($item) } }
    Save-State $state
}

function Get-Setting {
    param([string]$Name, $Default = $null)
    $settings = (Read-State).settings
    if ($settings.ContainsKey($Name)) { return $settings[$Name] }
    return $Default
}

function Set-Setting {
    param([string]$Name, $Value)
    $state = Read-State
    $state.settings[$Name] = $Value
    Save-State $state
}

# --- Запуск внешних программ -------------------------------------------------

function Update-EnvPath {
    # После winget новые программы видны только в реестре: перечитываем Path.
    $machine = [Environment]::GetEnvironmentVariable('Path', 'Machine')
    $user = [Environment]::GetEnvironmentVariable('Path', 'User')
    $env:Path = (@($machine, $user) | Where-Object { $_ }) -join ';'
}

function Invoke-Native {
    # Запускает программу так, чтобы были видны её полосы загрузки.
    # ВАЖНО: результат этой функции нельзя присваивать переменной или передавать по конвейеру,
    # иначе программа потеряет консоль и полосы загрузки исчезнут.
    param(
        [Parameter(Mandatory)][string]$File,
        [string[]]$Arguments = @(),
        [Parameter(Mandatory)][string]$Code,
        [Parameter(Mandatory)][string]$What,
        [string[]]$Fix = @(),
        [int]$Retries = 1,
        [int[]]$OkCodes = @(0)
    )
    $rc = -1
    for ($try = 1; $try -le $Retries; $try++) {
        $previous = $ErrorActionPreference
        $ErrorActionPreference = 'Continue'
        try { & $File @Arguments }
        finally { $ErrorActionPreference = $previous }
        $rc = $LASTEXITCODE
        if ($OkCodes -contains $rc) { return }
        if ($try -lt $Retries) {
            Write-Note "Не получилось (код $rc). Подожду 15 секунд и попробую ещё раз: попытка $($try + 1) из $Retries."
            Start-Sleep -Seconds 15
        }
    }
    Stop-Install -Code $Code -Message "$What (код ответа программы: $rc)." -Fix $Fix
}

function Invoke-NativeText {
    # Запускает программу молча и возвращает её текст и код.
    param([Parameter(Mandatory)][string]$File, [string[]]$Arguments = @())
    $previous = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        $lines = @(& $File @Arguments 2>&1 | ForEach-Object { "$_" })
        $rc = $LASTEXITCODE
    }
    catch {
        $lines = @("$_")
        $rc = -1
    }
    finally { $ErrorActionPreference = $previous }
    return [pscustomobject]@{ Code = $rc; Text = ($lines -join "`n"); Lines = $lines }
}

function Set-PythonEnv {
    # Одинаковое окружение для всех запусков Python.
    $env:PYTHONUTF8 = '1'
    $env:PYTHONIOENCODING = 'utf-8'
    $env:CUDA_CACHE_MAXSIZE = $script:Cfg.CudaCacheMax
    $env:HF_HUB_DISABLE_TELEMETRY = '1'
    $env:HF_HUB_DISABLE_SYMLINKS_WARNING = '1'
    $env:GRADIO_ANALYTICS_ENABLED = 'False'
    $env:NO_ALBUMENTATIONS_UPDATE = '1'
    # NSFW-фильтр работает через keras поверх torch. Без этой переменной он ищет TensorFlow и падает.
    $env:KERAS_BACKEND = 'torch'
    foreach ($name in 'PYTHONHOME', 'PYTHONPATH', 'VIRTUAL_ENV') {
        Remove-Item -LiteralPath "Env:\$name" -ErrorAction SilentlyContinue
    }
}

function Set-PipEnv {
    Set-PythonEnv
    New-Folder @($script:P.Tmp, (Join-Path $script:P.Tmp 'pip-cache'))
    $env:PIP_CACHE_DIR = Join-Path $script:P.Tmp 'pip-cache'
    $env:PIP_DISABLE_PIP_VERSION_CHECK = '1'
    $env:PIP_NO_INPUT = '1'
    $env:PIP_DEFAULT_TIMEOUT = '60'
    $env:PIP_RETRIES = '10'
    # Чужие настройки pip (зеркала и прокси из pip.ini) не должны влиять на установку.
    $env:PIP_CONFIG_FILE = 'nul'
    # Временные файлы держим в папке без кириллицы и пробелов.
    $env:TEMP = $script:P.Tmp
    $env:TMP = $script:P.Tmp
}

function Invoke-Pip {
    param(
        [Parameter(Mandatory)][string]$Python,
        [Parameter(Mandatory)][string[]]$Arguments,
        [Parameter(Mandatory)][string]$Code,
        [Parameter(Mandatory)][string]$What,
        [Parameter(Mandatory)][string]$LogName,
        [int]$Retries = 3
    )
    Set-PipEnv
    New-Folder $script:P.Logs
    $log = Join-Path $script:P.Logs $LogName
    $all = @('-m', 'pip') + $Arguments + @('--log', $log)
    Invoke-Native -File $Python -Arguments $all -Code $Code -What $What -Retries $Retries -Fix @(
        'Проверьте, что интернет работает: откройте любой сайт.',
        'Если включён VPN, попробуйте выключить его. Если выключен, попробуйте включить.',
        'Если стоит сторонний антивирус (не Защитник Windows), временно приостановите его.',
        'Запустите шаг ещё раз: уже скачанное повторно качаться не будет.'
    )
}

function Find-Python312 {
    # Ищем только по реестру. Команда "python" из Path может оказаться заглушкой Microsoft Store.
    foreach ($hive in 'HKLM:', 'HKCU:') {
        $key = "$hive\SOFTWARE\Python\PythonCore\3.12\InstallPath"
        if (-not (Test-Path $key)) { continue }
        $item = Get-Item $key
        $exe = [string]$item.GetValue('ExecutablePath', '')
        if (-not $exe) {
            $dir = [string]$item.GetValue('', '')
            if ($dir) { $exe = Join-Path $dir 'python.exe' }
        }
        if ($exe -and (Test-Path -LiteralPath $exe)) {
            $probe = Invoke-NativeText $exe @('-c', 'import sys,struct,venv,tkinter;print(sys.version_info[0],sys.version_info[1],struct.calcsize(chr(80))*8)')
            if ($probe.Code -eq 0 -and $probe.Text.Trim() -eq '3 12 64') { return $exe }
        }
    }
    return $null
}

function Install-Venv {
    # Создаёт отдельное окружение Python. Рабочее окружение не трогает.
    param([string]$Path, [string]$Code)
    $python = Join-Path $Path 'Scripts\python.exe'
    if (Test-Path -LiteralPath $python) {
        $probe = Invoke-NativeText $python @('-m', 'pip', '--version')
        if ($probe.Code -eq 0) { Write-Ok 'Окружение Python уже есть'; return }
        Write-Note 'Окружение Python повреждено, создаю заново.'
        Remove-Item -LiteralPath $Path -Recurse -Force
    }
    $base = Find-Python312
    if (-not $base) {
        Stop-Install -Code $Code -Message 'Не нашёл Python 3.12 (64-бит).' -Fix @(
            'Выйдите из мастера и снова запустите 1_Install.bat.',
            'В меню выберите "Проверить и починить всё": мастер поставит Python сам.'
        )
    }
    Set-PipEnv
    Invoke-Native -File $base -Arguments @('-m', 'venv', $Path) -Code $Code -What 'Не удалось создать окружение Python' -Fix @(
        'Проверьте свободное место на диске.',
        'Перезагрузите компьютер и запустите 1_Install.bat ещё раз.'
    )
    Invoke-Pip -Python $python -Arguments @('install', '--upgrade', 'pip') -Code $Code -What 'Не удалось обновить pip' -LogName 'pip.log'
    Write-Ok 'Окружение Python создано'
}

function Test-PyCode {
    # Проверка вида: "этот код на Python выполняется без ошибок".
    param([string]$Python, [string]$Text)
    if (-not (Test-Path -LiteralPath $Python)) { return $false }
    Set-PythonEnv
    return ((Invoke-NativeText $Python @('-c', $Text)).Code -eq 0)
}

# --- Загрузка файлов ---------------------------------------------------------

function Get-CurlPath { return (Join-Path $env:SystemRoot 'System32\curl.exe') }

function Test-Site {
    # $true, если сайт ответил хоть что-то осмысленное.
    param([Parameter(Mandatory)][string]$Url)
    $result = Invoke-NativeText (Get-CurlPath) @('-s', '-o', 'NUL', '-w', '%{http_code}', '-L', '--connect-timeout', '15', '-m', '30', $Url)
    if ($result.Code -ne 0) { return $false }
    $status = 0
    if (-not [int]::TryParse($result.Text.Trim(), [ref]$status)) { return $false }
    return ($status -ge 200 -and $status -lt 500 -and $status -ne 403 -and $status -ne 451)
}

function Get-RemoteFile {
    param([string]$Url, [string]$Path, [string]$Code, [string]$What)
    New-Folder (Split-Path -Parent $Path)
    $part = "$Path.part"
    Remove-Item -LiteralPath $part -Force -ErrorAction SilentlyContinue
    Invoke-Native -File (Get-CurlPath) -Arguments @(
        '-L', '--fail', '--retry', '5', '--retry-delay', '5', '--connect-timeout', '30', '--progress-bar', '-o', $part, $Url
    ) -Code $Code -What "Не удалось скачать: $What" -Retries 3 -Fix @(
        'Проверьте, что интернет работает.',
        "Откройте в браузере адрес $Url. Если не открывается, сайт заблокирован: попробуйте VPN или другой интернет (например, раздачу с телефона).",
        'Затем повторите шаг.'
    )
    Move-Item -LiteralPath $part -Destination $Path -Force
}

function Install-SourceArchive {
    # Скачивает исходники программы ZIP-архивом и раскладывает в папку. Ваши файлы в ней не удаляет.
    param([string]$Url, [string]$Target, [string]$KeyFile, [string]$Name, [string]$Code)
    if (Test-Path -LiteralPath (Join-Path $Target $KeyFile)) { Write-Ok "${Name}: исходники уже на месте"; return }
    $zip = Join-Path $script:P.Tmp "$Name.zip"
    $unpack = Join-Path $script:P.Tmp "unpack-$Name"
    if (Test-Path -LiteralPath $unpack) { Remove-Item -LiteralPath $unpack -Recurse -Force }
    Get-RemoteFile -Url $Url -Path $zip -Code $Code -What $Name
    Add-Type -AssemblyName System.IO.Compression.FileSystem
    try { [IO.Compression.ZipFile]::ExtractToDirectory($zip, $unpack) }
    catch {
        Remove-Item -LiteralPath $zip -Force -ErrorAction SilentlyContinue
        Stop-Install -Code $Code -Message "Архив $Name скачался повреждённым." -Fix @('Повторите шаг: архив скачается заново.')
    }
    $inner = @(Get-ChildItem -LiteralPath $unpack -Directory)[0].FullName
    Copy-Tree -From $inner -To $Target -Code $Code
    Remove-Item -LiteralPath $unpack -Recurse -Force
    Remove-Item -LiteralPath $zip -Force
    if (-not (Test-Path -LiteralPath (Join-Path $Target $KeyFile))) {
        Stop-Install -Code $Code -Message "В архиве $Name нет нужного файла $KeyFile." -Fix @('Пришлите нам логи: похоже, автор программы изменил архив.')
    }
    Write-Ok "$Name скачан"
}

function Copy-Tree {
    param([string]$From, [string]$To, [string]$Code, [string[]]$ExcludeDirs = @())
    $arguments = @($From, $To, '/E', '/R:2', '/W:2', '/NFL', '/NDL', '/NJH', '/NJS', '/NP')
    if ($ExcludeDirs.Count) { $arguments += '/XD'; $arguments += $ExcludeDirs }
    $result = Invoke-NativeText (Join-Path $env:SystemRoot 'System32\robocopy.exe') $arguments
    # У robocopy коды 0-7 означают успех.
    if ($result.Code -lt 0 -or $result.Code -ge 8) {
        Stop-Install -Code $Code -Message "Не удалось скопировать файлы в $To (robocopy: $($result.Code))." -Fix @(
            'Закройте все окна с программами этого набора и окна Проводника с этой папкой.',
            'Проверьте свободное место на диске.',
            'Повторите попытку.'
        )
    }
}

# --- Windows -----------------------------------------------------------------

function Test-IsAdmin {
    $id = [Security.Principal.WindowsIdentity]::GetCurrent()
    return (New-Object Security.Principal.WindowsPrincipal($id)).IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)
}

function Open-ForUser {
    # Открывает файл, сайт или программу от имени обычного пользователя, даже если мастер запущен с правами администратора.
    param([Parameter(Mandatory)][string]$Target)
    try { Start-Process -FilePath (Join-Path $env:SystemRoot 'explorer.exe') -ArgumentList "`"$Target`"" }
    catch { Write-Note "Не смог открыть автоматически. Откройте сами: $Target" }
}

function Initialize-Console {
    # 1) Кириллица от внешних программ. 2) Случайный щелчок мышью по окну не должен ставить установку на паузу.
    # 3) Компьютер не должен засыпать во время загрузки.
    param([string]$Title = 'ИИ-стрим', [switch]$KeepAwake)
    try { [Console]::OutputEncoding = New-Object Text.UTF8Encoding($false) } catch { Write-Verbose "$_" }
    try { $Host.UI.RawUI.WindowTitle = $Title } catch { Write-Verbose "$_" }
    try {
        if (-not ('AisNative.Win' -as [type])) {
            Add-Type -Namespace AisNative -Name Win -MemberDefinition @'
[DllImport("kernel32.dll", SetLastError=true)] public static extern IntPtr GetStdHandle(int n);
[DllImport("kernel32.dll", SetLastError=true)] public static extern bool GetConsoleMode(IntPtr h, out uint m);
[DllImport("kernel32.dll", SetLastError=true)] public static extern bool SetConsoleMode(IntPtr h, uint m);
[DllImport("kernel32.dll")] public static extern uint SetThreadExecutionState(uint f);
'@
        }
        $handle = [AisNative.Win]::GetStdHandle(-10)
        $mode = [uint32]0
        if ([AisNative.Win]::GetConsoleMode($handle, [ref]$mode)) {
            # Снимаем 0x40 (выделение мышью), ставим 0x80 (расширенные флаги).
            $newMode = ($mode -band (-bnot [uint32]0x40)) -bor [uint32]0x80
            $null = [AisNative.Win]::SetConsoleMode($handle, [uint32]$newMode)
        }
        if ($KeepAwake) { $null = [AisNative.Win]::SetThreadExecutionState([uint32]2147483649) }
    }
    catch { Write-Verbose "Initialize-Console: $_" }
}

function Get-GpuInfo {
    # Видеокарты NVIDIA: имя, версия драйвера, память в МБ. Пустой список = драйвер не найден.
    $smi = Join-Path $env:SystemRoot 'System32\nvidia-smi.exe'
    if (-not (Test-Path -LiteralPath $smi)) {
        $cmd = Get-Command 'nvidia-smi.exe' -ErrorAction SilentlyContinue
        if ($null -eq $cmd) { return @() }
        $smi = $cmd.Source
    }
    $result = Invoke-NativeText $smi @('--query-gpu=name,driver_version,memory.total,memory.used', '--format=csv,noheader,nounits')
    if ($result.Code -ne 0) { return @() }
    $list = @()
    foreach ($line in $result.Lines) {
        $parts = @($line -split ',' | ForEach-Object { $_.Trim() })
        if ($parts.Count -lt 4) { continue }
        $total = 0; $used = 0; $major = 0
        $null = [int]::TryParse($parts[2], [ref]$total)
        $null = [int]::TryParse($parts[3], [ref]$used)
        $null = [int]::TryParse(($parts[1] -split '\.')[0], [ref]$major)
        $list += [pscustomobject]@{ Name = $parts[0]; Driver = $parts[1]; DriverMajor = $major; MemoryMb = $total; UsedMb = $used }
    }
    return $list
}

function Get-FreeGb {
    param([string]$Path)
    $drive = New-Object IO.DriveInfo([IO.Path]::GetPathRoot($Path))
    return [int][math]::Floor($drive.AvailableFreeSpace / 1GB)
}

function Test-CableInstalled {
    # Виртуальный кабель виден системе, когда есть оба его конца.
    $names = @(Get-PnpDevice -Class AudioEndpoint -PresentOnly -ErrorAction SilentlyContinue |
        Where-Object { $_.Status -eq 'OK' } | ForEach-Object { [string]$_.FriendlyName })
    $in = @($names | Where-Object { $_ -like 'CABLE Input*' }).Count -gt 0
    $out = @($names | Where-Object { $_ -like 'CABLE Output*' }).Count -gt 0
    return ($in -and $out)
}

function Test-VcRedist {
    $key = Get-ItemProperty -Path 'HKLM:\SOFTWARE\Microsoft\VisualStudio\14.0\VC\Runtimes\x64' -Name 'Installed' -ErrorAction SilentlyContinue
    return ($null -ne $key -and $key.Installed -eq 1)
}

function Find-Obs {
    $candidates = @()
    foreach ($key in 'HKLM:\SOFTWARE\OBS Studio', 'HKLM:\SOFTWARE\WOW6432Node\OBS Studio') {
        if (Test-Path $key) { $candidates += [string](Get-Item $key).GetValue('', '') }
    }
    $candidates += (Join-Path $env:ProgramFiles 'obs-studio')
    foreach ($dir in $candidates) {
        if (-not $dir) { continue }
        $exe = Join-Path $dir 'bin\64bit\obs64.exe'
        if (Test-Path -LiteralPath $exe) { return $exe }
    }
    return $null
}

function Find-Ffmpeg {
    $cmd = Get-Command 'ffmpeg.exe' -ErrorAction SilentlyContinue
    if ($null -ne $cmd) { return $cmd.Source }
    foreach ($base in (Join-Path $env:LOCALAPPDATA 'Microsoft\WinGet\Packages'), (Join-Path $env:ProgramFiles 'WinGet\Packages')) {
        if (-not (Test-Path -LiteralPath $base)) { continue }
        $hit = Get-ChildItem -LiteralPath $base -Directory -Filter 'Gyan.FFmpeg*' -ErrorAction SilentlyContinue |
            ForEach-Object { Get-ChildItem -LiteralPath $_.FullName -Recurse -Filter 'ffmpeg.exe' -ErrorAction SilentlyContinue } |
            Select-Object -First 1
        if ($null -ne $hit) { return $hit.FullName }
    }
    return $null
}

function Add-FfmpegToPath {
    # Обе программы ищут ffmpeg в Path. Если его там нет, добавляем на время запуска.
    if (Get-Command 'ffmpeg.exe' -ErrorAction SilentlyContinue) { return }
    $exe = Find-Ffmpeg
    if ($exe) { $env:Path = "$(Split-Path -Parent $exe);$env:Path" }
}

# --- Настройки Deep-Live-Cam -------------------------------------------------

function Set-FaceSwapSettings {
    # Файл switch_states.json перекрывает параметры запуска, поэтому NSFW-фильтр включаем именно здесь.
    # Остальные настройки, которые человек менял в программе, сохраняем.
    $file = Join-Path $script:P.Dlc 'switch_states.json'
    $table = @{}
    if (Test-Path -LiteralPath $file) {
        try { $table = ConvertTo-Table ([IO.File]::ReadAllText($file) | ConvertFrom-Json) }
        catch { $table = @{} }
    }
    if (-not $table.ContainsKey('fp_ui')) {
        $table['fp_ui'] = @{ face_enhancer = $false; face_enhancer_gpen256 = $false; face_enhancer_gpen512 = $false }
    }
    $table['nsfw_filter'] = $true
    Write-Utf8File -Path $file -Text ($table | ConvertTo-Json -Depth 5)
}

function Test-NsfwFilterOn {
    $file = Join-Path $script:P.Dlc 'switch_states.json'
    if (-not (Test-Path -LiteralPath $file)) { return $false }
    try {
        $table = ConvertTo-Table ([IO.File]::ReadAllText($file) | ConvertFrom-Json)
        return ($table.ContainsKey('nsfw_filter') -and $table['nsfw_filter'] -eq $true)
    }
    catch { return $false }
}

# --- Списки файлов моделей (для установки и проверки) ------------------------

function Get-DlcModelList {
    $models = Join-Path $script:P.Dlc 'models'
    $pack = Join-Path $env:USERPROFILE '.insightface\models\buffalo_l'
    return @(
        @{ Path = (Join-Path $models 'inswapper_128_fp16.onnx'); Size = 277680638 }
        @{ Path = (Join-Path $models 'gfpgan-1024.onnx'); Size = 365875079 }
        @{ Path = (Join-Path $models 'GPEN-BFR-512.onnx'); Size = 284244491 }
        @{ Path = (Join-Path $models 'GPEN-BFR-256.onnx'); Size = 75715262 }
        @{ Path = (Join-Path $pack '1k3d68.onnx'); Size = 143607619 }
        @{ Path = (Join-Path $pack '2d106det.onnx'); Size = 5030888 }
        @{ Path = (Join-Path $pack 'det_10g.onnx'); Size = 16923827 }
        @{ Path = (Join-Path $pack 'genderage.onnx'); Size = 1322532 }
        @{ Path = (Join-Path $pack 'w600k_r50.onnx'); Size = 174383860 }
    )
}

function Get-RvcModelList {
    $assets = Join-Path $script:P.Rvc 'assets'
    $list = @(
        @{ Path = (Join-Path $assets 'hubert_base\config.json'); Size = 0 }
        @{ Path = (Join-Path $assets 'hubert_base\preprocessor_config.json'); Size = 0 }
        @{ Path = (Join-Path $assets 'hubert_base\pytorch_model.bin'); Size = 189206711 }
        @{ Path = (Join-Path $assets 'rmvpe\rmvpe.pt'); Size = 181184272 }
        @{ Path = (Join-Path $script:P.Rvc 'logs\mute\0_gt_wavs\mute40k.wav'); Size = 0 }
    )
    foreach ($name in 'f0G40k', 'f0D40k', 'f0G48k', 'f0D48k') {
        $list += @{ Path = (Join-Path $assets "pretrained_v2\$name.pth"); Size = 0 }
    }
    return $list
}

function Test-ModelList {
    # Возвращает имена файлов, которых нет или размер которых неправильный.
    param([Parameter(Mandatory)][object[]]$List)
    $missing = @()
    foreach ($entry in $List) {
        $file = Get-Item -LiteralPath $entry.Path -ErrorAction SilentlyContinue
        $ok = ($null -ne $file) -and ($file.Length -gt 0) -and ($entry.Size -eq 0 -or $file.Length -eq $entry.Size)
        if (-not $ok) { $missing += (Split-Path -Leaf $entry.Path) }
    }
    return , $missing
}
