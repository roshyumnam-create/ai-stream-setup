# Шаг 9. Ярлыки и итоговая проверка.

$script:ResumeShortcut = 'Продолжить установку ИИ-стрима'

function New-DesktopShortcut {
    # Ярлык сначала создаётся с английским именем, потом переименовывается: иначе на Windows
    # с нерусской кодовой страницей русское имя не сохраняется.
    param([string]$Name, [string]$Target, [string]$Icon, [string]$Folder = [Environment]::GetFolderPath('Desktop'))
    New-Folder @($Folder, $script:P.State)
    $temp = Join-Path $script:P.State 'shortcut.lnk'
    Remove-Item -LiteralPath $temp -Force -ErrorAction SilentlyContinue
    $shell = New-Object -ComObject WScript.Shell
    $link = $shell.CreateShortcut($temp)
    $link.TargetPath = $Target
    $link.WorkingDirectory = Split-Path -Parent $Target
    if ($Icon) { $link.IconLocation = "$env:SystemRoot\System32\$Icon" }
    $link.Save()
    Move-Item -LiteralPath $temp -Destination (Join-Path $Folder "$Name.lnk") -Force
}

function Install-Shortcut {
    $desktop = [Environment]::GetFolderPath('Desktop')
    $folder = Join-Path $desktop 'ИИ-стрим'
    $items = @(
        @{ Name = '1. Начать стрим'; File = 'Start_Stream.bat'; Icon = 'shell32.dll,137' }
        @{ Name = '2. Замена лица'; File = 'Start_FaceSwap.bat'; Icon = 'imageres.dll,208' }
        @{ Name = '3. Голос'; File = 'Start_Voice.bat'; Icon = 'mmres.dll,0' }
        @{ Name = '4. ИИ-чат'; File = 'Start_LLM.bat'; Icon = 'shell32.dll,23' }
        @{ Name = '5. Обучить голос'; File = 'Train_Voice.bat'; Icon = 'mmres.dll,4' }
        @{ Name = '6. Настройки голоса (микрофон, высота)'; File = 'Voice_Settings.bat'; Icon = 'shell32.dll,21' }
    )
    if (Get-Setting 'bodyEnabled' $false) {
        $items += @{ Name = '7. Замена тела (и выбор образа)'; File = 'Start_Body.bat'; Icon = 'imageres.dll,109' }
    }
    $items += @(
        @{ Name = 'Проверка, всё ли работает'; File = '2_Check.bat'; Icon = 'shell32.dll,77' }
        @{ Name = 'Собрать логи для помощи'; File = '3_Collect_Logs.bat'; Icon = 'shell32.dll,54' }
        @{ Name = 'Мастер установки'; File = '1_Install.bat'; Icon = 'shell32.dll,162' }
    )
    $links = @($items | ForEach-Object { @{ Name = $_.Name; Target = (Join-Path $script:P.Root $_.File); Icon = $_.Icon; Folder = $folder } })
    # У ярлыка не может быть русского пути, если кодовая страница Windows не русская. Поэтому у инструкции есть
    # копия с английским именем.
    $manual = Join-Path $script:P.Root 'manual.html'
    if (Test-Path -LiteralPath $script:P.Manual) { Copy-Item -LiteralPath $script:P.Manual -Destination $manual -Force }
    New-Folder @($script:P.Faces, $script:P.Dataset)
    $links += @{ Name = 'ИНСТРУКЦИЯ'; Target = $manual; Icon = 'shell32.dll,221'; Folder = $folder }
    $links += @{ Name = 'Папка с фото лиц'; Target = $script:P.Faces; Icon = 'shell32.dll,3'; Folder = $folder }
    $links += @{ Name = 'Папка для записей голоса'; Target = $script:P.Dataset; Icon = 'shell32.dll,3'; Folder = $folder }
    $links += @{ Name = 'ИИ-стрим - начать'; Target = (Join-Path $script:P.Root 'Start_Stream.bat'); Icon = 'shell32.dll,137'; Folder = $desktop }
    $links += @{ Name = 'ИИ-стрим - ИНСТРУКЦИЯ'; Target = $manual; Icon = 'shell32.dll,221'; Folder = $desktop }
    foreach ($link in $links) {
        # Один неудачный ярлык не должен мешать остальным.
        try { New-DesktopShortcut @link }
        catch { Write-Note "Ярлык '$($link.Name)' не создался: $($_.Exception.Message)" }
    }
    if (-not (Get-Setting 'bodyEnabled' $false)) { Remove-Item -LiteralPath (Join-Path $folder '7. Замена тела (и выбор образа).lnk') -Force -ErrorAction SilentlyContinue }
    Remove-Item -LiteralPath (Join-Path $desktop "$($script:ResumeShortcut).lnk") -Force -ErrorAction SilentlyContinue
}

function Clear-InstallTemp {
    # Скачанные архивы библиотек больше не нужны: освобождаем около 8 ГБ.
    if (Test-Path -LiteralPath $script:P.Tmp) {
        Remove-Item -LiteralPath $script:P.Tmp -Recurse -Force -ErrorAction SilentlyContinue
        New-Folder $script:P.Tmp
    }
}

function Invoke-StepFinish {
    Write-StepIntro -Number '9' -Total 9 -Title 'Ярлыки и проверка' -Time '2-10 минут' -What @(
        'Сделаю ярлыки на рабочем столе и проверю, что всё работает.'
    ) -See @('Список проверок: зелёное [ ОК ] - хорошо, красное [НЕТ] - нужно исправить.', 'Проверка видеокарты в первый раз может думать до 10 минут: видеокарта готовит свой кэш.') -Do @('Подождите.')

    try {
        Install-Shortcut
        Write-Ok 'Ярлыки на рабочем столе созданы: папка "ИИ-стрим"'
    }
    catch { Write-Note "Ярлыки создать не удалось ($($_.Exception.Message)). Запускайте файлы прямо из папки $($script:P.Root)" }

    & (Join-Path $script:P.Setup 'check.ps1') -FromInstaller
    if ($LASTEXITCODE -ne 0) {
        Stop-Install -Code '9-9' -Message "Итоговая проверка нашла проблемы: $LASTEXITCODE шт. Они отмечены выше красным [НЕТ]." -Fix @(
            'Под каждой красной строкой написано, что сделать. Сделайте это.',
            'Выберите ниже "Попробовать ещё раз".',
            'Если не получается, запустите 3_Collect_Logs.bat и пришлите нам архив с рабочего стола.'
        )
    }
    Clear-InstallTemp
}

function Show-FinalScreen {
    Write-Title 'ГОТОВО! Установка завершена' 'Green'
    Write-Info 'Что делать дальше, по порядку:'
    Write-Host ''
    $steps = @('Положите фото лица персонажа в папку "ИИ-стрим" -> "Папка с фото лиц" на рабочем столе.')
    if (-not @(Get-VoiceModelList).Count) {
        $steps += 'Обучите голос: рабочий стол -> "ИИ-стрим" -> "5. Обучить голос". Это один раз, 30-90 минут.'
    }
    $steps += @(
        'Запустите рабочий стол -> "ИИ-стрим - начать". На вопрос "Запускаете впервые?" ответьте "Да": вас проведут по всем настройкам.',
        'Первый запуск замены лица долгий, до 10 минут: видеокарта готовит свой кэш. Дальше будет быстро.'
    )
    if (Get-Setting 'bodyEnabled' $false) {
        $steps += 'Замена тела включена. В самый первый раз она готовится до 25 минут, потом 1-3 минуты.'
    }
    Write-Numbered $steps
    Write-Host ''
    Write-Info 'Подробная инструкция с картинками: рабочий стол -> "ИИ-стрим - ИНСТРУКЦИЯ". Сейчас она откроется.'
    Write-Info "Всё установлено в папку $($script:P.Root). Скачанный ZIP-архив можно удалить."
    Open-ForUser $script:P.Manual
}
