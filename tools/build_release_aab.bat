@echo off
rem ===========================================================================
rem  Slitherlink - build the release AAB for Google Play
rem
rem  How to run: double-click this file, or run  tools\build_release_aab.bat
rem  from the project folder. The log goes to tools\results\release_<time>.txt
rem
rem  Before the first run you need an upload key and android\key.properties.
rem  See docs\RELEASE.md, section "Upload key", for the two commands.
rem
rem  Steps (each is logged with start/end time, exit code and PASS/FAIL):
rem    1. check android\key.properties and the keystore it points to
rem    2. git branch / commit / uncommitted changes   (read only)
rem    3. flutter --version
rem    4. flutter pub get
rem    5. flutter analyze
rem    6. flutter test
rem    7. flutter build appbundle --release
rem    8. keytool -printcert : shows which key signed the AAB
rem
rem  Output: build\app\outputs\bundle\release\app-release.aab
rem  This script uploads nothing, pushes nothing, never prints your passwords,
rem  and only writes inside tools\results and Flutter's own build folders.
rem ===========================================================================
setlocal EnableExtensions EnableDelayedExpansion
chcp 65001 >nul

cd /d "%~dp0.."
set "ROOT=%CD%"

rem Upload key fingerprint recorded in docs\RELEASE.md (2026-12-02).
set "KNOWN_SHA256=C6:34:52:75:A6:52:AA:7D:BD:E7:82:3F:F3:8E:21:A2:8C:ED:24:08:04:A2:03:DF:79:5A:43:67:03:F6:52:70"

for /f "usebackq delims=" %%T in (`powershell -NoProfile -Command "Get-Date -Format yyyyMMdd_HHmmss"`) do set "STAMP=%%T"
if not defined STAMP set "STAMP=run"
if not exist "%ROOT%\tools\results" mkdir "%ROOT%\tools\results"
set "LOG=%ROOT%\tools\results\release_%STAMP%.txt"
set "SUMMARY=%ROOT%\tools\results\release_summary_%STAMP%.tmp"
type nul > "%SUMMARY%"
set FAILED=0

> "%LOG%" echo Slitherlink release AAB build
>>"%LOG%" echo Started : %DATE% %TIME%
>>"%LOG%" echo Folder  : %ROOT%
>>"%LOG%" echo.

where flutter >nul 2>&1
if errorlevel 1 (
  >>"%LOG%" echo [FAIL] flutter was not found in PATH. Open a terminal where "flutter --version" works and run this file again.
  echo flutter was not found in PATH. See %LOG%
  set FAILED=1
  goto :finish
)

rem ---- 1. key.properties and keystore --------------------------------------
>>"%LOG%" echo ===== signing setup =====
set "KEYPROPS=%ROOT%\android\key.properties"
if not exist "%KEYPROPS%" (
  >>"%LOG%" echo [FAIL] android\key.properties is missing. Without it Gradle signs with the debug key and Google Play rejects the AAB.
  >>"%LOG%" echo        Make the upload key and key.properties as docs\RELEASE.md "Upload key" says, then run this again.
  >>"%SUMMARY%" echo [FAIL] android\key.properties missing
  echo android\key.properties is missing. See docs\RELEASE.md, section "Upload key".
  set FAILED=1
  goto :finish
)
set "STOREFILE="
set "KEYALIAS="
for /f "usebackq tokens=1,* delims==" %%A in ("%KEYPROPS%") do (
  if /i "%%A"=="storeFile" set "STOREFILE=%%B"
  if /i "%%A"=="keyAlias" set "KEYALIAS=%%B"
)
if not defined STOREFILE (
  >>"%LOG%" echo [FAIL] key.properties has no storeFile line.
  >>"%SUMMARY%" echo [FAIL] key.properties has no storeFile
  set FAILED=1
  goto :finish
)
set "STOREPATH=!STOREFILE:/=\!"
rem A relative storeFile is resolved from android\app by Gradle.
if not exist "!STOREPATH!" if exist "%ROOT%\android\app\!STOREPATH!" set "STOREPATH=%ROOT%\android\app\!STOREPATH!"
if not exist "!STOREPATH!" (
  >>"%LOG%" echo [FAIL] The keystore in key.properties was not found: !STOREFILE!
  >>"%SUMMARY%" echo [FAIL] keystore file not found
  echo The keystore named in android\key.properties was not found: !STOREFILE!
  set FAILED=1
  goto :finish
)
>>"%LOG%" echo keystore : !STOREPATH!
>>"%LOG%" echo key alias: !KEYALIAS!
>>"%LOG%" echo Result  : PASS
>>"%SUMMARY%" echo [PASS] signing setup ^(key.properties and keystore found^)

rem ---- 2..7 ------------------------------------------------------------------
call :step "git branch" git rev-parse --abbrev-ref HEAD
call :step "git last commit" git log -1 --oneline
call :step "git uncommitted changes (empty is good)" git status --short
>>"%LOG%" echo.
>>"%LOG%" echo ===== version in pubspec.yaml =====
findstr /b /c:"version:" "%ROOT%\pubspec.yaml" >> "%LOG%"
call :step "flutter --version" flutter --version
call :step "flutter pub get" flutter pub get
call :step "flutter analyze" flutter analyze
call :step "flutter test" flutter test
call :step "flutter build appbundle --release" flutter build appbundle --release

set "AAB=%ROOT%\build\app\outputs\bundle\release\app-release.aab"
if not exist "%AAB%" (
  >>"%LOG%" echo [FAIL] app-release.aab was not produced.
  >>"%SUMMARY%" echo [FAIL] app-release.aab not found
  set FAILED=1
  goto :finish
)
for %%F in ("%AAB%") do >>"%SUMMARY%" echo AAB: %%~fF  ^(%%~zF bytes^)

rem ---- 8. which key signed it ----------------------------------------------
set "KEYTOOL="
for /f "delims=" %%K in ('where keytool 2^>nul') do if not defined KEYTOOL set "KEYTOOL=%%K"
if not defined KEYTOOL if defined JAVA_HOME if exist "%JAVA_HOME%\bin\keytool.exe" set "KEYTOOL=%JAVA_HOME%\bin\keytool.exe"
if not defined KEYTOOL if exist "%ProgramFiles%\Android\Android Studio\jbr\bin\keytool.exe" set "KEYTOOL=%ProgramFiles%\Android\Android Studio\jbr\bin\keytool.exe"
if not defined KEYTOOL if exist "%ProgramFiles%\Android\Android Studio\jre\bin\keytool.exe" set "KEYTOOL=%ProgramFiles%\Android\Android Studio\jre\bin\keytool.exe"
if not defined KEYTOOL (
  >>"%LOG%" echo [SKIP] keytool not found, signature not checked.
  >>"%SUMMARY%" echo [SKIP] signature check ^(keytool not found^)
  goto :finish
)
set "CERT=%ROOT%\tools\results\release_cert_%STAMP%.txt"
"%KEYTOOL%" -printcert -jarfile "%AAB%" > "%CERT%" 2>&1
>>"%LOG%" echo.
>>"%LOG%" echo ===== AAB signer =====
type "%CERT%" >> "%LOG%"
findstr /l /c:"Android Debug" "%CERT%" >nul
if not errorlevel 1 (
  >>"%SUMMARY%" echo [FAIL] AAB is signed with the DEBUG key. Google Play will reject it.
  set FAILED=1
) else (
  findstr /l /c:"%KNOWN_SHA256%" "%CERT%" >nul
  if not errorlevel 1 (
    >>"%SUMMARY%" echo [PASS] AAB signed with the upload key recorded in docs\RELEASE.md
  ) else (
    >>"%SUMMARY%" echo [NOTE] AAB signed with a key whose SHA-256 differs from docs\RELEASE.md.
    >>"%SUMMARY%" echo        Fine for the very first upload. After that Play accepts only the key you first used.
  )
)
del "%CERT%" >nul 2>&1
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
if "%FAILED%"=="0" (>>"%LOG%" echo Overall: PASS) else (>>"%LOG%" echo Overall: FAIL - search this file for "FAIL")
>>"%LOG%" echo Finished: %DATE% %TIME%
del "%SUMMARY%" >nul 2>&1
echo.
type "%LOG%" | findstr /l /c:"[PASS]" /c:"[FAIL]" /c:"[NOTE]" /c:"[SKIP]" /c:"AAB:" /c:"Overall"
echo.
echo Done. Full log: %LOG%
pause
endlocal
