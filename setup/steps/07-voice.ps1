# Шаг 7. Настройка голоса.

function Invoke-StepVoice {
    Write-StepIntro -Number '7' -Total 8 -Title 'Настройка голоса' -Time '2-3 минуты' -What @(
        'Выберем микрофон, проверим, что он вас слышит, и запишем настройки в программу голоса.'
    ) -Do @('Подключите микрофон или гарнитуру, если ещё не подключили.', 'Закройте Discord, Zoom и другие программы, которые занимают микрофон.')
    Wait-Enter 'Когда микрофон подключён, нажмите Enter'

    # Пример настроек из архива RVC заменяем своими: в нём чужие устройства.
    if (-not (Get-Setting 'voiceConfigCreated' $false)) {
        Set-VoiceConfig -Values @{ pth_path = ''; index_path = '' } -Fresh
        Set-Setting 'voiceConfigCreated' $true
    }
    Select-AudioDevice
    Select-Pitch
    $null = Select-VoiceModel
}
