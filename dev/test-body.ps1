# Проверяет установку замены тела на настоящей Windows с WSL2, но без видеокарты и без моделей.
# Запускается в GitHub Actions (workflow test-body).
param([Parameter(Mandatory)][string]$Root)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
$repo = Split-Path -Parent $PSScriptRoot
foreach ($file in 'common', 'voice', 'llm', 'wsl', 'body', 'guide') { . (Join-Path $repo "setup\lib\$file.ps1") }
Initialize-PathTable $Root
New-Folder @($Root, $script:P.State, $script:P.Logs, $script:P.Tmp, $script:P.Wheels)
Copy-Tree -From (Join-Path $repo 'setup') -To $script:P.Setup -Code 'T-1'
Copy-Tree -From (Join-Path $repo 'wheels') -To $script:P.Wheels -Code 'T-1'

function Assert-That {
    param([string]$What, [bool]$Ok)
    if ($Ok) { Write-Ok $What } else { throw "НЕ ПРОШЛО: $What" }
}

try {
    Write-Sub 'Состояние WSL'
    Write-Info "виртуализация: $(Test-VirtualizationOn)"
    Write-Info (Invoke-Wsl @('--version')).Text
    if (-not (Test-WslReady)) {
        $null = Enable-Wsl
        Write-Info "после включения: $((Invoke-Wsl @('--status')).Text)"
    }
    Assert-That 'WSL готов' (Test-WslReady)
    Assert-That 'среды движка ещё нет' (-not (Test-BodyDistro))
    Assert-That 'движок ещё не собран' (-not (Test-BodyBuilt))

    Write-Sub 'Создание среды'
    Install-BodyDistro
    Assert-That 'среда появилась' (Test-BodyDistro)
    Write-Info (Invoke-BodyShell 'cat /etc/os-release | head -2; uname -r').Text
    Copy-BodyFile
    $files = (Invoke-BodyShell 'ls /opt/aistream/bin').Text
    Assert-That "файлы скопированы: $($files -replace '\s+', ' ')" ($files -match 'build.sh' -and $files -match 'serve.py')

    Write-Sub 'Windows видит сервер внутри WSL'
    $stub = Join-Path $script:P.State 'stub.py'
    Write-Utf8File -Path $stub -Text "import http.server,json`nclass H(http.server.BaseHTTPRequestHandler):`n    def do_GET(self):`n        b=json.dumps({'ok':True,'runtime_loaded':True}).encode()`n        self.send_response(200); self.send_header('Content-Type','application/json'); self.end_headers(); self.wfile.write(b)`nhttp.server.HTTPServer(('127.0.0.1',$($script:BodyPort)),H).serve_forever()`n"
    Assert-That 'пока сервера нет' (-not (Test-BodyServer))
    $process = Start-Process -FilePath (Get-WslExe) -PassThru -NoNewWindow -ArgumentList "-d $($script:BodyDistro) -u root --cd / --exec python3 $(ConvertTo-WslPath $stub)"
    $seen = $false
    for ($i = 0; $i -lt 30 -and -not $seen; $i++) { Start-Sleep -Seconds 1; $seen = Test-BodyServer }
    Assert-That 'сервер виден из Windows' $seen
    Stop-BodyServer
    Start-Sleep -Seconds 3
    Assert-That 'сервер выключается' (-not (Test-BodyServer))
    Assert-That 'процесс в Windows завершился' $process.HasExited

    if (Get-ChildItem -Path (Join-Path $script:P.Wheels 'body\*.whl') -ErrorAction SilentlyContinue) {
        Write-Sub 'Установка движка без видеокарты и моделей'
        Invoke-Native -File (Get-WslExe) -Code 'T-2' -What 'build.sh не прошёл' -Arguments @('-d', $script:BodyDistro, '-u', 'root', '--cd', '/', '--exec', 'env', 'AIS_SKIP_GPU=1', 'AIS_SKIP_WEIGHTS=1', 'bash', '/opt/aistream/bin/build.sh')
        Assert-That 'движок собран' (Test-BodyBuilt)
    }
    else { Write-Note 'Колёс в wheels\body нет, сборку движка здесь не проверяю.' }

    Write-Sub 'Удаление'
    Remove-BodyDistro
    Assert-That 'среда удалена' (-not (Test-BodyDistro))

    Write-Title 'ПРОВЕРКА ЗАМЕНЫ ТЕЛА ПРОШЛА' 'Green'
    exit 0
}
catch {
    Show-InstallError -ErrorRecord $_
    exit 1
}
