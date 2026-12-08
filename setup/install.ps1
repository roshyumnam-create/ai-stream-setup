# Мастер установки. Запускается файлом 1_Install.bat.
#
# Порядок:
#   1) без прав администратора: объясняет, что сейчас спросит Windows, и перезапускает себя с правами;
#   2) с правами: выбирает диск, копирует набор в X:\AIStream и продолжает уже оттуда;
#   3) из X:\AIStream: выполняет 9 шагов. Готовые шаги запоминает в state\progress.json.

[CmdletBinding()]
param(
    [string]$OriginalSid = '',
    [switch]$FromTarget
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

. (Join-Path $PSScriptRoot 'lib\common.ps1')
. (Join-Path $PSScriptRoot 'lib\voice.ps1')
. (Join-Path $PSScriptRoot 'lib\llm.ps1')
. (Join-Path $PSScriptRoot 'lib\wsl.ps1')
. (Join-Path $PSScriptRoot 'lib\body.ps1')
foreach ($file in Get-ChildItem -LiteralPath (Join-Path $PSScriptRoot 'steps') -Filter '*.ps1' | Sort-Object Name) { . $file.FullName }

$script:LogFile = ''

function Complete-Wizard {
    # Единая точка выхода: окно не должно закрыться раньше, чем человек прочитает.
    param([int]$Code = 0)
    try { $null = Stop-Transcript } catch { Write-Verbose 'Журнал не вёлся' }
    Write-Host ''
    Write-Host '  >>> Нажмите Enter, чтобы закрыть это окно' -ForegroundColor Yellow -NoNewline
    $null = Read-Host ' '
    exit $Code
}

# --- 1. Права администратора -------------------------------------------------

function Invoke-Elevate {
    $sid = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
    Write-Title 'Установка набора "ИИ-стрим"'
    Write-Info 'Сейчас экран потемнеет, и Windows спросит:'
    Write-Info '"Разрешить этому приложению вносить изменения на вашем устройстве?"'
    Write-Host ''
    Write-Host '  Нажмите  ДА' -ForegroundColor Green
    Write-Host ''
    Write-Info 'Откроется новое окно: установка пойдёт в нём. Это окно закроется само.'
    Wait-Enter 'Нажмите Enter, чтобы начать'
    $installer = Join-Path $PSScriptRoot 'install.ps1'
    $exe = Join-Path $env:SystemRoot 'System32\WindowsPowerShell\v1.0\powershell.exe'
    try { Start-Process -FilePath $exe -Verb RunAs -ArgumentList "-NoProfile -ExecutionPolicy Bypass -File `"$installer`" -OriginalSid $sid" }
    catch {
        Stop-Install -Code '0-2' -Message 'Windows не дала права администратора (или вы нажали "Нет").' -Fix @(
            'Запустите 1_Install.bat ещё раз и на вопрос Windows нажмите "Да".',
            'Если Windows просит пароль, нужен пароль администратора этого компьютера.'
        )
    }
}

function Assert-SameUser {
    param([string]$ExpectedSid)
    # Если у человека нет прав, Windows просит пароль ДРУГОЙ учётной записи, и всё установилось бы в чужой профиль.
    $current = [Security.Principal.WindowsIdentity]::GetCurrent()
    if ($ExpectedSid -and $ExpectedSid -ne $current.User.Value) {
        Stop-Install -Code '0-3' -Message "Вы вошли в Windows одной учётной записью, а пароль ввели от другой ($($current.Name))." -Fix @(
            'Ваша учётная запись должна быть администратором. Попросите владельца компьютера войти в Windows под своим именем.',
            'Ему нужно открыть Параметры -> Учётные записи -> Другие пользователи -> ваше имя -> Изменить тип учётной записи -> Администратор.',
            'Войдите под своим именем и снова запустите 1_Install.bat.'
        )
    }
}

# --- 2. Выбор диска и копирование --------------------------------------------

function Select-TargetRoot {
    $known = Get-InstalledRoot
    if ($known) { Write-Ok "Набор уже ставился в $known, продолжу там"; return $known }

    $min = $script:Cfg.MinFreeGb
    $drives = @([IO.DriveInfo]::GetDrives() | Where-Object { $_.IsReady -and $_.DriveType -eq 'Fixed' -and $_.DriveFormat -eq 'NTFS' } |
        Sort-Object @{ Expression = { $_.Name -ne "$env:SystemDrive\" } }, Name)
    $fit = @($drives | Where-Object { $_.AvailableFreeSpace -ge $min * 1GB })
    if (-not $fit.Count) {
        $list = ($drives | ForEach-Object { '{0} свободно {1} ГБ' -f $_.Name, [math]::Floor($_.AvailableFreeSpace / 1GB) }) -join '; '
        Stop-Install -Code '0-4' -Message "Ни на одном диске нет $min ГБ свободного места ($list)." -Fix @(
            'Очистите Корзину.',
            'Параметры -> Система -> Память -> Временные файлы: удалите ненужное.',
            'Удалите или перенесите большие игры и видео.',
            'Снова запустите 1_Install.bat.'
        )
    }
    $choice = 1
    if ($fit.Count -gt 1) {
        $labels = @($fit | ForEach-Object { 'Диск {0}  свободно {1} ГБ' -f $_.Name.TrimEnd('\'), [math]::Floor($_.AvailableFreeSpace / 1GB) })
        Write-Info 'Лучше всего быстрый диск SSD. Если не знаете, какой у вас, выбирайте первый.'
        $choice = Read-Menu -Question 'На какой диск установить?' -Options $labels -Default 1
    }
    return (Join-Path $fit[$choice - 1].Name $script:Cfg.FolderName)
}

function Copy-ToTarget {
    param([string]$Source, [string]$Target)
    New-Folder $Target
    $skip = @('.git', '.github', 'dev', 'app', 'venv', 'state', 'logs', 'tmp', 'faces', 'voice-dataset', 'ollama-models', 'wsl') | ForEach-Object { Join-Path $Source $_ }
    Copy-Tree -From $Source -To $Target -Code '0-5' -ExcludeDirs $skip
    # Пометка "файл из интернета" вызывала бы предупреждение Windows при каждом запуске ярлыка.
    foreach ($item in Get-ChildItem -LiteralPath $Target -File) { Unblock-File -LiteralPath $item.FullName }
    foreach ($dir in 'setup', 'wheels') {
        $path = Join-Path $Target $dir
        if (Test-Path -LiteralPath $path) { Get-ChildItem -LiteralPath $path -Recurse -File | Unblock-File }
    }
    # Программы потом запускаются без прав администратора, и им нужно писать в эту папку.
    $sid = [Security.Principal.WindowsIdentity]::GetCurrent().User.Value
    $null = Invoke-NativeText (Join-Path $env:SystemRoot 'System32\icacls.exe') @($Target, '/grant', "*${sid}:(OI)(CI)M", '/Q')
    Set-InstalledRoot $Target
}

# --- 3. Сам мастер -----------------------------------------------------------

$script:Steps = @(
    @{ Id = '1'; Title = 'Проверка компьютера'; Time = '1-2 мин'; Always = $true; Action = { Invoke-StepSystem } }
    @{ Id = '2'; Title = 'Нужные программы'; Time = '5-15 мин'; Always = $false; Action = { Invoke-StepProgram } }
    @{ Id = '3'; Title = 'Виртуальный аудиокабель'; Time = '3-5 мин'; Always = $false; Action = { Invoke-StepCable } }
    @{ Id = '4'; Title = 'Замена лица'; Time = '20-60 мин'; Always = $false; Action = { Invoke-StepDlc } }
    @{ Id = '5'; Title = 'Замена голоса'; Time = '10-30 мин'; Always = $false; Action = { Invoke-StepRvc } }
    @{ Id = '6'; Title = 'ИИ-чат'; Time = '15-60 мин'; Always = $false; Action = { Invoke-StepLlm } }
    @{ Id = '7'; Title = 'Настройка голоса'; Time = '2-3 мин'; Always = $false; Action = { Invoke-StepVoice } }
    @{ Id = '8'; Title = 'Замена тела (по желанию)'; Time = '0 или 1-3 ч'; Always = $false; Action = { Invoke-StepBody } }
    @{ Id = '9'; Title = 'Ярлыки и проверка'; Time = '2-10 мин'; Always = $false; Action = { Invoke-StepFinish } }
)

function Show-StepTable {
    foreach ($step in $script:Steps) {
        $done = Test-StepDone $step.Id
        $mark = if ($done) { '[готово]' } else { '[      ]' }
        $color = if ($done) { 'Green' } else { 'Gray' }
        Write-Host ('    {0}  {1}. {2,-26} {3}' -f $mark, $step.Id, $step.Title, $step.Time) -ForegroundColor $color
    }
}

function Show-Welcome {
    Write-Title 'Добро пожаловать! Это мастер установки набора "ИИ-стрим"'
    Write-Info 'Что получится в итоге:'
    Write-Info '   - ваше лицо в камере заменяется на лицо персонажа;'
    Write-Info '   - ваш голос заменяется на голос персонажа;'
    Write-Info '   - рядом работает ИИ-чат, прямо на вашем компьютере;'
    Write-Info '   - по желанию: заменяется и тело (это тяжёлый шаг 8, его можно пропустить).'
    Write-Host ''
    Write-Info '8 обязательных шагов и 1 необязательный (замена тела), примерно 1-3 часа.'
    Write-Info 'Почти всё время - загрузка, сидеть рядом не нужно.'
    Show-StepTable
    Write-Host ''
    Write-Info 'Полезно знать:'
    Write-Info '   - можно закрыть окно в любой момент и потом снова запустить 1_Install.bat:'
    Write-Info '     мастер продолжит с того же места;'
    Write-Info '   - если что-то пойдёт не так, мастер напишет, что делать;'
    Write-Info '   - если это ноутбук, подключите его к розетке.'

    Write-Title 'Правила использования' 'Yellow'
    Write-Info '   1. Лица и голоса: только сгенерированные или людей, давших ПИСЬМЕННОЕ согласие.'
    Write-Info '   2. Зрители должны знать, что это ИИ-персонаж: на стриме всегда видна плашка.'
    Write-Info '   3. NSFW-фильтр не отключать.'
    if (-not (Read-YesNo 'Вы согласны с правилами и готовы начать?')) {
        Write-Info 'Хорошо. Когда будете готовы, запустите 1_Install.bat.'
        Complete-Wizard 0
    }
    Set-Setting 'rulesAccepted' (Get-Date).ToString('yyyy-MM-dd HH:mm:ss')
}

function Show-ResumeMenu {
    $left = @($script:Steps | Where-Object { -not (Test-StepDone $_.Id) })
    Write-Title 'С возвращением!'
    Show-StepTable
    if ($left.Count) {
        $pick = Read-Menu -Question 'Что делаем?' -Options @(
            "Продолжить с шага $($left[0].Id): $($left[0].Title)",
            'Проверить и починить всё (готовое повторно не скачивается)',
            'Выйти'
        ) -Default 1
        if ($pick -eq 2) { Reset-Step @($script:Steps | ForEach-Object { $_.Id }) }
        if ($pick -eq 3) { Complete-Wizard 0 }
        return
    }
    $bodyLabel = if (Get-Setting 'bodyEnabled' $false) { 'Замена тела: выключить или переустановить' } else { 'Замена тела: включить' }
    $pick = Read-Menu -Question 'Всё уже установлено. Что делаем?' -Options @(
        'Выйти',
        'Заново выбрать микрофон и голос',
        'Виртуальный кабель заново',
        'Скачать другую модель ИИ-чата',
        $bodyLabel,
        'Проверить и починить всё (готовое повторно не скачивается)'
    ) -Default 1
    switch ($pick) {
        1 { Complete-Wizard 0 }
        2 { Reset-Step @('7', '9') }
        3 { Reset-Step @('3', '7', '9') }
        4 { Reset-Step @('6', '9') }
        5 { Set-Setting 'bodyChoice' ''; Reset-Step @('8', '9') }
        6 { Reset-Step @($script:Steps | ForEach-Object { $_.Id }) }
    }
}

function Invoke-WizardStep {
    param([hashtable]$Step)
    while ($true) {
        $failure = $null
        try {
            & $Step.Action
            Set-StepDone $Step.Id
            Write-Host ''
            Write-Ok "Шаг $($Step.Id) готов: $($Step.Title)"
            return
        }
        catch { $failure = $_ }
        Show-InstallError -ErrorRecord $failure -LogFile $script:LogFile -FallbackCode "$($Step.Id)-0"
        $pick = Read-Menu -Question 'Что делаем?' -Options @('Попробовать этот шаг ещё раз', 'Выйти (потом мастер продолжит с этого места)') -Default 1
        if ($pick -eq 2) { Complete-Wizard 1 }
    }
}

function Invoke-Wizard {
    Initialize-PathTable (Split-Path -Parent $PSScriptRoot)
    New-Folder @($script:P.Logs, $script:P.State, $script:P.Tmp)
    $script:LogFile = Join-Path $script:P.Logs ('install-{0:yyyy-MM-dd_HH-mm-ss}.log' -f (Get-Date))
    $null = Start-Transcript -Path $script:LogFile
    Initialize-Console -Title 'Установка ИИ-стрима' -KeepAwake
    Update-EnvPath
    Write-Dim "Набор версии $($script:Cfg.SetupVersion), папка $($script:P.Root), журнал $($script:LogFile)"

    if (Get-Setting 'rulesAccepted' $null) { Show-ResumeMenu } else { Show-Welcome }
    foreach ($step in $script:Steps) {
        if ($step.Always -or -not (Test-StepDone $step.Id)) { Invoke-WizardStep $step }
    }
    Show-FinalScreen
    Complete-Wizard 0
}

# --- Запуск ------------------------------------------------------------------

try {
    Initialize-PathTable (Split-Path -Parent $PSScriptRoot)
    Initialize-Console -Title 'Установка ИИ-стрима'
    if (-not (Test-IsAdmin)) {
        Invoke-Elevate
        exit 0
    }
    Assert-SameUser -ExpectedSid $OriginalSid
    $here = Split-Path -Parent $PSScriptRoot
    if (-not $FromTarget) {
        Write-Title 'Подготовка'
        $target = Select-TargetRoot
        if ($target.TrimEnd('\') -ine $here.TrimEnd('\')) {
            Write-Info "Копирую набор в папку $target"
            Copy-ToTarget -Source $here -Target $target
            Write-Ok 'Скопировано'
        }
        else { Set-InstalledRoot $target }
        & (Join-Path $target 'setup\install.ps1') -FromTarget
        exit $LASTEXITCODE
    }
    Invoke-Wizard
}
catch {
    Show-InstallError -ErrorRecord $_ -LogFile $script:LogFile
    Complete-Wizard 1
}
