# Шаг 6. Локальная языковая модель (ИИ-чат) в Ollama.

function Initialize-OllamaFolder {
    # Модели Ollama большие (18-41 ГБ) и по умолчанию лежат на диске C: в папке пользователя.
    # Переносим их к набору, если он на другом диске или в имени пользователя есть русские буквы.
    if ([Environment]::GetEnvironmentVariable('OLLAMA_MODELS', 'User')) { return }
    $home1 = Join-Path $env:USERPROFILE '.ollama'
    $sameDrive = [IO.Path]::GetPathRoot($script:P.Root) -ieq [IO.Path]::GetPathRoot($home1)
    if ($sameDrive -and (Test-AsciiText $home1)) { return }
    $folder = Join-Path $script:P.Root 'ollama-models'
    New-Folder $folder
    [Environment]::SetEnvironmentVariable('OLLAMA_MODELS', $folder, 'User')
    $env:OLLAMA_MODELS = $folder
    Write-Info "Модели ИИ-чата будут лежать в $folder"
    # Новую папку Ollama увидит только после перезапуска.
    Get-Process -Name 'ollama app', 'ollama' -ErrorAction SilentlyContinue | Stop-Process -Force -ErrorAction SilentlyContinue
    Start-Sleep -Seconds 3
}

function Install-LlmModel {
    param([string]$Tag, [string]$Alias, [int]$Context, [string]$Size)
    $name = "$($script:Cfg.LlmRepo):$Tag"
    $exe = Find-Ollama
    if (Test-OllamaModel $name) { Write-Ok "$Tag уже скачана" }
    else {
        Write-Sub "Скачиваю модель $Tag ($Size). Если оборвётся, продолжит с того же места"
        Invoke-Native -File $exe -Arguments @('pull', $name) -Code '6-2' -What 'Не удалось скачать модель ИИ-чата' -Retries 5 -Fix @(
            'Проверьте интернет и свободное место на диске.',
            'Повторите шаг: уже скачанное сохранится.',
            'Если сайт ollama.com не открывается в браузере, попробуйте VPN.'
        )
        if (-not (Test-OllamaModel $name)) {
            Stop-Install -Code '6-3' -Message 'Модель скачалась, но Ollama её не видит.' -Fix @('Перезагрузите компьютер и повторите шаг.')
        }
        Write-Ok "$Tag скачана"
    }

    # Короткое имя и ограниченный контекст. Контекст - это "память разговора": чем он больше, тем
    # больше занимает видеопамяти, а во время стрима её нужно оставить лицу и голосу.
    if (-not (Test-OllamaModel $Alias)) {
        $modelfile = Join-Path $script:P.State "Modelfile-$Alias"
        Write-Utf8File -Path $modelfile -Text "FROM $name`nPARAMETER num_ctx $Context`n"
        $made = Invoke-NativeText $exe @('create', $Alias, '-f', $modelfile)
        if ($made.Code -eq 0 -and (Test-OllamaModel $Alias)) { Write-Ok "В списке моделей она называется: $Alias" }
        else {
            Write-Note "Короткое имя создать не удалось. В списке моделей ищите: $name"
            Write-Dim $made.Text
        }
    }
}

function Invoke-StepLlm {
    Write-StepIntro -Number '6' -Total 8 -Title 'ИИ-чат (языковая модель)' -Time '15-60 минут, зависит от интернета' -What @(
        'Скачаю модель ИИ-чата. Она работает на вашем компьютере, без интернета.'
    ) -See @('Полоса загрузки "pulling ..." с процентами.') -Do @('Ответьте на один вопрос и подождите.')

    Write-Info 'У видеокарты 32 ГБ памяти. Лицо, голос и OBS занимают 6-10 ГБ, остальное достаётся чату.'
    $pick = Read-Menu -Question 'Когда вы будете пользоваться ИИ-чатом?' -Options @(
        'Во время стрима: модель поменьше, 18 ГБ. Подойдёт и без стрима',
        'Только когда стрим НЕ идёт: модель умнее, 23 ГБ. Во время стрима она не поместится',
        'И так, и так: скачаю обе, 41 ГБ'
    ) -Default 1

    Initialize-OllamaFolder
    Write-Sub 'Запускаю Ollama'
    if (-not (Start-OllamaServer)) {
        Stop-Install -Code '6-1' -Message 'Программа Ollama не запускается.' -Fix @(
            'Нажмите "Пуск", введите Ollama и откройте её. Рядом с часами появится значок с ламой.',
            'Повторите шаг.',
            'Если не помогло, перезагрузите компьютер и снова запустите 1_Install.bat.'
        )
    }
    Write-Ok 'Ollama работает'

    $tags = @()
    if ($pick -ne 2) {
        Install-LlmModel -Tag $script:Cfg.LlmTagStream -Alias $script:Cfg.LlmAliasStream -Context 8192 -Size '18 ГБ'
        $tags += $script:Cfg.LlmTagStream
    }
    if ($pick -ne 1) {
        Install-LlmModel -Tag $script:Cfg.LlmTagMax -Alias $script:Cfg.LlmAliasMax -Context 16384 -Size '23 ГБ'
        $tags += $script:Cfg.LlmTagMax
    }
    Set-Setting 'llmTags' $tags
}
