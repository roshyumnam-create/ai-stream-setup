# Шаг 3. Виртуальный аудиокабель VB-CABLE.

function Register-ResumeAfterReboot {
    # Одноразовый запуск мастера после следующего входа в Windows.
    $key = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\RunOnce'
    if (-not (Test-Path $key)) { $null = New-Item -Path $key -Force }
    $bat = Join-Path $script:P.Root '1_Install.bat'
    Set-ItemProperty -Path $key -Name 'AIStreamSetup' -Value "cmd.exe /c `"$bat`""
}

function Invoke-Reboot {
    Register-ResumeAfterReboot
    try { New-DesktopShortcut -Name $script:ResumeShortcut -Target (Join-Path $script:P.Root '1_Install.bat') -Icon 'shell32.dll,238' }
    catch { Write-Dim "Ярлык не создан: $_" }
    Write-Host ''
    Write-Note 'Сохраните открытые документы в других программах. Компьютер сейчас перезагрузится.'
    Write-Info 'После входа в Windows мастер откроется сам. Windows спросит разрешение: нажмите "Да".'
    Write-Info "Если мастер сам не открылся, запустите на рабочем столе ярлык ""$($script:ResumeShortcut)""."
    Wait-Enter 'Нажмите Enter, чтобы перезагрузить компьютер'
    Restart-Computer -Force
    # Окно должно дождаться выключения и не пойти дальше.
    Start-Sleep -Seconds 300
}

function Show-CableGuide {
    Write-Host ''
    Write-Info 'Как поставить VB-CABLE (3 минуты):'
    Write-Numbered @(
        'В браузере откроется сайт vb-audio.com. Под надписью VB-CABLE Virtual Audio Device нажмите "Download" со значком Windows.',
        'Скачается файл VBCABLE_Driver_Pack....zip. Откройте папку "Загрузки" (клавиши Win+E, слева "Загрузки").',
        'Нажмите на этот файл ПРАВОЙ кнопкой мыши -> "Извлечь все..." -> "Извлечь". Без распаковки установка не сработает!',
        'В открывшейся папке найдите VBCABLE_Setup_x64 (именно с "x64"). ПРАВОЙ кнопкой -> "Запуск от имени администратора" -> "Да".',
        'В маленьком окне нажмите кнопку "Install Driver".',
        'Если Windows спросит "Установить программное обеспечение для данного устройства?", нажмите "Установить".',
        'Появится сообщение "Installation Complete and Successful". Нажмите OK.',
        'Вернитесь в это окно.'
    )
}

function Show-CableDefaultSoundNote {
    Write-Host ''
    Write-Note 'Важно! После установки кабеля Windows часто переключает на него весь звук, и колонки замолкают.'
    Write-Info 'Если пропал звук: нажмите на значок динамика справа внизу экрана, затем на стрелочку рядом'
    Write-Info 'с громкостью, и выберите свои колонки или наушники (НЕ "CABLE Input").'
    Write-Info 'Так же с микрофоном: Параметры -> Система -> Звук -> Ввод -> ваш микрофон (НЕ "CABLE Output").'
}

function Invoke-StepCable {
    Write-StepIntro -Number '3' -Total 8 -Title 'Виртуальный аудиокабель' -Time '3-5 минут' -What @(
        'Поставим бесплатную программу VB-CABLE. Это "невидимый провод" внутри компьютера:',
        'по нему изменённый голос попадёт из программы голоса в OBS.'
    ) -Do @('Этот шаг нужно сделать руками. Я подскажу каждое нажатие.')

    if (Test-CableInstalled) {
        Set-Setting 'audioMode' 'cable'
        Write-Ok 'VB-CABLE уже установлен'
        return
    }

    $pick = Read-Menu -Question 'Как будем передавать голос в OBS?' -Options @(
        'Через VB-CABLE: надёжно, работает с любыми программами',
        'Без VB-CABLE: OBS сам заберёт звук у программы голоса (если не хотите ставить драйвер)'
    ) -Default 1
    if ($pick -eq 2) {
        Set-Setting 'audioMode' 'app'
        Write-Ok 'Хорошо, обойдёмся без кабеля. Как настроить OBS: ИНСТРУКЦИЯ.html, раздел "Звук без VB-CABLE".'
        return
    }

    Show-CableGuide
    Wait-Enter 'Нажмите Enter, чтобы открыть сайт VB-CABLE'
    Open-ForUser $script:Cfg.CableUrl
    Wait-Enter 'Когда увидите "Installation Complete", нажмите Enter'

    while ($true) {
        Write-Sub 'Ищу кабель'
        if (Test-CableInstalled) {
            Set-Setting 'audioMode' 'cable'
            Write-Ok 'VB-CABLE установлен и виден системе'
            Show-CableDefaultSoundNote
            Wait-Enter
            return
        }
        Write-Bad 'Пока не вижу устройств CABLE Input и CABLE Output.'
        $next = Read-Menu -Question 'Что делаем?' -Options @(
            'Перезагрузить компьютер (после установки кабеля это часто нужно), мастер продолжит сам',
            'Проверить ещё раз',
            'Показать инструкцию и сайт ещё раз',
            'Обойтись без кабеля'
        ) -Default 1
        if ($next -eq 1) { Invoke-Reboot }
        if ($next -eq 3) {
            Show-CableGuide
            Open-ForUser $script:Cfg.CableUrl
            Wait-Enter 'Когда увидите "Installation Complete", нажмите Enter'
        }
        if ($next -eq 4) {
            Set-Setting 'audioMode' 'app'
            Write-Ok 'Хорошо, обойдёмся без кабеля.'
            return
        }
    }
}
