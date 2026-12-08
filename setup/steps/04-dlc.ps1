# Шаг 4. Deep-Live-Cam (замена лица).

function Test-Insightface {
    return (Test-PyCode $script:P.PyDlc "import insightface; from insightface.app import FaceAnalysis; assert insightface.__version__ == '0.7.3'")
}

function Find-InsightfaceWheel {
    $wheel = @(Get-ChildItem -LiteralPath $script:P.Wheels -Filter 'insightface-0.7.3-cp312-*win_amd64.whl' -ErrorAction SilentlyContinue)
    if ($wheel.Count) { return $wheel[0].FullName }
    return $null
}

function Test-BuildTool {
    $vswhere = Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio\Installer\vswhere.exe'
    if (-not (Test-Path -LiteralPath $vswhere)) { return $false }
    $found = Invoke-NativeText $vswhere @('-products', '*', '-requires', 'Microsoft.VisualStudio.Component.VC.Tools.x86.x64', '-property', 'installationPath')
    return ($found.Code -eq 0 -and $found.Text.Trim() -ne '')
}

function Install-InsightfaceFromSource {
    # Запасной путь: готового колеса нет, собираем на месте. Нужны Microsoft Build Tools (около 7 ГБ).
    param([string]$Python)
    Write-Note 'Готовой сборки insightface нет, соберу её прямо здесь. Это добавит 15-30 минут.'
    if (-not (Test-BuildTool)) {
        Write-Sub 'Ставлю Microsoft Build Tools (около 7 ГБ, окно может долго молчать)'
        Invoke-Winget -Id 'Microsoft.VisualStudio.2022.BuildTools' -Extra @('--override', '--wait --quiet --norestart --add Microsoft.VisualStudio.Workload.VCTools --includeRecommended')
        if (-not (Test-BuildTool)) {
            Stop-Install -Code '4-4' -Message 'Не удалось поставить Microsoft Build Tools.' -Fix @(
                'Откройте https://visualstudio.microsoft.com/ru/visual-cpp-build-tools/ и нажмите "Скачать Build Tools".',
                'Запустите скачанный файл, поставьте галочку "Разработка классических приложений на C++" и нажмите "Установить".',
                'Перезагрузите компьютер и снова запустите 1_Install.bat.'
            )
        }
    }
    Invoke-Pip -Python $Python -Arguments @('install', 'numpy>=2.0,<3', 'cython', 'setuptools', 'wheel') -Code '4-4' -What 'Не удалось подготовить сборку insightface' -LogName 'pip-dlc.log'
    Invoke-Pip -Python $Python -Arguments @('wheel', 'insightface==0.7.3', '--no-build-isolation', '--no-deps', '-w', $script:P.Wheels) -Code '4-4' -What 'Не удалось собрать insightface' -LogName 'pip-dlc.log' -Retries 1
}

function Install-DlcPackage {
    # Отдельная функция: её же вызывает пробная установка в GitHub Actions.
    Write-Sub '4.1  Скачиваю исходники Deep-Live-Cam (около 70 МБ)'
    Install-SourceArchive -Url $script:Cfg.DlcUrl -Target $script:P.Dlc -KeyFile 'run.py' -Name 'Deep-Live-Cam' -Code '4-1'

    Write-Sub '4.2  Готовлю отдельное окружение Python'
    Install-Venv -Path $script:P.VenvDlc -Code '4-2'
    $python = $script:P.PyDlc

    Write-Sub '4.3  Библиотека нейросетей torch (около 3,3 ГБ: самая долгая загрузка на этом шаге)'
    if (Test-PyCode $python "import torch, torchvision; assert torch.__version__ == '$($script:Cfg.TorchVersion)'") { Write-Ok 'torch уже установлен' }
    else {
        Invoke-Pip -Python $python -Arguments @(
            'install', "torch==$($script:Cfg.TorchVersion)", "torchvision==$($script:Cfg.VisionVersion)",
            '--index-url', $script:Cfg.TorchIndex, '--extra-index-url', $script:Cfg.PypiIndex
        ) -Code '4-3' -What 'Не удалось установить torch' -LogName 'pip-dlc.log'
        Write-Ok 'torch установлен'
    }

    Write-Sub '4.4  Поиск лиц insightface'
    if (Test-Insightface) { Write-Ok 'insightface уже установлен' }
    else {
        if (-not (Find-InsightfaceWheel)) { Install-InsightfaceFromSource -Python $python }
        $wheel = Find-InsightfaceWheel
        if (-not $wheel) { Stop-Install -Code '4-4' -Message 'Сборка insightface не появилась в папке wheels.' -Fix @('Пришлите нам логи (3_Collect_Logs.bat).') }
        Invoke-Pip -Python $python -Arguments @('install', $wheel, 'numpy>=2.0,<3') -Code '4-4' -What 'Не удалось установить insightface' -LogName 'pip-dlc.log'
        Write-Ok 'insightface установлен'
    }

    Write-Sub '4.5  Остальные библиотеки (около 2 ГБ)'
    Invoke-Pip -Python $python -Arguments @(
        'install', '-r', (Join-Path $script:P.Dlc 'requirements.txt'),
        "onnxruntime-gpu[cuda,cudnn]==$($script:Cfg.OrtVersion)",
        '-c', (Join-Path $script:P.Setup 'constraints-dlc.txt'), '--index-url', $script:Cfg.PypiIndex
    ) -Code '4-5' -What 'Не удалось установить библиотеки Deep-Live-Cam' -LogName 'pip-dlc.log'
    $probe = Invoke-NativeText $python @('-c', 'import cv2, insightface, onnxruntime, PySide6.QtWidgets, opennsfw2, pygrabber, requests; from insightface.app import FaceAnalysis')
    if ($probe.Code -ne 0) {
        Stop-Install -Code '4-5' -Message "Библиотеки установились, но не запускаются: $(@($probe.Lines)[-1])" -Fix @(
            'Закройте окно, перезагрузите компьютер и снова запустите 1_Install.bat.',
            'Если в тексте ошибки есть слова "Application Control" или "политика", прочитайте в инструкции раздел "Ошибка 1-7".',
            'Если не помогло, пришлите нам логи (3_Collect_Logs.bat).'
        )
    }
    Write-Ok 'Библиотеки установлены и запускаются'
}

function Install-DlcModel {
    Write-Sub '4.6  Модели для замены лица (около 1,3 ГБ)'
    $bad = Test-ModelList (Get-DlcModelList)
    if ($bad.Count -eq 0) { Write-Ok 'Модели уже скачаны' }
    else {
        Set-PythonEnv
        Push-Location -LiteralPath $script:P.Dlc
        try {
            Invoke-Native -File $script:P.PyDlc -Arguments @((Join-Path $script:P.Py 'dlc_models.py')) -Code '4-6' -What 'Не удалось скачать модели для замены лица' -Retries 2 -Fix @(
                'Проверьте, открывается ли в браузере сайт https://huggingface.co',
                'Если не открывается, попробуйте VPN или другой интернет.',
                'Повторите шаг: загрузка продолжится с того же места.'
            )
        }
        finally { Pop-Location }
        $bad = Test-ModelList (Get-DlcModelList)
        if ($bad.Count) { Stop-Install -Code '4-6' -Message "Скачались не все модели: $($bad -join ', ')." -Fix @('Повторите шаг: недостающее докачается.') }
        Write-Ok 'Модели скачаны, размеры правильные'
    }

    Write-Sub '4.7  NSFW-фильтр'
    Set-PythonEnv
    $weights = Invoke-NativeText $script:P.PyDlc @((Join-Path $script:P.Py 'dlc_nsfw_weights.py'))
    if ($weights.Code -eq 0) { Write-Ok 'Модель фильтра скачана' }
    else {
        Write-Note 'Модель фильтра скачается сама при первом использовании.'
        Write-Dim $weights.Text
    }
    Set-FaceSwapSettings
    Write-Ok 'NSFW-фильтр включён'
}

function Invoke-StepDlc {
    Write-StepIntro -Number '4' -Total 9 -Title 'Замена лица (Deep-Live-Cam)' -Time '20-60 минут, зависит от интернета' -What @(
        'Скачаю программу замены лица, её библиотеки и модели: всего около 8 ГБ.'
    ) -See @(
        'Много английских строк и полосы загрузки. Это нормально.',
        'Иногда окно замирает на 5-10 минут: идёт распаковка больших файлов.'
    ) -Do @('Ничего. Не закрывайте это окно. Можно заниматься другими делами.')

    Install-DlcPackage
    Install-DlcModel

    New-Folder $script:P.Faces
    $readme = Join-Path $script:P.Faces 'КАКИЕ_ФОТО_СЮДА_КЛАСТЬ.txt'
    if (-not (Test-Path -LiteralPath $readme)) {
        $text = @'
Положите сюда фотографию лица вашего персонажа.

ЧЬЁ ЛИЦО МОЖНО БРАТЬ
  - сгенерированное нейросетью (такого человека не существует);
  - лицо человека, который дал вам ПИСЬМЕННОЕ согласие.
Фото знаменитостей, знакомых и людей из интернета без согласия брать нельзя.

КАКОЕ ФОТО ПОДОЙДЁТ
  - лицо одно, крупно, смотрит прямо в камеру;
  - ничего не закрывает лицо: ни очков, ни волос, ни рук;
  - ровный свет, без резких теней;
  - размер не меньше 512 на 512 точек, формат JPG или PNG.
'@
        [IO.File]::WriteAllText($readme, $text, (New-Object Text.UTF8Encoding($true)))
    }
}
