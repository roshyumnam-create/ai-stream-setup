# Движок замены тела живёт в WSL2 - встроенном компоненте Windows. Человек его не видит.
# Подключается после common.ps1.
#
# Для движка создаётся своя, отдельная среда "AIStream-Body" в папке набора (на том же диске).
# Другие среды WSL, если они у человека есть, не затрагиваются.

$script:BodyDistro = 'AIStream-Body'
$script:BodyPort = 8790
$script:BodyImageUrl = 'https://cloud-images.ubuntu.com/wsl/releases/24.04/current/ubuntu-noble-wsl-amd64-wsl.rootfs.tar.gz'

function Get-WslExe { return (Join-Path $env:SystemRoot 'System32\wsl.exe') }

function Invoke-Wsl {
    # Тихий вызов wsl.exe. WSL_UTF8 нужен, иначе он отвечает в UTF-16 и текст не разобрать.
    param([string[]]$Arguments)
    $env:WSL_UTF8 = '1'
    if (-not (Test-Path -LiteralPath (Get-WslExe))) { return [pscustomobject]@{ Code = -1; Text = 'wsl.exe не найден'; Lines = @() } }
    $result = Invoke-NativeText (Get-WslExe) $Arguments
    return [pscustomobject]@{ Code = $result.Code; Text = ($result.Text -replace "`0", ''); Lines = @($result.Lines | ForEach-Object { $_ -replace "`0", '' }) }
}

function Test-WslReady {
    # Сам wsl.exe может быть на месте, а нужный ему компонент Windows - ещё выключен. Проверяем оба.
    if ((Invoke-Wsl @('--status')).Code -ne 0) { return $false }
    $feature = Get-CimInstance Win32_OptionalFeature -Filter "Name='VirtualMachinePlatform'" -ErrorAction SilentlyContinue
    return (-not $feature -or $feature.InstallState -eq 1)
}

function Test-BodyDistro {
    $list = Invoke-Wsl @('--list', '--quiet')
    if ($list.Code -ne 0) { return $false }
    return (@($list.Text -split "`r?`n" | ForEach-Object { $_.Trim() }) -contains $script:BodyDistro)
}

function Invoke-BodyShell {
    # Команда внутри среды движка. Двойных кавычек в ней быть не должно: PowerShell 5.1 их теряет.
    param([Parameter(Mandatory)][string]$Command)
    return (Invoke-Wsl @('-d', $script:BodyDistro, '-u', 'root', '--cd', '/', '--exec', 'bash', '-c', $Command))
}

function ConvertTo-WslPath {
    param([Parameter(Mandatory)][string]$Path)
    return '/mnt/' + $Path.Substring(0, 1).ToLowerInvariant() + ($Path.Substring(2) -replace '\\', '/')
}

function Test-BodyBuilt {
    if (-not (Test-BodyDistro)) { return $false }
    return ((Invoke-BodyShell 'test -f /opt/aistream/stamps/BUILD_OK').Code -eq 0)
}

function Test-VirtualizationOn {
    # Если Windows уже работает поверх гипервизора, флаг процессора недоступен, но виртуализация точно включена.
    $system = Get-CimInstance Win32_ComputerSystem
    if ($system.HypervisorPresent) { return $true }
    return [bool](@(Get-CimInstance Win32_Processor)[0].VirtualizationFirmwareEnabled)
}

function Stop-ForBios {
    Stop-Install -Code '8-2' -Message 'В настройках компьютера (BIOS) выключена виртуализация, а без неё замена тела не работает.' -Fix @(
        'Перезагрузите компьютер и сразу часто нажимайте клавишу Del (иногда F2, F10 или F12), пока не откроется BIOS.',
        'Найдите пункт "Intel Virtualization Technology", "VT-x" (Intel) или "SVM Mode" (AMD). Обычно он в разделе Advanced или CPU.',
        'Переключите его в Enabled. Нажмите F10 и подтвердите сохранение.',
        'Запустите 1_Install.bat ещё раз. Не получается? Повторите шаг и ответьте "Нет": лицо и голос работают и без этого.'
    )
}

function Enable-Wsl {
    # Включает WSL2. Возвращает $true, если готово, и $false, если нужна перезагрузка.
    if (-not (Test-VirtualizationOn)) { Stop-ForBios }
    if (Test-WslReady) { Set-Setting 'wslReboots' 0; return $true }
    $reboots = [int](Get-Setting 'wslReboots' 0)
    if ($reboots -ge 2) {
        Set-Setting 'wslReboots' 0
        Stop-Install -Code '8-2' -Message 'Компонент Windows "WSL2" не включился даже после перезагрузки.' -Fix @(
            'Откройте Параметры -> Центр обновления Windows и установите все обновления.',
            'Перезагрузите компьютер и снова запустите 1_Install.bat.',
            'Не получается? Повторите шаг и ответьте "Нет": лицо и голос работают и без этого.'
        )
    }
    Write-Info 'Включаю компонент Windows "WSL2" (скачается около 300 МБ, 2-5 минут).'
    $result = Invoke-Wsl @('--install', '--no-distribution')
    Write-Dim "wsl --install: код $($result.Code)"
    Set-Setting 'wslReboots' ($reboots + 1)
    return $false
}

function Install-BodyDistro {
    if (Test-BodyDistro) { Write-Ok 'Среда для движка уже есть'; return }
    $image = Join-Path $script:P.Tmp 'body-image.tar.gz'
    Get-RemoteFile -Url $script:BodyImageUrl -Path $image -Code '8-2' -What 'среда для движка тела (около 350 МБ)'
    $folder = Join-Path $script:P.Root 'wsl'
    New-Folder $folder
    Write-Info 'Создаю среду для движка (1-2 минуты)'
    $result = Invoke-Wsl @('--import', $script:BodyDistro, $folder, $image, '--version', '2')
    Remove-Item -LiteralPath $image -Force -ErrorAction SilentlyContinue
    if (-not (Test-BodyDistro)) {
        if ($result.Text -match '0x80370102|0x80370114|HCS_E_HYPERV') { Stop-ForBios }
        Stop-Install -Code '8-2' -Message "Не удалось создать среду для движка тела: $($result.Text.Trim())" -Fix @(
            'Откройте Параметры -> Центр обновления Windows и установите все обновления.',
            'Перезагрузите компьютер и снова запустите 1_Install.bat.',
            'Не получается? Повторите шаг и ответьте "Нет": лицо и голос работают и без этого.'
        )
    }
    Write-Ok 'Среда для движка создана'
}

function Remove-BodyDistro {
    # Полностью удаляет среду движка вместе с моделями тела (около 80 ГБ).
    if (Test-BodyDistro) { $null = Invoke-Wsl @('--unregister', $script:BodyDistro) }
}

function Copy-BodyFile {
    # Кладёт в среду движка свежие скрипты и готовые колёса.
    $source = ConvertTo-WslPath (Join-Path $script:P.Setup 'wsl')
    $wheels = ConvertTo-WslPath (Join-Path $script:P.Wheels 'body')
    $result = Invoke-BodyShell "mkdir -p /opt/aistream/bin && cp -f '$source'/*.sh '$source'/*.py /opt/aistream/bin/ && sed -i 's/\r`$//' /opt/aistream/bin/*.sh && { [ ! -d '$wheels' ] || { mkdir -p /opt/aistream/bin/wheels && cp -f '$wheels'/*.whl /opt/aistream/bin/wheels/; }; }"
    if ($result.Code -ne 0) {
        Stop-Install -Code '8-2' -Message "Не удалось передать файлы движку: $($result.Text.Trim())" -Fix @('Перезагрузите компьютер и повторите шаг.')
    }
}

# --- Работающий движок -------------------------------------------------------

function Test-BodyServer {
    # Движок отвечает и уже загрузил модели.
    try {
        $answer = Invoke-RestMethod -Uri "http://127.0.0.1:$($script:BodyPort)/health" -TimeoutSec 5 -UseBasicParsing
        return ([bool]$answer.ok -and [bool]$answer.runtime_loaded)
    }
    catch { return $false }
}

function Stop-BodyServer {
    if (Test-BodyDistro) { $null = Invoke-Wsl @('--terminate', $script:BodyDistro) }
}
