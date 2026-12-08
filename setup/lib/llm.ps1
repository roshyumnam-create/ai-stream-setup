# Локальная языковая модель (Ollama). Подключается после common.ps1.

function Find-Ollama {
    $cmd = Get-Command 'ollama.exe' -ErrorAction SilentlyContinue
    if ($null -ne $cmd) { return $cmd.Source }
    foreach ($base in $env:LOCALAPPDATA, $env:ProgramFiles) {
        if (-not $base) { continue }
        foreach ($sub in 'Programs\Ollama\ollama.exe', 'Ollama\ollama.exe') {
            $exe = Join-Path $base $sub
            if (Test-Path -LiteralPath $exe) { return $exe }
        }
    }
    return $null
}

function Find-OllamaApp {
    $exe = Find-Ollama
    if (-not $exe) { return $null }
    $app = Join-Path (Split-Path -Parent $exe) 'ollama app.exe'
    if (Test-Path -LiteralPath $app) { return $app }
    return $null
}

function Invoke-OllamaApi {
    # Ответ сервера Ollama или $null, если сервер не запущен.
    param([string]$Path)
    try { return (Invoke-RestMethod -Uri "http://127.0.0.1:11434$Path" -TimeoutSec 5 -UseBasicParsing) }
    catch { return $null }
}

function Test-OllamaServer { return ($null -ne (Invoke-OllamaApi '/api/version')) }

function Get-OllamaModelList {
    $answer = Invoke-OllamaApi '/api/tags'
    if ($null -eq $answer) { return @() }
    return @($answer.models | Where-Object { $null -ne $_ } | ForEach-Object { [string]$_.name })
}

function Test-OllamaModel {
    param([string]$Name)
    foreach ($item in Get-OllamaModelList) {
        if ($item -ieq $Name -or $item -ieq "${Name}:latest") { return $true }
    }
    return $false
}

function Start-OllamaServer {
    # $true, если сервер Ollama работает.
    param([int]$WaitSec = 90)
    if (Test-OllamaServer) { return $true }
    $exe = Find-Ollama
    if (-not $exe) { return $false }
    $app = Find-OllamaApp
    if ($app) { Open-ForUser $app }
    else { Start-Process -FilePath $exe -ArgumentList 'serve' -WindowStyle Hidden }
    $half = [int]($WaitSec / 2)
    for ($i = 0; $i -lt $half; $i++) { Start-Sleep -Seconds 1; if (Test-OllamaServer) { return $true } }
    # Приложение не подняло сервер: запускаем его напрямую.
    Start-Process -FilePath $exe -ArgumentList 'serve' -WindowStyle Hidden
    for ($i = 0; $i -lt $half; $i++) { Start-Sleep -Seconds 1; if (Test-OllamaServer) { return $true } }
    return $false
}

function Stop-OllamaModel {
    # Выгружает модели из видеопамяти (сами модели остаются на диске).
    $answer = Invoke-OllamaApi '/api/ps'
    if ($null -eq $answer) { return }
    $exe = Find-Ollama
    foreach ($item in @($answer.models | Where-Object { $null -ne $_ })) {
        $null = Invoke-NativeText $exe @('stop', [string]$item.name)
    }
}

function Get-LoadedModelList {
    $answer = Invoke-OllamaApi '/api/ps'
    if ($null -eq $answer) { return @() }
    return @($answer.models | Where-Object { $null -ne $_ } | ForEach-Object { [string]$_.name })
}
