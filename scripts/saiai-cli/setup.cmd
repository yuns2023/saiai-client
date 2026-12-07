@echo off
setlocal EnableExtensions DisableDelayedExpansion

rem Install or reuse SAIAI, apply config, and start the Claude local proxy.
if /I "%~1"=="uninstall" goto uninstall

rem Setup prints a short summary; --verbose (any of the first nine arguments)
rem shows every step and the full saiai init output. Warnings and errors always
rem show. The option is the wrapper's own (saiai init rejects it): shift /N drops
rem it from %%1..%%8, and the native call below then passes those eight on
rem instead of %%*, which shift does not change. With --verbose at most nine
rem arguments are accepted, so none is lost.
set "VERBOSE=0"
call :count_arguments %*
if /I "%~1"=="--verbose" (shift /1 & set "VERBOSE=1" & goto arguments_ready)
if /I "%~2"=="--verbose" (shift /2 & set "VERBOSE=1" & goto arguments_ready)
if /I "%~3"=="--verbose" (shift /3 & set "VERBOSE=1" & goto arguments_ready)
if /I "%~4"=="--verbose" (shift /4 & set "VERBOSE=1" & goto arguments_ready)
if /I "%~5"=="--verbose" (shift /5 & set "VERBOSE=1" & goto arguments_ready)
if /I "%~6"=="--verbose" (shift /6 & set "VERBOSE=1" & goto arguments_ready)
if /I "%~7"=="--verbose" (shift /7 & set "VERBOSE=1" & goto arguments_ready)
if /I "%~8"=="--verbose" (shift /8 & set "VERBOSE=1" & goto arguments_ready)
rem shift /9 does not exist; %%9 is simply not passed on.
if /I "%~9"=="--verbose" (set "VERBOSE=1" & goto arguments_ready)
:arguments_ready
if "%VERBOSE%"=="1" if %ARGUMENT_COUNT% GTR 9 goto usage
rem Uninstall has no --verbose (it always shows everything).
if /I "%~1"=="uninstall" goto usage
rem Without --verbose, init-codex gets --brief after the user's arguments (%%*
rem cannot take one after its first word): refuse a trailing option that would
rem take it as its value.
if /I "%LAST_ARGUMENT%"=="--api-key" goto usage
if /I "%LAST_ARGUMENT%"=="--base-url" goto usage
if "%~2"=="" goto usage

set "ARCH=%PROCESSOR_ARCHITECTURE%"
if /I "%ARCH%"=="X86" if not "%PROCESSOR_ARCHITEW6432%"=="" set "ARCH=%PROCESSOR_ARCHITEW6432%"
if /I "%ARCH%"=="AMD64" set "ASSET=saiai-windows-x86_64.exe"
if /I "%ARCH%"=="X64" set "ASSET=saiai-windows-x86_64.exe"
if /I "%ARCH%"=="ARM64" set "ASSET=saiai-windows-aarch64.exe"
if /I "%ARCH%"=="AARCH64" set "ASSET=saiai-windows-aarch64.exe"
if not defined ASSET (
  echo Unsupported Windows architecture: %ARCH% 1>&2
  exit /b 1
)

if not "%SAIAI_DOWNLOAD_BASE%"=="" (
  set "DOWNLOAD_BASE=%SAIAI_DOWNLOAD_BASE%"
) else (
  set "DOWNLOAD_BASE=https://api.saiai.top/saiai-cli"
)
if "%DOWNLOAD_BASE:~-1%"=="/" set "DOWNLOAD_BASE=%DOWNLOAD_BASE:~0,-1%"

if not "%SAIAI_INSTALL_DIR%"=="" (
  set "INSTALL_DIR=%SAIAI_INSTALL_DIR%"
) else if not "%LOCALAPPDATA%"=="" (
  set "INSTALL_DIR=%LOCALAPPDATA%\SAIAI\bin"
) else if not "%USERPROFILE%"=="" (
  set "INSTALL_DIR=%USERPROFILE%\AppData\Local\SAIAI\bin"
) else (
  echo Cannot resolve the per-user install directory. Set SAIAI_INSTALL_DIR. 1>&2
  exit /b 1
)

set "TEMP_ROOT=%TEMP%\saiai-install-%RANDOM%%RANDOM%"
set "MANIFEST=%TEMP_ROOT%\manifest.json"
set "CANDIDATE=%TEMP_ROOT%\saiai.exe"
set "EXPECTED=%TEMP_ROOT%\expected.txt"
set "INSTALLED_HASH=%TEMP_ROOT%\installed-hash.txt"
set "INSTALL_PATH=%INSTALL_DIR%\saiai.exe"
set "BACKUP_PATH=%INSTALL_DIR%\saiai-previous.exe"
set "STAGED_PATH=%INSTALL_DIR%\.saiai.install.%RANDOM%%RANDOM%.exe"
for %%I in ("%INSTALL_PATH%") do set "INSTALL_PATH=%%~fI"
for %%I in ("%BACKUP_PATH%") do set "BACKUP_PATH=%%~fI"
for %%I in ("%STAGED_PATH%") do set "STAGED_PATH=%%~fI"

mkdir "%TEMP_ROOT%" >nul 2>nul
mkdir "%INSTALL_DIR%" >nul 2>nul

if "%VERBOSE%"=="1" echo Checking SAIAI client release metadata...
powershell.exe -NoLogo -NoProfile -NonInteractive -ExecutionPolicy Bypass -Command ^
  "$ErrorActionPreference='Stop'; $ProgressPreference='SilentlyContinue'; [Net.ServicePointManager]::SecurityProtocol=[Net.SecurityProtocolType]::Tls12; $url=$env:DOWNLOAD_BASE.TrimEnd('/')+'/manifest.json'; (New-Object Net.WebClient).DownloadFile($url,$env:MANIFEST)"
if errorlevel 1 goto failed

rem The pipe below is inside the quoted -Command string, which cmd passes on
rem as is: an escaping caret there would reach PowerShell and break the command.
powershell.exe -NoLogo -NoProfile -NonInteractive -ExecutionPolicy Bypass -Command ^
  "$ErrorActionPreference='Stop'; $m=Get-Content -LiteralPath $env:MANIFEST -Raw | ConvertFrom-Json; if ([int]$m.manifest_schema -ne 1) { throw 'Unsupported manifest schema' }; if ([string]$m.client_mode -cne 'local-proxy') { throw 'Release is not a local-proxy client' }; if ([int]$m.configuration_schema_version -ne 1) { throw 'Unsupported configuration schema' }; $p=$m.assets.PSObject.Properties[$env:ASSET]; if ($null -eq $p) { throw 'Asset missing from manifest' }; $sha=[string]$p.Value.sha256; $size=[long]$p.Value.size; $version=[string]$m.version; if ($sha -notmatch '^[0-9a-f]{64}$' -or $size -le 0) { throw 'Invalid asset metadata' }; [IO.File]::WriteAllLines($env:EXPECTED,@($sha,$size.ToString([Globalization.CultureInfo]::InvariantCulture),$version))"
if errorlevel 1 goto failed
set /p EXPECTED_SHA256=<"%EXPECTED%"
set "EXPECTED_SIZE="
set "RELEASE_VERSION="
for /f "skip=1 usebackq tokens=1,* delims=:" %%A in (`findstr /n "^" "%EXPECTED%"`) do (
  if "%%A"=="2" set "EXPECTED_SIZE=%%B"
  if "%%A"=="3" set "RELEASE_VERSION=%%B"
)

if exist "%INSTALL_PATH%\" (
  echo Install path is a directory: %INSTALL_PATH% 1>&2
  goto failed
)

rem SHA-256 through .NET, not Get-FileHash: started from a PowerShell 7 console,
rem Windows PowerShell inherits its module path and may not find Get-FileHash.
set "INSTALLED_MATCHES=0"
set "SAIAI_BINARY_UPDATED=0"
set "ACTUAL_INSTALLED_SHA256="
if exist "%INSTALL_PATH%" (
  powershell.exe -NoLogo -NoProfile -NonInteractive -ExecutionPolicy Bypass -Command ^
    "$ErrorActionPreference='Stop'; $item=Get-Item -LiteralPath $env:INSTALL_PATH -Force; if (($item.Attributes -band [IO.FileAttributes]::ReparsePoint) -ne 0) { throw 'Refusing to use a reparse-point install path' }; $f=[IO.File]::OpenRead($env:INSTALL_PATH); try { $hash=[BitConverter]::ToString([Security.Cryptography.SHA256]::Create().ComputeHash($f)).Replace('-','').ToLowerInvariant() } finally { $f.Dispose() }; [IO.File]::WriteAllText($env:INSTALLED_HASH,$hash)"
  if errorlevel 1 goto failed
  set /p ACTUAL_INSTALLED_SHA256=<"%INSTALLED_HASH%"
)
rem Compared outside the block: inside it, %%ACTUAL_INSTALLED_SHA256%% is expanded
rem when the block is read, before set /p has run.
if defined ACTUAL_INSTALLED_SHA256 if /I "%ACTUAL_INSTALLED_SHA256%"=="%EXPECTED_SHA256%" set "INSTALLED_MATCHES=1"

if "%INSTALLED_MATCHES%"=="1" (
  if "%VERBOSE%"=="1" echo SAIAI %RELEASE_VERSION% is already installed; binary download skipped.
  goto configure
)

if "%VERBOSE%"=="1" (
  echo Downloading %ASSET%...
) else if defined RELEASE_VERSION (
  echo Installing SAIAI %RELEASE_VERSION% ...
) else (
  echo Installing SAIAI ...
)
powershell.exe -NoLogo -NoProfile -NonInteractive -ExecutionPolicy Bypass -Command ^
  "$ErrorActionPreference='Stop'; $ProgressPreference='SilentlyContinue'; [Net.ServicePointManager]::SecurityProtocol=[Net.SecurityProtocolType]::Tls12; $url=$env:DOWNLOAD_BASE.TrimEnd('/')+'/'+$env:ASSET; (New-Object Net.WebClient).DownloadFile($url,$env:CANDIDATE); $item=Get-Item -LiteralPath $env:CANDIDATE; if ($item.Length -ne [long]$env:EXPECTED_SIZE) { throw 'Size mismatch' }; $f=[IO.File]::OpenRead($env:CANDIDATE); try { $hash=[BitConverter]::ToString([Security.Cryptography.SHA256]::Create().ComputeHash($f)).Replace('-','').ToLowerInvariant() } finally { $f.Dispose() }; if ($hash -cne $env:EXPECTED_SHA256) { throw 'SHA-256 mismatch' }"
if errorlevel 1 goto failed

if exist "%INSTALL_PATH%" if not exist "%BACKUP_PATH%" copy /B /Y "%INSTALL_PATH%" "%BACKUP_PATH%" >nul
copy /B /Y "%CANDIDATE%" "%STAGED_PATH%" >nul
if errorlevel 1 goto failed
move /Y "%STAGED_PATH%" "%INSTALL_PATH%" >nul
if errorlevel 1 goto failed
if "%VERBOSE%"=="1" echo Installed SAIAI %RELEASE_VERSION% at %INSTALL_PATH%.
set "SAIAI_BINARY_UPDATED=1"

:configure
rem saiai init prints only warnings and errors with --brief; the summary below
rem replaces its step-by-step lines. Success is its exit code, never its output.
rem Without --verbose the arguments pass on unchanged as %%*.
set "PRODUCT=claude"
if /I "%~1"=="init-codex" set "PRODUCT=codex"
if "%VERBOSE%"=="1" goto configure_verbose
if "%PRODUCT%"=="codex" goto configure_codex
"%INSTALL_PATH%" init --brief %*
set "SAIAI_EXIT=%ERRORLEVEL%"
goto configured

:configure_codex
"%INSTALL_PATH%" %* --brief
set "SAIAI_EXIT=%ERRORLEVEL%"
goto configured

:configure_verbose
if "%PRODUCT%"=="codex" goto configure_codex_verbose
"%INSTALL_PATH%" init %1 %2 %3 %4 %5 %6 %7 %8
set "SAIAI_EXIT=%ERRORLEVEL%"
goto configured

:configure_codex_verbose
"%INSTALL_PATH%" %1 %2 %3 %4 %5 %6 %7 %8
set "SAIAI_EXIT=%ERRORLEVEL%"

:configured
rd /s /q "%TEMP_ROOT%" >nul 2>nul
if "%VERBOSE%"=="1" exit /b %SAIAI_EXIT%
if not "%SAIAI_EXIT%"=="0" goto native_failed
rem The summary names saiai by its full path: this wrapper does not add it to
rem PATH, and a PATH entry is not safe to expand on a cmd line.
set SAIAI_COMMAND="%INSTALL_PATH%"
rem SAIAI_SKIP_START=1 (and only that value) makes saiai init skip the start.
rem No parenthesized blocks: the install path may contain a parenthesis.
if "%PRODUCT%"=="codex" goto summary_codex
if "%SAIAI_SKIP_START%"=="1" goto summary_claude_not_started
echo Done: Claude Code now goes through the SAIAI local proxy.
echo Next: run claude
goto summary_claude_check
:summary_claude_not_started
echo Done: Claude Code is set up for the SAIAI local proxy; setup did not start it.
echo Next: %SAIAI_COMMAND% --environment claude start, then run claude
:summary_claude_check
echo Check: %SAIAI_COMMAND% doctor claude    Remove: %SAIAI_COMMAND% uninstall
exit /b 0

:summary_codex
if "%SAIAI_SKIP_START%"=="1" (
  echo Done: Codex is set up for the SAIAI local proxy; setup did not start it.
) else (
  echo Done: Codex is set up for the SAIAI local proxy.
)
rem `saiai codex` starts the proxy when it is not running.
echo Next: run %SAIAI_COMMAND% codex
echo Check: %SAIAI_COMMAND% doctor codex    Remove: %SAIAI_COMMAND% uninstall
exit /b 0

:native_failed
echo SAIAI setup failed (saiai exited with %SAIAI_EXIT%). Run the same command with --verbose to see every step. 1>&2
exit /b %SAIAI_EXIT%

rem Sets ARGUMENT_COUNT and LAST_ARGUMENT (the last argument, unquoted).
:count_arguments
set "ARGUMENT_COUNT=0"
set "LAST_ARGUMENT="
:count_arguments_next
if [%1]==[] goto :eof
set /a ARGUMENT_COUNT+=1
set "LAST_ARGUMENT=%~1"
shift
goto count_arguments_next

:usage
echo Usage: setup.cmd ^<base_url^> ^<api_key^> [--verbose] 1>&2
echo    or: setup.cmd init-codex ^<base_url^> ^<api_key^> [--websockets] [--verbose] 1>&2
echo    or: setup.cmd uninstall [--yes] [--dry-run] [--forget-unknown-environments] 1>&2
exit /b 2

rem The installed client is the only uninstall executor.
:uninstall
set "UNINSTALL_EXE="
if not "%SAIAI_INSTALL_DIR%"=="" (
  set "UNINSTALL_EXE=%SAIAI_INSTALL_DIR%\saiai.exe"
) else if not "%LOCALAPPDATA%"=="" (
  set "UNINSTALL_EXE=%LOCALAPPDATA%\SAIAI\bin\saiai.exe"
) else if not "%USERPROFILE%"=="" (
  set "UNINSTALL_EXE=%USERPROFILE%\AppData\Local\SAIAI\bin\saiai.exe"
)
if not defined UNINSTALL_EXE goto uninstall_missing
if not exist "%UNINSTALL_EXE%" goto uninstall_missing
"%UNINSTALL_EXE%" %*
exit /b %ERRORLEVEL%

:uninstall_missing
echo SAIAI is not installed in the default location. Uninstall from PowerShell instead: 1>&2
echo   irm https://api.saiai.top/saiai-cli/setup.ps1 ^| iex; Invoke-Saiai uninstall 1>&2
exit /b 1

:failed
del /F /Q "%STAGED_PATH%" >nul 2>nul
rd /s /q "%TEMP_ROOT%" >nul 2>nul
echo SAIAI setup failed. 1>&2
if not "%VERBOSE%"=="1" echo Run the same command with --verbose to see every step. 1>&2
exit /b 1
