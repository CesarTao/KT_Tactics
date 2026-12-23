@echo off
setlocal
cd /d "%~dp0"
set "GODOT=%GODOT_BIN%"
if not defined GODOT set "GODOT=%~dp0.local\Godot-4.7.2\Godot_v4.7.2-stable_win64.exe"
if not exist "%GODOT%" (
  where godot.exe >nul 2>nul || (
    echo Godot not found. Set GODOT_BIN to the full executable path. See README.md.
    pause
    exit /b 1
  )
  set "GODOT=godot.exe"
)
if not exist "kt-game\project.godot" exit /b 1
if not exist "kt-game\.godot\global_script_class_cache.cfg" (
  echo Importing game assets...
  "%GODOT%" --headless --path "%~dp0kt-game" --import
  if errorlevel 1 goto failed
)
"%GODOT%" --path "%~dp0kt-game" %*
if errorlevel 1 goto failed
exit /b 0

:failed
echo Godot failed. See README.md for console commands.
pause
exit /b 1
