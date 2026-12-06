@echo off
rem verify.bat - one-shot verification: import -> script check -> all tests -> UI bounds check.
rem Stops at the first failure and exits with a non-zero code.
rem
rem Usage (from any directory):
rem     tools\verify.bat            in PowerShell / cmd
rem     cmd //c tools\verify.bat    in Git Bash
rem Optional argument: a filter word. Only test files whose path contains it
rem are run, e.g.  tools\verify.bat pr2
rem Optional environment variable GODOT: the Godot console executable to use.
rem When it is not set, the engine path from AGENTS.md is used; when that
rem file does not exist, the second default path below is tried.
rem
rem This does NOT run the AI-vs-AI simulation. From PR2 on, also run
rem scenes/dev/sim_ai_vs_ai.tscn at the end of every PR (see the PR spec).
rem
rem Keep this file ASCII only: cmd.exe parses .bat files in the console code
rem page (GBK on Chinese Windows) and UTF-8 Chinese comments break it.
setlocal
rem 1. GODOT from the environment  2. the engine path written in AGENTS.md  3. the engine path on the current machine
if defined GODOT goto :godot_set
set GODOT=E:\godot\tools\godot461\Godot_v4.6.1-stable_win64_console.exe
if exist "%GODOT%" goto :godot_set
set GODOT=E:\godot\Godot_v4.6.1-stable_win64_console.exe
:godot_set
cd /d "%~dp0.."

if not exist "%GODOT%" (
    echo [verify] Godot not found: %GODOT%
    echo [verify] set GODOT to the Godot console executable and try again
    exit /b 2
)

echo [verify] 1/4 import
"%GODOT%" --headless --path . --import --quit
if errorlevel 1 goto :fail

echo [verify] 2/4 script check
"%GODOT%" --headless --path . --script res://tests/check_scripts.gd
if errorlevel 1 goto :fail

echo [verify] 3/4 tests
"%GODOT%" --headless --fixed-fps 60 --path . --script res://tests/run_tests.gd -- %1
if errorlevel 1 goto :fail

echo [verify] 4/4 UI bounds check
"%GODOT%" --headless --path . --script res://tests/check_ui.gd
if errorlevel 1 goto :fail

echo [verify] ALL PASSED
exit /b 0

:fail
echo [verify] FAILED - fix the topmost SCRIPT ERROR first; later ones are usually side effects.
exit /b 1
