@echo off
setlocal
title AI Stream - Voice settings
cd /d "%~dp0"
set "CUDA_CACHE_MAXSIZE=4294967296"
set "PYTHONUTF8=1"
if not exist "%~dp0setup\start.ps1" goto nofiles
"%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe" -NoProfile -ExecutionPolicy Bypass -File "%~dp0setup\start.ps1" -Mode VoiceSettings
if errorlevel 1 pause
exit /b 0

:nofiles
echo.
echo  ============================================================
echo   OSHIBKA 0-1: ARHIV NE RASPAKOVAN
echo   ERROR 0-1: the ZIP archive is not extracted
echo  ============================================================
echo.
echo   Chto delat:
echo     1. Zakrojte eto okno.
echo     2. Najdite skachannyj ZIP-fajl v papke "Zagruzki" (Downloads).
echo     3. Nazhmite na nego PRAVOJ knopkoj myshi - "Izvlech vse..." - "Izvlech".
echo     4. Otkrojte raspakovannuju papku i zapustite 1_Install.bat ottuda.
echo.
pause
exit /b 1
