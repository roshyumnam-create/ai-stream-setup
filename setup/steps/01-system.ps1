# Шаг 1. Проверка компьютера.

function Invoke-StepSystem {
    Write-StepIntro -Number '1' -Total 9 -Title 'Проверка компьютера' -Time '1-2 минуты' -What @(
        'Проверю Windows, видеокарту, драйвер, место на диске и доступ к сайтам.'
    ) -Do @('Ничего. Просто подождите.')

    # --- Windows
    $build = [Environment]::OSVersion.Version.Build
    if (-not [Environment]::Is64BitOperatingSystem -or $env:PROCESSOR_ARCHITECTURE -eq 'ARM64') {
        Stop-Install -Code '1-1' -Message 'Нужна Windows для обычных 64-битных процессоров (Intel или AMD).' -Fix @('На этом компьютере набор работать не сможет.')
    }
    if ($build -lt 19041) {
        Stop-Install -Code '1-1' -Message "Слишком старая Windows (сборка $build)." -Fix @(
            'Откройте Параметры -> Центр обновления Windows и установите все обновления.',
            'Нужна Windows 11 (или Windows 10 версии 2004 и новее).'
        )
    }
    if ($build -lt 22000) { Write-Note "Windows 10 (сборка $build). Набор рассчитан на Windows 11, но, скорее всего, заработает." }
    else { Write-Ok "Windows 11 (сборка $build)" }

    # --- Интеллектуальное управление приложениями
    if (Test-SmartAppControl) {
        Write-Note 'Включено "Интеллектуальное управление приложениями" (Smart App Control).'
        Write-Info 'Эта защита Windows 11 может молча блокировать части Python, и программы не запустятся.'
        Write-Info 'Решать вам. Где смотреть: Безопасность Windows -> Управление приложениями и браузером ->'
        Write-Info 'Параметры интеллектуального управления приложениями. Подробно: ИНСТРУКЦИЯ.html, "Ошибка 1-7".'
        if (-not (Read-YesNo 'Продолжить установку сейчас?')) {
            Stop-Install -Code '1-7' -Message 'Установка остановлена из-за Smart App Control.' -Fix @(
                'Прочитайте в ИНСТРУКЦИЯ.html раздел "Ошибка 1-7" и решите, что делать.', 'Снова запустите 1_Install.bat.'
            )
        }
    }

    # --- winget
    if ($null -eq (Get-Command 'winget.exe' -ErrorAction SilentlyContinue)) {
        Write-Bad 'Нет программы winget (она скачивает остальные программы).'
        Write-Info 'Сейчас откроется магазин Microsoft Store на странице "Установщик приложений" (App Installer).'
        Write-Numbered @('Нажмите синюю кнопку "Обновить" или "Получить".', 'Дождитесь окончания.', 'Вернитесь в это окно.')
        Wait-Enter 'Нажмите Enter, чтобы открыть магазин'
        Open-ForUser 'ms-windows-store://pdp/?productid=9NBLGGH4NNS1'
        Wait-Enter 'Когда установится, нажмите Enter'
        Update-EnvPath
        if ($null -eq (Get-Command 'winget.exe' -ErrorAction SilentlyContinue)) {
            Stop-Install -Code '1-2' -Message 'Программа winget так и не появилась.' -Fix @(
                'Откройте Microsoft Store, найдите "Установщик приложений" (App Installer) и нажмите "Получить" или "Обновить".',
                'Перезагрузите компьютер.',
                'Снова запустите 1_Install.bat.'
            )
        }
    }
    Write-Ok 'winget на месте'

    # --- Видеокарта
    $gpus = @(Get-GpuInfo)
    if (-not $gpus.Count) {
        Open-ForUser 'https://www.nvidia.com/ru-ru/drivers/'
        Stop-Install -Code '1-3' -Message 'Не нашёл видеокарту NVIDIA или её драйвер.' -Fix @(
            'Я открыл в браузере сайт NVIDIA. Выберите там: GeForce -> GeForce RTX 50 Series -> GeForce RTX 5090 -> Windows 11.',
            'Скачайте драйвер и установите его (везде "Далее", вид установки "Экспресс").',
            'Перезагрузите компьютер.',
            'Снова запустите 1_Install.bat.'
        )
    }
    $gpu = $gpus[0]
    $gb = [math]::Round($gpu.MemoryMb / 1024)
    Write-Ok "Видеокарта: $($gpu.Name), $gb ГБ"
    if ($gpu.Name -notmatch 'RTX 50\d0') { Write-Note 'Набор рассчитан на RTX 5090. На этой видеокарте он не проверялся.' }
    if ($gpu.DriverMajor -lt $script:Cfg.MinDriver) {
        Open-ForUser 'https://www.nvidia.com/ru-ru/drivers/'
        Stop-Install -Code '1-4' -Message "Старый драйвер видеокарты: $($gpu.Driver). Нужен $($script:Cfg.MinDriver) или новее." -Fix @(
            'Я открыл в браузере сайт NVIDIA. Скачайте свежий драйвер для своей видеокарты.',
            'Установите его (везде "Далее") и перезагрузите компьютер.',
            'Снова запустите 1_Install.bat.'
        )
    }
    Write-Ok "Драйвер: $($gpu.Driver)"

    # --- Место на диске. Если часть уже скачана, нужно меньше.
    $free = Get-FreeGb $script:P.Root
    $need = $script:Cfg.MinFreeGb
    if (Test-StepDone '4') { $need -= 20 }
    if (Test-StepDone '5') { $need -= 20 }
    if (Test-StepDone '6') { $need -= 40 }
    if ($free -lt $need) {
        $drive = [IO.Path]::GetPathRoot($script:P.Root)
        Stop-Install -Code '1-5' -Message "Мало места на диске ${drive} Свободно $free ГБ, а нужно $need ГБ." -Fix @(
            'Очистите Корзину.',
            'Параметры -> Система -> Память -> Временные файлы: удалите ненужное.',
            'Удалите или перенесите на другой диск большие игры и видео.',
            'Снова запустите 1_Install.bat.'
        )
    }
    Write-Ok "Свободно на диске: $free ГБ"

    # --- Сайты
    Write-Sub 'Проверяю доступ к сайтам, с которых буду скачивать'
    $sites = @(
        @{ Name = 'github.com (исходники программ)'; Url = 'https://github.com' }
        @{ Name = 'codeload.github.com (архивы программ)'; Url = 'https://codeload.github.com' }
        @{ Name = 'pypi.org (библиотеки Python)'; Url = 'https://pypi.org/simple/pip/' }
        @{ Name = 'files.pythonhosted.org (библиотеки Python)'; Url = 'https://files.pythonhosted.org' }
        @{ Name = 'download.pytorch.org (библиотека нейросетей)'; Url = 'https://download.pytorch.org/whl/cu128/torch/' }
        @{ Name = 'huggingface.co (модели лица и голоса)'; Url = 'https://huggingface.co/hacksider/deep-live-cam/resolve/main/.gitattributes' }
        @{ Name = 'ollama.com (ИИ-чат)'; Url = 'https://ollama.com' }
        @{ Name = 'registry.ollama.ai (модель ИИ-чата)'; Url = "https://registry.ollama.ai/v2/$($script:Cfg.LlmRepo)/manifests/$($script:Cfg.LlmTagStream)" }
    )
    $blocked = @()
    foreach ($site in $sites) {
        if (Test-Site $site.Url) { Write-Ok $site.Name }
        else { Write-Bad $site.Name; $blocked += $site.Name }
    }
    if ($blocked.Count) {
        Stop-Install -Code '1-6' -Message "Не открываются сайты: $($blocked -join '; ')." -Fix @(
            'Проверьте, что интернет вообще работает: откройте в браузере любой сайт.',
            'Если включён VPN, выключите его. Если выключен, попробуйте включить: часть этих сайтов бывает недоступна без него.',
            'Если стоит сторонний антивирус или фильтр рекламы, временно приостановите его.',
            'Попробуйте другой интернет, например раздачу с телефона.',
            'Повторите шаг.'
        )
    }
}

function Test-SmartAppControl {
    $policy = Get-ItemProperty -Path 'HKLM:\SYSTEM\CurrentControlSet\Control\CI\Policy' -Name 'VerifiedAndReputablePolicyState' -ErrorAction SilentlyContinue
    return ($null -ne $policy -and $policy.VerifiedAndReputablePolicyState -eq 1)
}
