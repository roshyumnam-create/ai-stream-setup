# Шаг 2. Системные программы через winget.

function Invoke-Winget {
    param([string]$Id, [string[]]$Extra = @())
    $arguments = @('install', '--id', $Id, '-e', '--source', 'winget', '--silent', '--accept-package-agreements', '--accept-source-agreements', '--disable-interactivity') + $Extra
    $previous = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try { & winget.exe @arguments }
    finally { $ErrorActionPreference = $previous }
    # Код winget не показатель: "уже установлено" и "нужна перезагрузка" тоже не нули.
    # Поэтому результат проверяется по факту: появилась программа или нет.
    Write-Dim "winget ${Id}: код $LASTEXITCODE"
}

function Install-Program {
    param([string]$Name, [string]$Id, [scriptblock]$Test, [string[]]$Extra = @(), [string]$ManualUrl)
    if (& $Test) { Write-Ok "${Name}: уже есть"; return }
    Write-Sub "Устанавливаю: $Name"
    for ($try = 1; $try -le 2; $try++) {
        Invoke-Winget -Id $Id -Extra $Extra
        for ($i = 0; $i -lt 10; $i++) {
            Update-EnvPath
            if (& $Test) { Write-Ok "${Name}: готово"; return }
            Start-Sleep -Seconds 2
        }
        if ($try -eq 1) { Write-Note 'Не получилось с первого раза, пробую ещё раз.' }
    }
    Stop-Install -Code '2-1' -Message "Не удалось установить программу: $Name." -Fix @(
        "Установите её сами: откройте сайт $ManualUrl , скачайте версию для Windows (64-bit) и запустите.",
        'При установке везде соглашайтесь с тем, что предлагает программа.',
        'Затем повторите шаг: мастер увидит программу и пойдёт дальше.'
    )
}

function Invoke-StepProgram {
    Write-StepIntro -Number '2' -Total 9 -Title 'Нужные программы' -Time '5-15 минут' -What @(
        'Поставлю библиотеки Microsoft, Python 3.12, FFmpeg, OBS Studio и Ollama.',
        'Если что-то уже установлено, пропущу.'
    ) -See @('Полосы загрузки. Могут на секунду появляться и исчезать чужие окна: это нормально.') -Do @(
        'Ничего. Если Windows спросит разрешение на установку, нажмите "Да".'
    )

    Install-Program -Name 'Библиотеки Microsoft Visual C++' -Id 'Microsoft.VCRedist.2015+.x64' -Test { Test-VcRedist } -ManualUrl 'https://aka.ms/vs/17/release/vc_redist.x64.exe'
    Install-Program -Name 'Python 3.12' -Id 'Python.Python.3.12' -Extra @('--scope', 'machine') -Test { $null -ne (Find-Python312) } -ManualUrl 'https://www.python.org/downloads/release/python-31210/'
    Install-Program -Name 'FFmpeg (обработка звука и видео)' -Id 'Gyan.FFmpeg' -Test { $null -ne (Find-Ffmpeg) } -ManualUrl 'https://www.gyan.dev/ffmpeg/builds/'
    Install-Program -Name 'OBS Studio (программа для стрима)' -Id 'OBSProject.OBSStudio' -Test { $null -ne (Find-Obs) } -ManualUrl 'https://obsproject.com/ru'
    Install-Program -Name 'Ollama (ИИ-чат)' -Id 'Ollama.Ollama' -Test { $null -ne (Find-Ollama) } -ManualUrl 'https://ollama.com/download'
}
