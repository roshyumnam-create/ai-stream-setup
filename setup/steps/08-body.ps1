# Шаг 8. Замена тела (по желанию). Лицо и голос работают и без неё.

function Show-BodyIntro {
    Write-Host ''
    Write-Info 'Что это даёт: в кадре меняются не только лицо, но и одежда, волосы и фигура.'
    Write-Host ''
    Write-Info 'Что нужно знать, прежде чем соглашаться:'
    Write-Numbered @(
        'Компьютер: нужно 64 ГБ оперативной памяти и 85 ГБ свободного места на диске с набором.',
        'Установка: скачается около 60 ГБ, это 1-3 часа. Скорее всего, понадобится одна перезагрузка.',
        'ИИ-чат: во время стрима с заменой тела он работать не будет, не хватит видеопамяти.',
        'Картинка: 840 на 480 точек, задержка около секунды, иногда лёгкое дрожание.',
        'Это самая новая часть набора. Если что-то не заработает, лицо и голос это не затронет.'
    )
    Write-Host ''
    Write-Info 'Windows останется обычной Windows: движок работает в её встроенном компоненте (WSL2), незаметно для вас.'
}

function Test-BodyResource {
    # $true, если компьютер подходит. $false, если человек решил пропустить.
    $ram = [int][math]::Round((Get-CimInstance Win32_ComputerSystem).TotalPhysicalMemory / 1GB)
    if ($ram -lt 46) {
        Write-Bad "Оперативной памяти $ram ГБ, а нужно 64 ГБ. На этом компьютере замена тела работать не сможет."
        return $false
    }
    if ($ram -lt 60) {
        Write-Note "Оперативной памяти $ram ГБ, а рекомендуется 64 ГБ. Может не хватить."
        if (-not (Read-YesNo 'Всё равно попробовать?' -Default $false)) { return $false }
    }
    else { Write-Ok "Оперативная память: $ram ГБ" }

    # Память вместе с файлом подкачки: движку на загрузке нужно около 75 ГБ.
    $commit = [int][math]::Round((Get-CimInstance Win32_OperatingSystem).TotalVirtualMemorySize / 1MB)
    if ($commit -lt 80) {
        Write-Note "Память вместе с файлом подкачки: $commit ГБ. Windows обычно сама увеличивает подкачку, но если она отключена, движок не запустится."
        Write-Info 'Как проверить: ИНСТРУКЦИЯ.html, раздел "Ошибка 9-7", пункт про файл подкачки.'
    }

    if (Test-BodyBuilt) { return $true }
    $free = Get-FreeGb $script:P.Root
    if ($free -lt 85) {
        $drive = [IO.Path]::GetPathRoot($script:P.Root)
        Stop-Install -Code '8-1' -Message "Мало места на диске ${drive} Свободно $free ГБ, а для замены тела нужно 85 ГБ." -Fix @(
            'Очистите Корзину. Параметры -> Система -> Память -> Временные файлы: удалите ненужное.',
            'Удалите или перенесите на другой диск большие игры и видео.',
            'Повторите шаг. Не хотите освобождать место? Повторите шаг и ответьте "Нет": лицо и голос работают и без этого.'
        )
    }
    Write-Ok "Свободно на диске: $free ГБ"
    return $true
}

function Install-BodyEngine {
    Write-Sub '8.2  Движок замены тела (около 60 ГБ, 1-3 часа)'
    if (Test-BodyBuilt) { Write-Ok 'Движок уже установлен'; Copy-BodyFile; return }
    Copy-BodyFile
    Write-Info 'Пойдут строки на русском и английском. Иногда окно замирает на 10-20 минут: это нормально.'
    $env:WSL_UTF8 = '1'
    Invoke-Native -File (Get-WslExe) -Arguments @('-d', $script:BodyDistro, '-u', 'root', '--cd', '/', '--exec', 'bash', '/opt/aistream/bin/build.sh') -Code '8-3' -What 'Не удалось установить движок замены тела' -Retries 2 -Fix @(
        'Проверьте, что в браузере открываются huggingface.co и github.com. Если нет, попробуйте VPN.',
        'Если выше написано AIS_ERROR_GPU, обновите драйвер NVIDIA с сайта nvidia.com и перезагрузите компьютер.',
        'Повторите шаг: уже скачанное сохранилось.',
        'Не получается? Повторите шаг и ответьте "Нет": лицо и голос работают и без этого.'
    )
    if (-not (Test-BodyBuilt)) {
        Stop-Install -Code '8-3' -Message 'Установка движка тела закончилась не до конца.' -Fix @('Повторите шаг: готовое повторно не скачивается.', 'Не помогло? Пришлите нам логи (3_Collect_Logs.bat).')
    }
    Write-Ok 'Движок замены тела установлен'
}

function Install-BodyBridge {
    Write-Sub '8.3  Мост между камерой, движком и OBS'
    Invoke-Pip -Python $script:P.PyDlc -Arguments @('install', 'websockets>=14,<18', 'pyvirtualcam==0.15.0', '--index-url', $script:Cfg.PypiIndex) -Code '8-4' -What 'Не удалось установить мост замены тела' -LogName 'pip-dlc.log'
    Set-PythonEnv
    $probe = Invoke-NativeText $script:P.PyDlc @('-c', 'import websockets, pyvirtualcam, opennsfw2')
    if ($probe.Code -ne 0) {
        Stop-Install -Code '8-4' -Message "Мост установился, но не запускается: $(@($probe.Lines)[-1])" -Fix @('Перезагрузите компьютер и повторите шаг.', 'Не помогло? Пришлите нам логи (3_Collect_Logs.bat).')
    }
    Write-Ok 'Мост установлен'
}

function Invoke-StepBody {
    Write-StepIntro -Number '8' -Total 9 -Title 'Замена тела (по желанию)' -Time 'пропустить - сразу, поставить - 1-3 часа' -What @(
        'Могу добавить замену тела: одежды, волос и фигуры. Это необязательно.'
    ) -Do @('Прочитайте и ответьте на один вопрос. Не уверены? Выбирайте "Нет": включить можно в любой момент.')

    # Сразу после перезагрузки не переспрашиваем. Во всех остальных случаях спрашиваем: если установка
    # тела не получается, человек должен иметь возможность ответить "Нет" и закончить без неё.
    $afterReboot = [bool](Get-Setting 'bodyAfterReboot' $false)
    Set-Setting 'bodyAfterReboot' $false
    if (-not $afterReboot) {
        $was = [bool](Get-Setting 'bodyEnabled' $false)
        $started = ([string](Get-Setting 'bodyChoice' '') -eq 'yes')
        if (-not ($was -or $started)) { Show-BodyIntro }
        $question = 'Включить замену тела?'
        if ($started) { $question = 'Продолжить установку замены тела? ("Нет" - закончить без неё)' }
        if ($was) { $question = 'Замена тела сейчас включена. Оставить?' }
        if (-not (Read-YesNo $question -Default ($was -or $started))) {
            Set-Setting 'bodyChoice' 'no'
            Set-Setting 'bodyEnabled' $false
            Write-Ok 'Хорошо, без замены тела.'
            if (Test-BodyDistro) {
                if (Read-YesNo 'Удалить уже скачанный движок тела? Освободится до 80 ГБ' -Default $false) { Remove-BodyDistro; Write-Ok 'Удалил' }
            }
            return
        }
        Set-Setting 'bodyChoice' 'yes'
    }

    if (-not (Test-BodyResource)) {
        Set-Setting 'bodyChoice' 'no'
        Set-Setting 'bodyEnabled' $false
        Write-Ok 'Пропускаю замену тела. Лицо и голос будут работать.'
        return
    }

    Write-Sub '8.1  Готовлю Windows'
    if (-not (Enable-Wsl)) {
        Set-Setting 'bodyAfterReboot' $true
        Invoke-Reboot
    }
    Install-BodyDistro
    Install-BodyEngine
    Install-BodyBridge

    Write-Sub '8.4  Камера и образ'
    Select-BodyCamera
    Initialize-BodyLook
    Select-BodyLook
    Set-Setting 'bodyEnabled' $true
    Set-Setting 'bodyChoice' ''
}
