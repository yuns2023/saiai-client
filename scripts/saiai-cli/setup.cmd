@echo off
setlocal EnableExtensions DisableDelayedExpansion

rem Install or reuse SAIAI, apply config, and start the Claude local proxy.
rem A variable named ERRORLEVEL would hide the real exit code of a program.
set "ERRORLEVEL="
if /I "%~1"=="uninstall" goto uninstall
if /I "%~1"=="init-antigravity" if not "%~1"=="init-antigravity" goto usage
if /I "%~1"=="init-grok" if not "%~1"=="init-grok" goto usage
if /I "%~1"=="init-codex" if not "%~1"=="init-codex" goto usage

rem Setup prints a short summary; SAIAI_SETUP_VERBOSE=1 shows every step and the
rem full saiai init output. Warnings and errors always show. The arguments are
rem passed on to saiai exactly as given (%%*), never rebuilt: cmd would split an
rem unquoted value at = , or ; when rebuilding. So a --verbose argument cannot be
rem removed and is refused instead.
set "VERBOSE=0"
if "%SAIAI_SETUP_VERBOSE%"=="1" set "VERBOSE=1"
if "%~2"=="" goto usage
set "PRODUCT=claude"
if "%~1"=="init-codex" set "PRODUCT=codex"
if "%~1"=="init-antigravity" set "PRODUCT=antigravity"
if "%~1"=="init-grok" set "PRODUCT=grok"
rem Look at every argument (only to check it; %%* stays as given).
set "LAST_ARGUMENT="
:scan_arguments
if [%1]==[] goto arguments_scanned
if /I "%~1"=="--verbose" goto verbose_argument
set "LAST_ARGUMENT=%~1"
shift
goto scan_arguments
:arguments_scanned
rem Without verbose output, init-codex gets --brief after the user's arguments
rem (%%* cannot take one after its first word): refuse a trailing option that
rem would take it as its value (exit 2).
if /I "%LAST_ARGUMENT%"=="--api-key" goto usage
if /I "%LAST_ARGUMENT%"=="--base-url" goto usage

set "ARCH=%PROCESSOR_ARCHITECTURE%"
if /I "%ARCH%"=="X86" if not "%PROCESSOR_ARCHITEW6432%"=="" set "ARCH=%PROCESSOR_ARCHITEW6432%"
if /I "%ARCH%"=="AMD64" set "ASSET=saiai-windows-x86_64.exe"
if /I "%ARCH%"=="X64" set "ASSET=saiai-windows-x86_64.exe"
if /I "%ARCH%"=="ARM64" set "ASSET=saiai-windows-aarch64.exe"
if /I "%ARCH%"=="AARCH64" set "ASSET=saiai-windows-aarch64.exe"
if not defined ASSET (
  echo Unsupported Windows architecture: %ARCH% 1>&2
  goto failed_early
)

if not "%SAIAI_DOWNLOAD_BASE%"=="" (
  set "DOWNLOAD_BASE=%SAIAI_DOWNLOAD_BASE%"
) else (
  set "DOWNLOAD_BASE=https://api.saiai.top/saiai-cli"
)
if "%DOWNLOAD_BASE:~-1%"=="/" set "DOWNLOAD_BASE=%DOWNLOAD_BASE:~0,-1%"

call :install_dir_state
if "%INSTALL_DIR_STATE%"=="invalid" exit /b 2
if "%INSTALL_DIR_STATE%"=="unchecked" goto failed_early
if "%INSTALL_DIR_STATE%"=="valid" goto use_saiai_install_dir
if not "%LOCALAPPDATA%"=="" goto use_localappdata_install_dir
if not "%USERPROFILE%"=="" goto use_userprofile_install_dir
echo Cannot resolve the per-user install directory. Set SAIAI_INSTALL_DIR. 1>&2
goto failed_early
:use_saiai_install_dir
set "INSTALL_DIR=%SAIAI_INSTALL_DIR%"
goto install_dir_selected
:use_localappdata_install_dir
set "INSTALL_DIR=%LOCALAPPDATA%\SAIAI\bin"
goto install_dir_selected
:use_userprofile_install_dir
set "INSTALL_DIR=%USERPROFILE%\AppData\Local\SAIAI\bin"
:install_dir_selected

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

if exist "%INSTALL_PATH%\" goto install_path_is_dir
goto install_path_ok
:install_path_is_dir
echo Install path is a directory: %INSTALL_PATH% 1>&2
goto failed
:install_path_ok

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
rem The arguments always pass on unchanged as %%*.
if "%VERBOSE%"=="1" goto configure_verbose
if "%PRODUCT%"=="codex" goto configure_codex
if "%PRODUCT%"=="antigravity" goto configure_codex
if "%PRODUCT%"=="grok" goto configure_codex
"%INSTALL_PATH%" init --brief %*
set "SAIAI_EXIT=%ERRORLEVEL%"
goto configured

:configure_codex
"%INSTALL_PATH%" %* --brief
set "SAIAI_EXIT=%ERRORLEVEL%"
goto configured

:configure_verbose
if "%PRODUCT%"=="codex" goto configure_codex_verbose
if "%PRODUCT%"=="antigravity" goto configure_codex_verbose
if "%PRODUCT%"=="grok" goto configure_codex_verbose
"%INSTALL_PATH%" init %*
set "SAIAI_EXIT=%ERRORLEVEL%"
goto configured

:configure_codex_verbose
"%INSTALL_PATH%" %*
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
if "%PRODUCT%"=="antigravity" goto summary_antigravity
if "%PRODUCT%"=="grok" goto summary_grok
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

:summary_antigravity
if "%SAIAI_SKIP_START%"=="1" goto summary_antigravity_not_started
echo Done: Antigravity now goes through the SAIAI local proxy.
echo Next: run agy (in a new terminal) or %SAIAI_COMMAND% agy
goto summary_antigravity_check
:summary_antigravity_not_started
echo Done: Antigravity is set up for the SAIAI local proxy; setup did not start it.
echo Next: %SAIAI_COMMAND% --environment default start, then run agy (in a new terminal) or %SAIAI_COMMAND% agy
:summary_antigravity_check
echo Check: %SAIAI_COMMAND% doctor antigravity    Disable: %SAIAI_COMMAND% agy logout    Remove all: %SAIAI_COMMAND% uninstall
exit /b 0

:summary_grok
if "%SAIAI_SKIP_START%"=="1" goto summary_grok_not_started
echo Done: Grok now goes through the SAIAI local proxy.
echo Next: run grok (in a new terminal) or %SAIAI_COMMAND% grok
goto summary_grok_check
:summary_grok_not_started
echo Done: Grok is set up for the SAIAI local proxy; setup did not start it.
echo Next: %SAIAI_COMMAND% --environment default start, then run grok (in a new terminal) or %SAIAI_COMMAND% grok
:summary_grok_check
echo Check: %SAIAI_COMMAND% doctor grok    Disable: %SAIAI_COMMAND% grok logout    Remove all: %SAIAI_COMMAND% uninstall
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
echo SAIAI setup failed (saiai exited with %SAIAI_EXIT%). To see every step, run set SAIAI_SETUP_VERBOSE=1 and then the same command again. 1>&2
exit /b %SAIAI_EXIT%

:verbose_argument
echo setup.cmd takes no --verbose argument: its arguments go to saiai unchanged. 1>&2
echo To see every step, run set SAIAI_SETUP_VERBOSE=1 and then the same command again. 1>&2
goto usage

:failed_early
if not "%VERBOSE%"=="1" echo To see every step, run set SAIAI_SETUP_VERBOSE=1 and then the same command again. 1>&2
exit /b 1

:usage
echo Usage: setup.cmd ^<base_url^> ^<api_key^> 1>&2
echo    or: setup.cmd init-codex ^<base_url^> ^<api_key^> [--websockets] 1>&2
echo    or: setup.cmd init-antigravity ^<base_url^> ^<api_key^> [--replace] 1>&2
echo    or: setup.cmd init-grok ^<base_url^> ^<api_key^> [--replace] 1>&2
echo    or: setup.cmd uninstall [--yes] [--dry-run] [--forget-unknown-environments] 1>&2
echo Every step is shown with SAIAI_SETUP_VERBOSE=1 set. 1>&2
exit /b 2

rem The installed client is the only uninstall executor.
:uninstall
call :install_dir_state
if "%INSTALL_DIR_STATE%"=="invalid" exit /b 2
if "%INSTALL_DIR_STATE%"=="unchecked" exit /b 1
set "UNINSTALL_EXE="
if "%INSTALL_DIR_STATE%"=="valid" goto uninstall_use_saiai_install_dir
if not "%LOCALAPPDATA%"=="" goto uninstall_use_localappdata
if not "%USERPROFILE%"=="" goto uninstall_use_userprofile
goto uninstall_missing
:uninstall_use_saiai_install_dir
set "UNINSTALL_EXE=%SAIAI_INSTALL_DIR%\saiai.exe"
goto uninstall_exe_selected
:uninstall_use_localappdata
set "UNINSTALL_EXE=%LOCALAPPDATA%\SAIAI\bin\saiai.exe"
goto uninstall_exe_selected
:uninstall_use_userprofile
set "UNINSTALL_EXE=%USERPROFILE%\AppData\Local\SAIAI\bin\saiai.exe"
:uninstall_exe_selected
if not defined UNINSTALL_EXE goto uninstall_missing
if not exist "%UNINSTALL_EXE%" goto uninstall_missing
"%UNINSTALL_EXE%" %*
exit /b %ERRORLEVEL%

:uninstall_missing
echo SAIAI is not installed in the default location. Uninstall from PowerShell instead: 1>&2
echo   irm https://api.saiai.top/saiai-cli/setup.ps1 ^| iex; Invoke-Saiai uninstall 1>&2
exit /b 1

rem SAIAI_INSTALL_DIR as `saiai uninstall` reads it (kernel src/lib.rs
rem env_dir_override, src/uninstall.rs explicit_install_dir_ok; the same rule
rem as Get-SaiaiInstallDirectoryState in setup.ps1). Sets INSTALL_DIR_STATE:
rem unset (missing, empty or only whitespace: the default directory), valid
rem (absolute without a `..` component, as Rust reads a Windows path), invalid
rem (the reason is shown; the uninstall would refuse it) or unchecked. The value
rem is read by PowerShell from the environment: cmd never expands it into the
rem check (only afterwards, as a valid directory).
:install_dir_state
set "INSTALL_DIR_STATE=unset"
if not defined SAIAI_INSTALL_DIR exit /b 0
powershell.exe -NoLogo -NoProfile -NonInteractive -ExecutionPolicy Bypass -Command ^
  "$ErrorActionPreference='Stop'; $v=[string]$env:SAIAI_INSTALL_DIR; if ([string]::IsNullOrWhiteSpace($v)) { exit 3 }; $o=[StringComparison]::Ordinal; $e={ param([int]$s, [bool]$x) for ($i=$s; $i -lt $v.Length; $i++) { if ($v[$i] -ceq [char]'\' -or (-not $x -and $v[$i] -ceq [char]'/')) { return $i } }; return $v.Length }; $q={ param([int]$i) $i -lt $v.Length -and ($v[$i] -ceq [char]'\' -or $v[$i] -ceq [char]'/') }; $d={ param([int]$i) if ($i+1 -ge $v.Length -or $v[$i+1] -cne [char]':') { return $false }; $c=[int]$v[$i]; return ($c -ge 65 -and $c -le 90) -or ($c -ge 97 -and $c -le 122) }; $h=$v.Substring(0, [Math]::Min(8, $v.Length)).Replace('/', '\'); $w=$false; $n=-1; if ($h.StartsWith('\\', $o)) { if ($h.StartsWith('\\?\', $o) -and $v.Substring(0, 4).IndexOf([char]'/') -lt 0) { $w=$true; if ($h.StartsWith('\\?\UNC\', $o)) { $a=& $e 8 $true; $n=$a; if ($a -lt $v.Length) { $b=& $e ($a+1) $true; if ($b -gt $a+1) { $n=$b } } } elseif ((& $d 4) -and ($v.Length -eq 6 -or (& $q 6))) { $n=6 } else { $n=& $e 4 $true } } elseif ($h.StartsWith('\\.\', $o)) { $n=& $e 4 $false } else { $a=& $e 2 $false; if ($a -gt 2 -and $a -lt $v.Length) { $b=& $e ($a+1) $false; if ($b -gt $a+1) { $n=$b } } } } elseif ((& $d 0) -and (& $q 2)) { $n=2 }; if ($n -ge 0) { $r=$v.Substring($n); if (& $q $n) { $r=$r.Substring(1) }; [char[]]$p=if ($w) { '\' } else { '\/' }; if (-not ($r.Split($p) | Where-Object { [string]::Equals($_, '..', $o) })) { exit 0 } }; [Console]::Error.WriteLine('SAIAI_INSTALL_DIR must be an absolute path without `..` components, got ' + $v + '; nothing was changed.'); [Console]::Error.WriteLine('Set it to the full path of the directory (as `saiai uninstall` requires), or unset it to use the default directory.'); exit 2"
set "INSTALL_DIR_CHECK=%ERRORLEVEL%"
set "INSTALL_DIR_STATE=unchecked"
if "%INSTALL_DIR_CHECK%"=="0" set "INSTALL_DIR_STATE=valid"
if "%INSTALL_DIR_CHECK%"=="2" set "INSTALL_DIR_STATE=invalid"
if "%INSTALL_DIR_CHECK%"=="3" set "INSTALL_DIR_STATE=unset"
if "%INSTALL_DIR_STATE%"=="unchecked" echo Could not check SAIAI_INSTALL_DIR with PowerShell (exit %INSTALL_DIR_CHECK%); nothing was changed. 1>&2
exit /b 0

:failed
del /F /Q "%STAGED_PATH%" >nul 2>nul
rd /s /q "%TEMP_ROOT%" >nul 2>nul
echo SAIAI setup failed. 1>&2
if not "%VERBOSE%"=="1" echo To see every step, run set SAIAI_SETUP_VERBOSE=1 and then the same command again. 1>&2
exit /b 1
