@echo off
setlocal
rem ===========================================================================
rem  Human Fall Flat - editable CpuGraphics OpenGL launcher
rem
rem  This .bat is the launcher used by the desktop shortcut. Edit the values
rem  in this block and save; no compiler or rebuild is needed.
rem ===========================================================================

rem Full path to Steam. Change this if Steam is installed elsewhere.
set "STEAM_EXE=C:\Program Files (x86)\Steam\steam.exe"

rem Steam AppID of Human Fall Flat.
set "STEAM_APP_ID=477160"

rem Renderer and window options passed to the game.
rem Keep -force-glcore for the Mesa LLVMpipe OpenGL Core route used here.
rem The 960x600 window fits the physical Basic Display 1024x768 work area.
set "GAME_OPTIONS=-force-glcore -screen-width 960 -screen-height 600 -screen-fullscreen 0"

rem Process / window name used to find a running game window.
set "PROCESS_NAME=Human"
set "WINDOW_TITLE=Human"

rem How long to wait for Steam to create the game window (seconds).
set "WAIT_SECONDS=150"

rem =========================== end editable settings =========================

set "WINDOW_HELPER=%~dp0HumanFallFlatWindow.ps1"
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

"%POWERSHELL%" -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "%WINDOW_HELPER%" -SteamExe "%STEAM_EXE%" -AppId %STEAM_APP_ID% -GameOptions "%GAME_OPTIONS%" -ProcessName "%PROCESS_NAME%" -WindowTitle "%WINDOW_TITLE%" -TimeoutSeconds %WAIT_SECONDS%
set "LAUNCH_RESULT=%ERRORLEVEL%"
if not "%LAUNCH_RESULT%"=="0" (
    echo Human Fall Flat launcher returned error code %LAUNCH_RESULT%.
    pause
)
exit /b %LAUNCH_RESULT%
