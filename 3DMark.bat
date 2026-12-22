@echo off
setlocal
rem ===========================================================================
rem  3DMark - editable CpuGraphics launcher
rem
rem  This .bat is the launcher used by the desktop shortcut. Edit the values
rem  in this block and save; no compiler or rebuild is needed.
rem  On a fresh launch its helper also selects Time Spy > Custom > Windowed
rem  mode automatically; click the orange "Run Custom" button when ready.
rem ===========================================================================

rem Full path to Steam. Change this if Steam is installed elsewhere.
set "STEAM_EXE=C:\Program Files (x86)\Steam\steam.exe"

rem Steam AppID of 3DMark.
set "STEAM_APP_ID=223850"

rem Process / window name used to find a running 3DMark main window.
set "PROCESS_NAME=3DMark"
set "WINDOW_TITLE=3DMark"

rem How long to wait for Steam to create the 3DMark window (seconds).
set "WAIT_SECONDS=150"

rem =========================== end editable settings =========================

set "WINDOW_HELPER=%~dp03DMarkWindow.ps1"
set "POWERSHELL=%SystemRoot%\System32\WindowsPowerShell\v1.0\powershell.exe"

if not exist "%STEAM_EXE%" (
    echo Steam was not found at: "%STEAM_EXE%"
    echo Edit STEAM_EXE at the top of this .bat file, then run it again.
    pause
    exit /b 2
)
if not exist "%WINDOW_HELPER%" (
    echo Missing window helper: "%WINDOW_HELPER%"
    pause
    exit /b 3
)
if not exist "%POWERSHELL%" (
    echo Windows PowerShell was not found: "%POWERSHELL%"
    pause
    exit /b 4
)

"%POWERSHELL%" -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "%WINDOW_HELPER%" -SteamExe "%STEAM_EXE%" -AppId %STEAM_APP_ID% -ProcessName "%PROCESS_NAME%" -WindowTitle "%WINDOW_TITLE%" -TimeoutSeconds %WAIT_SECONDS%
set "LAUNCH_RESULT=%ERRORLEVEL%"
if not "%LAUNCH_RESULT%"=="0" (
    echo 3DMark launcher returned error code %LAUNCH_RESULT%.
    pause
)
exit /b %LAUNCH_RESULT%
