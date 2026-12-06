@echo off
rem tune.bat - open the tuning page without running the game.
rem
rem Starts a tiny local server (headless Godot) and opens the page in the
rem browser. Values you change there are the ones used on the NEXT launch.
rem Press "Save" on the page to write them into data\tuning.json.
rem Close this window to stop the server. If the game is already running,
rem this just opens the game's own tuning page.
rem
rem Set the GODOT environment variable first to use a different engine.
rem Without it the engine path from AGENTS.md is used, and when that file
rem does not exist, the second default path in this file.
rem Keep this file ASCII only: cmd.exe parses .bat files in the console code
rem page (GBK on Chinese Windows) and UTF-8 Chinese comments break it.
setlocal
rem 1. GODOT from the environment  2. the engine path written in AGENTS.md  3. the engine path on the current machine
if defined GODOT goto :godot_set
set GODOT=E:\godot\tools\godot461\Godot_v4.6.1-stable_win64_console.exe
if exist "%GODOT%" goto :godot_set
set GODOT=E:\godot\Godot_v4.6.1-stable_win64_console.exe
:godot_set

if not exist "%GODOT%" (
    echo [tune] Godot not found: %GODOT%
    echo [tune] set GODOT to the Godot console executable and try again
    exit /b 2
)
"%GODOT%" --headless --path "%~dp0.." --script res://tools/tune_server.gd
