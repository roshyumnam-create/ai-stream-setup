# Собирает журналы и сведения о компьютере в один ZIP на рабочем столе, чтобы его можно было прислать нам.
# Фотографии, записи голоса, голосовые модели и переписка с ИИ-чатом в архив НЕ попадают.

[CmdletBinding()]
param()

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'lib\common.ps1')
. (Join-Path $PSScriptRoot 'lib\wsl.ps1')

$root = Split-Path -Parent $PSScriptRoot
$installed = Get-InstalledRoot
if ($installed) { $root = $installed }
Initialize-PathTable $root
Initialize-Console -Title 'Сбор логов'
Update-EnvPath

Write-Title 'Собираю логи для помощи'
Write-Info 'В архив попадут: журналы установки и программ, версии библиотек, модель видеокарты, версия Windows.'
Write-Info 'НЕ попадут: ваши фото, записи голоса, голосовые модели и переписка с ИИ-чатом.'
Write-Info 'В журналах может встретиться имя вашего пользователя Windows (оно есть в названиях папок).'

$stamp = Get-Date -Format 'yyyy-MM-dd_HH-mm'
$work = Join-Path ([IO.Path]::GetTempPath()) "AIStream-logs-$stamp"
if (Test-Path -LiteralPath $work) { Remove-Item -LiteralPath $work -Recurse -Force }
New-Folder $work

function Save-Part {
    # Каждая часть сама по себе: сбой одной не мешает остальным.
    param([string]$File, [scriptblock]$Body)
    try { $text = (& $Body | Out-String -Width 300) }
    catch { $text = "не удалось: $($_.Exception.Message)" }
    Write-Utf8File -Path (Join-Path $work $File) -Text $text
    Write-Ok $File
}

Save-Part 'windows.txt' {
    Get-CimInstance Win32_OperatingSystem | Select-Object Caption, Version, BuildNumber, OSLanguage, TotalVisibleMemorySize, FreePhysicalMemory | Format-List
    Get-CimInstance Win32_Processor | Select-Object Name, NumberOfCores | Format-List
    Get-CimInstance Win32_VideoController | Select-Object Name, DriverVersion | Format-List
    Get-CimInstance Win32_LogicalDisk -Filter 'DriveType=3' | Select-Object DeviceID, FileSystem, @{ n = 'FreeGb'; e = { [math]::Round($_.FreeSpace / 1GB) } }, @{ n = 'SizeGb'; e = { [math]::Round($_.Size / 1GB) } } | Format-Table
    "Культура: $((Get-Culture).Name), кодовая страница: $([Text.Encoding]::Default.CodePage), папка набора: $root"
}
Save-Part 'nvidia.txt' { (Invoke-NativeText (Join-Path $env:SystemRoot 'System32\nvidia-smi.exe')).Text }
Save-Part 'sound.txt' { Get-PnpDevice -Class AudioEndpoint -PresentOnly | Select-Object Status, FriendlyName | Format-Table -AutoSize }
Save-Part 'camera.txt' { Get-PnpDevice -Class Camera, Image -PresentOnly -ErrorAction SilentlyContinue | Select-Object Status, FriendlyName | Format-Table -AutoSize }
Save-Part 'pip-dlc.txt' { if (Test-Path -LiteralPath $script:P.PyDlc) { (Invoke-NativeText $script:P.PyDlc @('-m', 'pip', 'freeze')).Text } else { 'окружения нет' } }
Save-Part 'pip-rvc.txt' { if (Test-Path -LiteralPath $script:P.PyRvc) { (Invoke-NativeText $script:P.PyRvc @('-m', 'pip', 'freeze')).Text } else { 'окружения нет' } }
Save-Part 'models.txt' {
    foreach ($entry in (Get-DlcModelList) + (Get-RvcModelList)) {
        $file = Get-Item -LiteralPath $entry.Path -ErrorAction SilentlyContinue
        $size = if ($null -ne $file) { $file.Length } else { 'НЕТ' }
        "$size  (нужно $($entry.Size))  $($entry.Path)"
    }
}
Save-Part 'ollama.txt' {
    $cmd = Get-Command 'ollama.exe' -ErrorAction SilentlyContinue
    if ($null -ne $cmd) { (Invoke-NativeText $cmd.Source @('--version')).Text; (Invoke-NativeText $cmd.Source @('list')).Text; (Invoke-NativeText $cmd.Source @('ps')).Text } else { 'ollama не найдена' }
}
Save-Part 'body.txt' {
    "bodyEnabled=$(Get-Setting 'bodyEnabled' $false)  bodyChoice=$(Get-Setting 'bodyChoice' '')"
    (Invoke-Wsl @('--version')).Text
    (Invoke-Wsl @('--list', '--verbose')).Text
    if (Test-BodyDistro) { (Invoke-BodyShell 'ls -1 /opt/aistream/stamps; df -h /; free -g; /usr/lib/wsl/lib/nvidia-smi; du -sh /opt/aistream/checkpoints /opt/aistream/env').Text }
}

# Журналы: последние 15 файлов, у больших берём только хвост.
$logs = Join-Path $work 'logs'
New-Folder $logs
if (Test-Path -LiteralPath $script:P.Logs) {
    foreach ($file in Get-ChildItem -LiteralPath $script:P.Logs -File | Sort-Object LastWriteTime -Descending | Select-Object -First 15) {
        $target = Join-Path $logs $file.Name
        try {
            if ($file.Length -le 3MB) { Copy-Item -LiteralPath $file.FullName -Destination $target }
            else { Get-Content -LiteralPath $file.FullName -Tail 4000 -Encoding UTF8 | Out-File -LiteralPath $target -Encoding utf8 }
        }
        catch { Write-Note "Пропущен $($file.Name): $($_.Exception.Message)" }
    }
    Write-Ok 'Журналы'
}
foreach ($file in $script:P.Progress, (Join-Path $script:P.Dlc 'switch_states.json'), (Join-Path $script:P.Rvc 'configs\config.json')) {
    if (Test-Path -LiteralPath $file) { Copy-Item -LiteralPath $file -Destination $work }
}

$zip = Join-Path ([Environment]::GetFolderPath('Desktop')) "AIStream-logs-$stamp.zip"
if (Test-Path -LiteralPath $zip) { Remove-Item -LiteralPath $zip -Force }
Add-Type -AssemblyName System.IO.Compression.FileSystem
[IO.Compression.ZipFile]::CreateFromDirectory($work, $zip)
Remove-Item -LiteralPath $work -Recurse -Force

Write-Title 'Готово' 'Green'
Write-Info 'На рабочем столе появился файл:'
Write-Host "     $(Split-Path -Leaf $zip)" -ForegroundColor Green
Write-Info 'Пришлите его нам и напишите: что вы делали, что увидели и какой код ошибки показал мастер.'
Start-Process -FilePath (Join-Path $env:SystemRoot 'explorer.exe') -ArgumentList "/select,`"$zip`""
Wait-Enter 'Нажмите Enter, чтобы закрыть окно'
