@echo off
rem ===========================================================================
rem  Slitherlink - local checks for unique-solution puzzle generation
rem
rem  How to run: double-click this file, or run  tools\run_device_checks.bat
rem  from the project folder. Results go to tools\results\checks_<time>.txt
rem
rem  Steps (each is logged with start/end time, exit code and PASS/FAIL):
rem    1. git branch / commit           (read only)
rem    2. flutter --version
rem    3. flutter pub get
rem    4. flutter analyze
rem    5. flutter test                  (all unit and widget tests)
rem    6. flutter build apk --debug     (Android debug APK)
rem    7. flutter devices
rem    8. device checks on a phone or emulator you pick:
rem         - generation time per shape / size / difficulty (TIMING lines)
rem         - real game screens: new game, then resume (SCENE lines)
rem       The device checks keep the app's storage in memory only, so saved
rem       games on the device are not touched. Note: installing a debug build
rem       on a phone that has the Play Store version can make Flutter uninstall
rem       that version first (its saved games would be lost). An emulator is
rem       the safe choice.
rem
rem  This script installs nothing, pushes nothing, and only writes inside
rem  tools\results and Flutter's own build folders.
rem ===========================================================================
setlocal EnableExtensions EnableDelayedExpansion
chcp 65001 >nul

cd /d "%~dp0.."
set "ROOT=%CD%"

for /f "usebackq delims=" %%T in (`powershell -NoProfile -Command "Get-Date -Format yyyyMMdd_HHmmss"`) do set "STAMP=%%T"
if not defined STAMP set "STAMP=run"
if not exist "%ROOT%\tools\results" mkdir "%ROOT%\tools\results"
set "LOG=%ROOT%\tools\results\checks_%STAMP%.txt"
set "SUMMARY=%ROOT%\tools\results\summary_%STAMP%.tmp"
type nul > "%SUMMARY%"
set FAILED=0

> "%LOG%" echo Slitherlink local checks
>>"%LOG%" echo Started : %DATE% %TIME%
>>"%LOG%" echo Folder  : %ROOT%
>>"%LOG%" echo.

where flutter >nul 2>&1
if errorlevel 1 (
  >>"%LOG%" echo [FAIL] flutter was not found in PATH. Open a terminal where "flutter --version" works and run this file again.
  echo flutter was not found in PATH. See %LOG%
  goto :finish
)

call :step "git branch and commit" git rev-parse --abbrev-ref HEAD
call :step "git last commit" git log -1 --oneline
call :step "flutter --version" flutter --version
call :step "flutter pub get" flutter pub get
call :step "flutter analyze" flutter analyze
call :step "flutter test" flutter test --reporter expanded
call :step "flutter build apk --debug" flutter build apk --debug
call :step "flutter devices" flutter devices

echo.
echo ---------------------------------------------------------------------
call flutter devices
echo ---------------------------------------------------------------------
echo Device checks run on a phone or emulator (about 5 to 15 minutes).
echo Type the device id from the list above (for example emulator-5554),
echo or just press Enter to skip the device checks.
echo An emulator is safest: see the note at the top of this file.
set "DEVICE="
set /p "DEVICE=Device id: "
if not defined DEVICE (
  >>"%LOG%" echo.
  >>"%LOG%" echo ===== device checks =====
  >>"%LOG%" echo [SKIP] No device id entered, device checks were skipped.
  >>"%SUMMARY%" echo [SKIP] device checks ^(no device chosen^)
  goto :finish
)
>>"%LOG%" echo.
>>"%LOG%" echo Device chosen: !DEVICE!
call :step "device checks on !DEVICE!" flutter test integration_test\unique_puzzle_device_test.dart -d "!DEVICE!" --reporter expanded

>>"%SUMMARY%" echo.
>>"%SUMMARY%" echo Result lines from the device:
findstr /c:"TIMING " /c:"SCENE " /c:"SUMMARY " /c:"NOTE known" "%LOG%" >> "%SUMMARY%"
goto :finish

rem ---------------------------------------------------------------------------
rem  :step "<title>" command args...
rem ---------------------------------------------------------------------------
:step
set "TITLE=%~1"
shift
set "CMD="
:collect
if "%~1"=="" goto :run
set "CMD=!CMD! %1"
shift
goto :collect
:run
echo [%TIME%] !TITLE! ...
>>"%LOG%" echo.
>>"%LOG%" echo ===== !TITLE! =====
>>"%LOG%" echo Command : !CMD!
>>"%LOG%" echo Start   : %DATE% %TIME%
call !CMD! >> "%LOG%" 2>&1
set "RC=!ERRORLEVEL!"
>>"%LOG%" echo End     : %DATE% %TIME%
if "!RC!"=="0" (
  >>"%LOG%" echo Result  : PASS ^(exit code 0^)
  >>"%SUMMARY%" echo [PASS] !TITLE!
  echo     PASS
) else (
  >>"%LOG%" echo Result  : FAIL ^(exit code !RC!^)
  >>"%SUMMARY%" echo [FAIL] !TITLE! ^(exit code !RC!^)
  echo     FAIL ^(exit code !RC!^)
  set FAILED=1
)
exit /b 0

:finish
>>"%LOG%" echo.
>>"%LOG%" echo ===== SUMMARY =====
type "%SUMMARY%" >> "%LOG%"
>>"%LOG%" echo.
if "%FAILED%"=="0" (>>"%LOG%" echo Overall: PASS) else (>>"%LOG%" echo Overall: FAIL - search this file for "Result  : FAIL")
>>"%LOG%" echo Finished: %DATE% %TIME%
del "%SUMMARY%" >nul 2>&1
echo.
echo Done. Results: %LOG%
pause
endlocal
