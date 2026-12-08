# Шаг 5. RVC (замена голоса).

function Install-RvcPackage {
    # Отдельная функция: её же вызывает пробная установка в GitHub Actions.
    Write-Sub '5.1  Скачиваю исходники RVC'
    Install-SourceArchive -Url $script:Cfg.RvcUrl -Target $script:P.Rvc -KeyFile 'realtime_gui.py' -Name 'RVC' -Code '5-1'

    # Страницу обучения RVC по умолчанию показывает всей локальной сети. Оставляем только этому компьютеру.
    $webui = Join-Path $script:P.Rvc 'webui.py'
    $text = [IO.File]::ReadAllText($webui)
    if ($text.Contains('"0.0.0.0"')) {
        Write-Utf8File -Path $webui -Text ($text.Replace('"0.0.0.0"', '"127.0.0.1"'))
        Write-Ok 'Страница обучения будет доступна только с этого компьютера'
    }

    Write-Sub '5.2  Готовлю отдельное окружение Python'
    Install-Venv -Path $script:P.VenvRvc -Code '5-2'
    $python = $script:P.PyRvc

    Write-Sub '5.3  Библиотека нейросетей torch (если качалась на шаге 4, возьмётся с диска)'
    if (Test-PyCode $python "import torch, torchaudio; assert torch.__version__ == '$($script:Cfg.TorchVersion)'") { Write-Ok 'torch уже установлен' }
    else {
        Invoke-Pip -Python $python -Arguments @(
            'install', "torch==$($script:Cfg.TorchVersion)", "torchaudio==$($script:Cfg.AudioVersion)",
            '--index-url', $script:Cfg.TorchIndex, '--extra-index-url', $script:Cfg.PypiIndex
        ) -Code '5-3' -What 'Не удалось установить torch' -LogName 'pip-rvc.log'
        Write-Ok 'torch установлен'
    }

    Write-Sub '5.4  Остальные библиотеки (около 700 МБ)'
    # В файле проекта прописано китайское зеркало. Делаем копию без него и ставим с pypi.org.
    New-Folder $script:P.State
    $source = Join-Path $script:P.Rvc 'requirments_cu128_py312.txt'
    $copy = Join-Path $script:P.State 'rvc-requirements.txt'
    $lines = @([IO.File]::ReadAllLines($source) | Where-Object { $_ -notmatch '^\s*--' })
    Write-Utf8File -Path $copy -Text (($lines -join "`n") + "`n")
    Invoke-Pip -Python $python -Arguments @('install', '-r', $copy, '--index-url', $script:Cfg.PypiIndex) -Code '5-4' -What 'Не удалось установить библиотеки RVC' -LogName 'pip-rvc.log'
    $probe = Invoke-NativeText $python @('-c', 'import tkinter, FreeSimpleGUI, sounddevice, faiss, librosa, torchaudio, gradio, transformers, huggingface_hub, parselmouth')
    if ($probe.Code -ne 0) {
        Stop-Install -Code '5-4' -Message "Библиотеки установились, но не запускаются: $(@($probe.Lines)[-1])" -Fix @(
            'Закройте окно, перезагрузите компьютер и снова запустите 1_Install.bat.',
            'Если в тексте ошибки есть слова "Application Control" или "политика", прочитайте в инструкции раздел "Ошибка 1-7".',
            'Если не помогло, пришлите нам логи (3_Collect_Logs.bat).'
        )
    }
    Write-Ok 'Библиотеки установлены и запускаются'
}

function Install-RvcModel {
    Write-Sub '5.5  Базовые модели голоса (около 1,3 ГБ)'
    $bad = Test-ModelList (Get-RvcModelList)
    if ($bad.Count -eq 0) { Write-Ok 'Модели уже скачаны'; return }
    Set-PythonEnv
    Push-Location -LiteralPath $script:P.Rvc
    try {
        Invoke-Native -File $script:P.PyRvc -Arguments @((Join-Path $script:P.Py 'rvc_models.py')) -Code '5-5' -What 'Не удалось скачать базовые модели голоса' -Retries 2 -Fix @(
            'Проверьте, открывается ли в браузере сайт https://huggingface.co',
            'Если не открывается, попробуйте VPN или другой интернет.',
            'Повторите шаг: скачанное заново качаться не будет.'
        )
    }
    finally { Pop-Location }
    $bad = Test-ModelList (Get-RvcModelList)
    if ($bad.Count) { Stop-Install -Code '5-5' -Message "Скачались не все модели: $($bad -join ', ')." -Fix @('Повторите шаг: недостающее докачается.') }
    Write-Ok 'Модели скачаны'
}

function Invoke-StepRvc {
    Write-StepIntro -Number '5' -Total 9 -Title 'Замена голоса (RVC)' -Time '10-30 минут' -What @(
        'Скачаю программу замены голоса, её библиотеки и базовые модели.'
    ) -See @('То же, что на прошлом шаге: английские строки и полосы загрузки.') -Do @('Ничего. Не закрывайте это окно.')

    Install-RvcPackage
    Install-RvcModel
    # Папка для записей голоса. Посторонних файлов в ней быть не должно: обучение читает всё подряд.
    New-Folder $script:P.Dataset
}
