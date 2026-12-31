param([Parameter(Mandatory = $true)][string]$WrapperPath)
$ErrorActionPreference = 'Stop'
. $WrapperPath
$temporary = Join-Path ([IO.Path]::GetTempPath()) ('saiai-wrapper-scope-' + [guid]::NewGuid().ToString('N'))
$null = New-Item -ItemType Directory -Path $temporary
$names = @('CODEX_HOME', 'CLAUDE_CONFIG_DIR', 'SAIAI_HOME', 'SAIAI_WRAPPER_CALLS', 'USERPROFILE')
$saved = @{}
foreach ($name in $names) { $saved[$name] = [Environment]::GetEnvironmentVariable($name, 'Process') }
try {
    $env:USERPROFILE = Join-Path $temporary 'home'
    $env:SAIAI_HOME = Join-Path $env:USERPROFILE '.saiai'
    $env:CODEX_HOME = Join-Path $temporary 'codex-project'
    $env:CLAUDE_CONFIG_DIR = Join-Path $temporary 'claude-project'
    $env:SAIAI_WRAPPER_CALLS = Join-Path $temporary 'calls.txt'
    $legacy = Join-Path $temporary 'legacy.cmd'
    $modern = Join-Path $temporary 'modern.cmd'
    $template = @'
@echo off
if "%~1"=="--help" (
  echo HELP_TEXT
  exit /b 0
)
echo %*>>"%SAIAI_WRAPPER_CALLS%"
exit /b 0
'@
    [IO.File]::WriteAllText($legacy, $template.Replace('HELP_TEXT', 'legacy client'), [Text.Encoding]::ASCII)
    [IO.File]::WriteAllText($modern, $template.Replace('HELP_TEXT', '--environment claude codex default'), [Text.Encoding]::ASCII)
    Stop-SaiaiForReplacement -Path $legacy -Product codex
    if (Test-Path $env:SAIAI_WRAPPER_CALLS) { throw 'project setup called the legacy shared stop' }
    Stop-SaiaiForReplacement -Path $modern -Product codex
    $calls = [IO.File]::ReadAllText($env:SAIAI_WRAPPER_CALLS).Trim()
    if ($calls -cne '--environment codex stop') { throw 'modern wrapper did not select the product environment' }
    Remove-Item $env:SAIAI_WRAPPER_CALLS
    $env:CODEX_HOME = $null
    Stop-SaiaiForReplacement -Path $legacy -Product codex
    if ([IO.File]::ReadAllText($env:SAIAI_WRAPPER_CALLS).Trim() -cne 'stop') { throw 'legacy default update was not preserved' }
    Remove-Item $env:SAIAI_WRAPPER_CALLS
    $env:SAIAI_HOME = Join-Path $temporary 'separate-root'
    Stop-SaiaiForReplacement -Path $legacy -Product codex
    if (Test-Path $env:SAIAI_WRAPPER_CALLS) { throw 'custom root setup stopped the legacy shared proxy' }

    # Antigravity Stop-SaiaiForReplacement routing (modern -> default; legacy ignores CLAUDE_CONFIG_DIR/CODEX_HOME and honors SAIAI_HOME).
    $env:SAIAI_HOME = Join-Path $env:USERPROFILE '.saiai'
    $env:CODEX_HOME = Join-Path $temporary 'codex-project'
    $env:CLAUDE_CONFIG_DIR = Join-Path $temporary 'claude-project'
    Stop-SaiaiForReplacement -Path $modern -Product antigravity
    if ([IO.File]::ReadAllText($env:SAIAI_WRAPPER_CALLS).Trim() -cne '--environment default stop') { throw 'modern antigravity wrapper did not stop default environment' }
    Remove-Item $env:SAIAI_WRAPPER_CALLS
    Stop-SaiaiForReplacement -Path $legacy -Product antigravity
    if ([IO.File]::ReadAllText($env:SAIAI_WRAPPER_CALLS).Trim() -cne 'stop') { throw 'legacy antigravity wrapper with default SAIAI_HOME did not stop' }
    Remove-Item $env:SAIAI_WRAPPER_CALLS
    $env:SAIAI_HOME = $null
    Stop-SaiaiForReplacement -Path $legacy -Product antigravity
    if ([IO.File]::ReadAllText($env:SAIAI_WRAPPER_CALLS).Trim() -cne 'stop') { throw 'legacy antigravity wrapper with unset SAIAI_HOME did not stop' }
    Remove-Item $env:SAIAI_WRAPPER_CALLS
    $env:SAIAI_HOME = Join-Path $temporary 'separate-root'
    Stop-SaiaiForReplacement -Path $legacy -Product antigravity
    if (Test-Path $env:SAIAI_WRAPPER_CALLS) { throw 'legacy antigravity wrapper with custom SAIAI_HOME stopped legacy proxy' }
    $emptyHomeRejected = $false
    $env:SAIAI_HOME = '   '
    try { Stop-SaiaiForReplacement -Path $legacy -Product antigravity } catch { $emptyHomeRejected = $_.Exception.Message.Contains('SAIAI_HOME is empty') }
    if (-not $emptyHomeRejected) { throw 'legacy antigravity wrapper did not reject whitespace SAIAI_HOME' }
    $env:SAIAI_HOME = Join-Path $env:USERPROFILE '.saiai'

    # Grok Stop-SaiaiForReplacement routing (modern -> default; legacy ignores CLAUDE_CONFIG_DIR/CODEX_HOME and honors SAIAI_HOME).
    Stop-SaiaiForReplacement -Path $modern -Product grok
    if ([IO.File]::ReadAllText($env:SAIAI_WRAPPER_CALLS).Trim() -cne '--environment default stop') { throw 'modern grok wrapper did not stop default environment' }
    Remove-Item $env:SAIAI_WRAPPER_CALLS
    Stop-SaiaiForReplacement -Path $legacy -Product grok
    if ([IO.File]::ReadAllText($env:SAIAI_WRAPPER_CALLS).Trim() -cne 'stop') { throw 'legacy grok wrapper with default SAIAI_HOME did not stop' }
    Remove-Item $env:SAIAI_WRAPPER_CALLS
    $env:SAIAI_HOME = Join-Path $temporary 'separate-root'
    Stop-SaiaiForReplacement -Path $legacy -Product grok
    if (Test-Path $env:SAIAI_WRAPPER_CALLS) { throw 'legacy grok wrapper with custom SAIAI_HOME stopped legacy proxy' }
    $env:SAIAI_HOME = Join-Path $env:USERPROFILE '.saiai'
    Write-Host 'Windows wrapper environment routing passed; no real service or network operations'

    # Short and --verbose setup output, in child processes whose console
    # output is read back. The native client and the user PATH change are
    # replaced: no real service, registry or network operation.
    $env:CODEX_HOME = $null
    $env:CLAUDE_CONFIG_DIR = $null
    $env:SAIAI_HOME = Join-Path $env:USERPROFILE '.saiai'
    $powerShell = [Diagnostics.Process]::GetCurrentProcess().MainModule.FileName
    $escapedWrapper = $WrapperPath.Replace("'", "''")
    function Invoke-WrapperChild {
        param([string]$Body, [hashtable]$Environment = @{})
        $script = @"
`$ErrorActionPreference = 'Stop'
. '$escapedWrapper'
function Add-SaiaiPath { param([string]`$Directory) `$env:Path = "`$Directory;`$env:Path" }
function Invoke-SaiaiNative {
    param([string]`$Path, [string[]]`$Arguments)
    [IO.File]::WriteAllLines(`$env:SAIAI_WRAPPER_CALLS, [string[]]`$Arguments)
    [Console]::Out.WriteLine('NATIVE_INFO_LINE')
    return [int]`$env:SAIAI_TEST_EXIT
}
$Body
"@
        # A script file, not -EncodedCommand: with that, host output arrives
        # serialized (CLIXML) instead of as the console text a user sees.
        $scriptPath = Join-Path $temporary ('child-' + [guid]::NewGuid().ToString('N') + '.ps1')
        [IO.File]::WriteAllText($scriptPath, $script, [Text.Encoding]::UTF8)
        $startInfo = New-Object Diagnostics.ProcessStartInfo
        $startInfo.FileName = $powerShell
        $startInfo.Arguments = '-NoProfile -NonInteractive -ExecutionPolicy Bypass -File "' + $scriptPath + '"'
        $startInfo.UseShellExecute = $false
        $startInfo.RedirectStandardOutput = $true
        $startInfo.RedirectStandardError = $true
        foreach ($name in $Environment.Keys) { $startInfo.EnvironmentVariables[$name] = [string]$Environment[$name] }
        $process = [Diagnostics.Process]::Start($startInfo)
        $stderr = $process.StandardError.ReadToEndAsync()
        $stdout = $process.StandardOutput.ReadToEnd()
        $process.WaitForExit()
        $result = [pscustomobject]@{ ExitCode = $process.ExitCode; Output = $stdout; Error = $stderr.Result }
        $process.Dispose()
        return $result
    }
    function Get-Lines { param([string]$Text) return @($Text -split "`r?`n" | Where-Object { $_ -ne '' }) }
    function Assert-Lines {
        param($Actual, [string[]]$Expected, [string]$Message)
        if ((@($Actual) -join "`n") -cne ($Expected -join "`n")) { throw "$Message`n$(@($Actual) -join "`n")" }
    }

    # A stop for replacement: -Quiet shows the stop's output only on failure.
    $stopping = Join-Path $temporary 'stopping.cmd'
    [IO.File]::WriteAllText($stopping, "@echo off`r`nif `"%~1`"==`"--help`" (`r`n  echo --environment claude codex default`r`n  exit /b 0`r`n)`r`necho STOP_INFO_LINE`r`nexit /b %SAIAI_TEST_STOP_EXIT%`r`n", [Text.Encoding]::ASCII)
    $escapedStopping = $stopping.Replace("'", "''")
    $quietStop = Invoke-WrapperChild "Stop-SaiaiForReplacement -Path '$escapedStopping' -Product claude -Quiet" @{ SAIAI_TEST_STOP_EXIT = '0' }
    if ($quietStop.ExitCode -ne 0 -or $quietStop.Output.Contains('STOP_INFO_LINE') -or $quietStop.Output.Contains('Stopping')) { throw "quiet stop printed its output: $($quietStop.Output)" }
    $loudStop = Invoke-WrapperChild "Stop-SaiaiForReplacement -Path '$escapedStopping' -Product claude" @{ SAIAI_TEST_STOP_EXIT = '0' }
    if (-not $loudStop.Output.Contains('STOP_INFO_LINE') -or -not $loudStop.Output.Contains('Stopping only the selected SAIAI environment')) { throw "stop output differs: $($loudStop.Output)" }
    $failedStop = Invoke-WrapperChild "Stop-SaiaiForReplacement -Path '$escapedStopping' -Product claude -Quiet" @{ SAIAI_TEST_STOP_EXIT = '5' }
    if ($failedStop.ExitCode -eq 0 -or -not $failedStop.Output.Contains('STOP_INFO_LINE') -or -not $failedStop.Error.Contains('could not be stopped before update (exit 5)')) {
        throw "failed quiet stop hid its output: $($failedStop.Output) $($failedStop.Error)"
    }
    $agyQuietStop = Invoke-WrapperChild "Stop-SaiaiForReplacement -Path '$escapedStopping' -Product antigravity -Quiet" @{ SAIAI_TEST_STOP_EXIT = '0' }
    if ($agyQuietStop.ExitCode -ne 0 -or $agyQuietStop.Output.Contains('STOP_INFO_LINE') -or $agyQuietStop.Output.Contains('Stopping')) { throw "quiet antigravity stop printed its output: $($agyQuietStop.Output)" }
    $agyLoudStop = Invoke-WrapperChild "Stop-SaiaiForReplacement -Path '$escapedStopping' -Product antigravity" @{ SAIAI_TEST_STOP_EXIT = '0' }
    if (-not $agyLoudStop.Output.Contains('STOP_INFO_LINE') -or -not $agyLoudStop.Output.Contains('Stopping only the selected SAIAI environment')) { throw "loud antigravity stop output differs: $($agyLoudStop.Output)" }
    $agyFailedStop = Invoke-WrapperChild "Stop-SaiaiForReplacement -Path '$escapedStopping' -Product antigravity -Quiet" @{ SAIAI_TEST_STOP_EXIT = '6' }
    if ($agyFailedStop.ExitCode -eq 0 -or -not $agyFailedStop.Output.Contains('STOP_INFO_LINE') -or -not $agyFailedStop.Error.Contains('could not be stopped before update (exit 6)')) {
        throw "failed quiet antigravity stop hid its output: $($agyFailedStop.Output) $($agyFailedStop.Error)"
    }

    # A local release: manifest and a stand-in asset (never run).
    $bundle = Join-Path $temporary 'bundle'
    $null = New-Item -ItemType Directory -Path $bundle
    $assetName = Get-SaiaiAssetName
    $assetBytes = [Text.Encoding]::ASCII.GetBytes('TEST_ONLY_STAND_IN_ASSET')
    [IO.File]::WriteAllBytes((Join-Path $bundle $assetName), $assetBytes)
    $assetHash = (Get-SaiaiSha256 -Path (Join-Path $bundle $assetName))
    $manifestText = '{"manifest_schema":1,"client_mode":"local-proxy","configuration_schema_version":1,"version":"9.9.9","assets":{"' + $assetName + '":{"sha256":"' + $assetHash + '","size":' + $assetBytes.Length + '}}}'
    [IO.File]::WriteAllText((Join-Path $bundle 'manifest.json'), $manifestText, [Text.Encoding]::ASCII)
    $setupEnvironment = @{
        SAIAI_DOWNLOAD_BASE = ([Uri]$bundle).AbsoluteUri
        SAIAI_INSTALL_DIR = Join-Path $temporary 'install'
        SAIAI_TEST_EXIT = '0'
        SAIAI_SKIP_START = ''
    }
    $calls = $env:SAIAI_WRAPPER_CALLS
    if (Test-Path $calls) { Remove-Item $calls }

    $first = Invoke-WrapperChild "exit (Invoke-Saiai 'https://gateway.example.test' 'TEST_ONLY_KEY')" $setupEnvironment
    if ($first.ExitCode -ne 0) { throw "default setup failed: $($first.Output) $($first.Error)" }
    Assert-Lines (Get-Lines ([IO.File]::ReadAllText($calls))) @('init', '--brief', 'https://gateway.example.test', 'TEST_ONLY_KEY') 'default setup did not pass --brief after the subcommand'
    Assert-Lines (Get-Lines $first.Output) @(
        'Installing SAIAI 9.9.9 ...',
        'NATIVE_INFO_LINE',
        'Done: Claude Code now goes through the SAIAI local proxy.',
        'Next: run claude',
        'Check: saiai doctor claude    Remove: saiai uninstall'
    ) 'unexpected default setup output'
    if ($first.Error -or $first.Output.Contains('TEST_ONLY_KEY')) { throw "default setup printed an error or the key: $($first.Error)" }

    foreach ($form in @("Invoke-Saiai 'https://gateway.example.test' 'TEST_ONLY_KEY' --verbose", "Invoke-Saiai -Verbose 'https://gateway.example.test' 'TEST_ONLY_KEY'", "Invoke-Saiai '--verbose' 'https://gateway.example.test' 'TEST_ONLY_KEY'")) {
        $verbose = Invoke-WrapperChild "exit ($form)" $setupEnvironment
        if ($verbose.ExitCode -ne 0) { throw "$form failed: $($verbose.Output) $($verbose.Error)" }
        Assert-Lines (Get-Lines ([IO.File]::ReadAllText($calls))) @('init', 'https://gateway.example.test', 'TEST_ONLY_KEY') "$form passed an option on"
        Assert-Lines (Get-Lines $verbose.Output) @(
            'Checking SAIAI client release metadata...',
            'SAIAI 9.9.9 is already installed; binary download skipped.',
            'NATIVE_INFO_LINE'
        ) "unexpected $form output"
    }

    $codex = Invoke-WrapperChild "exit (Invoke-Saiai init-codex 'https://gateway.example.test/v1' 'TEST_ONLY_KEY' --websockets)" $setupEnvironment
    if ($codex.ExitCode -ne 0) { throw "default Codex setup failed: $($codex.Output) $($codex.Error)" }
    Assert-Lines (Get-Lines ([IO.File]::ReadAllText($calls))) @('init-codex', '--brief', 'https://gateway.example.test/v1', 'TEST_ONLY_KEY', '--websockets') 'default Codex setup arguments differ'
    Assert-Lines (Get-Lines $codex.Output) @(
        'NATIVE_INFO_LINE',
        'Done: Codex is set up for the SAIAI local proxy.',
        'Next: run saiai codex',
        'Check: saiai doctor codex    Remove: saiai uninstall'
    ) 'unexpected default Codex setup output'

    # Antigravity Gateway mode: exact argv (zero empty entries), summary, verbose forms, skip-start, standalone -NewTerminal, bare and mixed-case refusals.
    $agy = Invoke-WrapperChild "exit (Invoke-Saiai init-antigravity 'https://gateway.example.test' 'TEST_ONLY_AGY_KEY' --replace)" $setupEnvironment
    if ($agy.ExitCode -ne 0) { throw "default Antigravity setup failed: $($agy.Output) $($agy.Error)" }
    $rawAgyArgs = @([IO.File]::ReadAllLines($calls))
    Assert-Lines $rawAgyArgs @('init-antigravity', '--brief', 'https://gateway.example.test', 'TEST_ONLY_AGY_KEY', '--replace') 'default Antigravity setup arguments differ'
    Assert-Lines (Get-Lines $agy.Output) @(
        'NATIVE_INFO_LINE',
        'Done: Antigravity now goes through the SAIAI local proxy.',
        'Next: run agy (in a new terminal) or saiai agy',
        'Check: saiai doctor antigravity    Disable: saiai agy logout    Remove all: saiai uninstall'
    ) 'unexpected default Antigravity setup output'
    if ($agy.Error -or $agy.Output.Contains('TEST_ONLY_AGY_KEY')) { throw "default Antigravity setup leaked error or key: $($agy.Error)" }

    foreach ($form in @("Invoke-Saiai init-antigravity 'https://gateway.example.test' 'TEST_ONLY_AGY_KEY' --verbose", "Invoke-Saiai -Verbose init-antigravity 'https://gateway.example.test' 'TEST_ONLY_AGY_KEY'")) {
        $agyVerbose = Invoke-WrapperChild "exit ($form)" $setupEnvironment
        if ($agyVerbose.ExitCode -ne 0) { throw "$form failed: $($agyVerbose.Output) $($agyVerbose.Error)" }
        $rawVerboseArgs = @([IO.File]::ReadAllLines($calls))
        Assert-Lines $rawVerboseArgs @('init-antigravity', 'https://gateway.example.test', 'TEST_ONLY_AGY_KEY') "$form arguments differ or contain empty element"
        if ($agyVerbose.Output.Contains('Done:')) { throw "$form printed short summary" }
    }
    $agyEnvVerbose = $setupEnvironment.Clone()
    $agyEnvVerbose.SAIAI_SETUP_VERBOSE = '1'
    $agyByEnv = Invoke-WrapperChild "exit (Invoke-Saiai init-antigravity 'https://gateway.example.test' 'TEST_ONLY_AGY_KEY')" $agyEnvVerbose
    if ($agyByEnv.ExitCode -ne 0) { throw "SAIAI_SETUP_VERBOSE=1 Antigravity setup failed: $($agyByEnv.Output) $($agyByEnv.Error)" }
    Assert-Lines @([IO.File]::ReadAllLines($calls)) @('init-antigravity', 'https://gateway.example.test', 'TEST_ONLY_AGY_KEY') 'SAIAI_SETUP_VERBOSE=1 Antigravity arguments differ'
    if (-not $agyByEnv.Output.Contains('Checking SAIAI client release metadata...') -or $agyByEnv.Output.Contains('Done:')) { throw "SAIAI_SETUP_VERBOSE=1 Antigravity output differs" }

    $agyNotStarted = $setupEnvironment.Clone()
    $agyNotStarted.SAIAI_SKIP_START = '1'
    $agySkipped = Invoke-WrapperChild "exit (Invoke-Saiai init-antigravity 'https://gateway.example.test' 'TEST_ONLY_AGY_KEY')" $agyNotStarted
    Assert-Lines (Get-Lines $agySkipped.Output) @(
        'NATIVE_INFO_LINE',
        'Done: Antigravity is set up for the SAIAI local proxy; setup did not start it.',
        'Next: saiai --environment default start, then run agy (in a new terminal) or saiai agy',
        'Check: saiai doctor antigravity    Disable: saiai agy logout    Remove all: saiai uninstall'
    ) 'unexpected SAIAI_SKIP_START=1 Antigravity output'
    $agyStandalone = Invoke-WrapperChild "function Add-SaiaiPath { param([string]`$Directory) `$env:Path = `"`$Directory;`$env:Path`"; `$script:SaiaiPathAdded = `$true }`r`n`$script:SaiaiStandalone = `$true`r`nexit (Invoke-Saiai init-antigravity 'https://gateway.example.test' 'TEST_ONLY_AGY_KEY')" $agyNotStarted
    Assert-Lines (Get-Lines $agyStandalone.Output) @(
        'NATIVE_INFO_LINE',
        'Done: Antigravity is set up for the SAIAI local proxy; setup did not start it.',
        'Next: saiai --environment default start, then run agy or saiai agy  (in a new terminal)',
        'Check: saiai doctor antigravity    Disable: saiai agy logout    Remove all: saiai uninstall  (in a new terminal)'
    ) 'unexpected standalone Antigravity output'

    # Antigravity session PATH promotion: when shims exists and setup runs in
    # the caller's session (iex), shims is placed first on $env:Path without
    # duplicates and the summary omits "(in a new terminal)". Standalone runs,
    # missing shims, and failed init keep the safe behavior.
    $agyShimsRoot = Join-Path $temporary 'agy-shims-home'
    $agyShimsDir = Join-Path $agyShimsRoot 'shims'
    $agyOtherDir = Join-Path $temporary 'agy-other-bin'
    $agyThirdDir = Join-Path $temporary 'agy-third-bin'
    $null = New-Item -ItemType Directory -Path $agyShimsDir, $agyOtherDir, $agyThirdDir
    $escapedShims = $agyShimsDir.Replace("'", "''")
    $escapedOther = $agyOtherDir.Replace("'", "''")
    $escapedThird = $agyThirdDir.Replace("'", "''")
    $agyShimsEnv = $setupEnvironment.Clone()
    $agyShimsEnv.SAIAI_HOME = $agyShimsRoot
    $agyPromotedBody = @"
`$env:Path = '$escapedOther;$escapedThird;' + `$env:Path
`$code = Invoke-Saiai init-antigravity 'https://gateway.example.test' 'TEST_ONLY_AGY_KEY'
if (`$code) { exit `$code }
`$parts = @(([string]`$env:Path).Split(';') | Where-Object { -not [string]::IsNullOrWhiteSpace(`$_) })
if (`$parts.Count -eq 0 -or -not [string]::Equals(`$parts[0].TrimEnd('\'), '$escapedShims', [StringComparison]::OrdinalIgnoreCase)) {
    throw "shims not first on session PATH: `$env:Path"
}
`$shimsHits = @(`$parts | Where-Object { [string]::Equals(`$_.TrimEnd('\'), '$escapedShims', [StringComparison]::OrdinalIgnoreCase) })
if (`$shimsHits.Count -ne 1) { throw "shims duplicated on session PATH: `$env:Path" }
exit 0
"@
    $agyPromoted = Invoke-WrapperChild $agyPromotedBody $agyShimsEnv
    if ($agyPromoted.ExitCode -ne 0) { throw "Antigravity session PATH promotion failed: $($agyPromoted.Output) $($agyPromoted.Error)" }
    Assert-Lines (Get-Lines $agyPromoted.Output) @(
        'NATIVE_INFO_LINE',
        'Done: Antigravity now goes through the SAIAI local proxy.',
        'Next: run agy (or saiai agy)',
        'Check: saiai doctor antigravity    Disable: saiai agy logout    Remove all: saiai uninstall'
    ) 'unexpected promoted Antigravity setup output'

    $agyDefaultProfile = Join-Path $temporary 'agy-default-profile'
    $agyDefaultShims = Join-Path $agyDefaultProfile '.saiai\shims'
    $null = New-Item -ItemType Directory -Path $agyDefaultShims
    $escapedDefaultShims = $agyDefaultShims.Replace("'", "''")
    $agyDefaultHomeEnv = $setupEnvironment.Clone()
    $agyDefaultHomeEnv.SAIAI_HOME = ''
    $agyDefaultHomeEnv.USERPROFILE = $agyDefaultProfile
    $agyDefaultPromotedBody = @"
`$env:Path = '$escapedOther;' + `$env:Path
`$code = Invoke-Saiai init-antigravity 'https://gateway.example.test' 'TEST_ONLY_AGY_KEY'
if (`$code) { exit `$code }
`$parts = @(([string]`$env:Path).Split(';') | Where-Object { -not [string]::IsNullOrWhiteSpace(`$_) })
if (`$parts.Count -eq 0 -or -not [string]::Equals(`$parts[0].TrimEnd('\'), '$escapedDefaultShims', [StringComparison]::OrdinalIgnoreCase)) {
    throw "default USERPROFILE shims not first on session PATH: `$env:Path"
}
exit 0
"@
    $agyDefaultPromoted = Invoke-WrapperChild $agyDefaultPromotedBody $agyDefaultHomeEnv
    if ($agyDefaultPromoted.ExitCode -ne 0) { throw "default USERPROFILE Antigravity PATH promotion failed: $($agyDefaultPromoted.Output) $($agyDefaultPromoted.Error)" }
    Assert-Lines (Get-Lines $agyDefaultPromoted.Output) @(
        'NATIVE_INFO_LINE',
        'Done: Antigravity now goes through the SAIAI local proxy.',
        'Next: run agy (or saiai agy)',
        'Check: saiai doctor antigravity    Disable: saiai agy logout    Remove all: saiai uninstall'
    ) 'unexpected default USERPROFILE promoted Antigravity output'

    $agyDedupBody = @"
`$upperShims = '$escapedShims'.ToUpperInvariant() + '\'
`$env:Path = '$escapedOther;' + `$upperShims + ';$escapedThird;$escapedShims'
`$code = Invoke-Saiai init-antigravity 'https://gateway.example.test' 'TEST_ONLY_AGY_KEY'
if (`$code) { exit `$code }
`$parts = @(([string]`$env:Path).Split(';') | Where-Object { -not [string]::IsNullOrWhiteSpace(`$_) })
if (-not [string]::Equals(`$parts[0].TrimEnd('\'), '$escapedShims', [StringComparison]::OrdinalIgnoreCase)) {
    throw "shims not moved ahead of other dirs: `$env:Path"
}
`$shimsHits = @(`$parts | Where-Object { [string]::Equals(`$_.TrimEnd('\'), '$escapedShims', [StringComparison]::OrdinalIgnoreCase) })
if (`$shimsHits.Count -ne 1) { throw "duplicate shims were not deduplicated: `$env:Path" }
`$otherIdx = [Array]::IndexOf([string[]]`$parts, '$escapedOther')
`$thirdIdx = [Array]::IndexOf([string[]]`$parts, '$escapedThird')
if (`$otherIdx -le 0 -or `$thirdIdx -le `$otherIdx) { throw "other PATH entries lost order: `$env:Path" }
exit 0
"@
    $agyDedup = Invoke-WrapperChild $agyDedupBody $agyShimsEnv
    if ($agyDedup.ExitCode -ne 0) { throw "Antigravity session PATH dedup failed: $($agyDedup.Output) $($agyDedup.Error)" }

    $agyAlreadyFirstBody = @"
`$initial = '$escapedShims\;$escapedOther'
`$env:Path = `$initial
if (-not (Set-SaiaiShimsFirstInSessionPath -Directory '$escapedShims')) { throw 'helper returned false' }
if (`$env:Path -cne `$initial) { throw "helper unnecessarily modified PATH: `$env:Path" }
exit 0
"@
    $agyAlreadyFirst = Invoke-WrapperChild $agyAlreadyFirstBody $agyShimsEnv
    if ($agyAlreadyFirst.ExitCode -ne 0) { throw "already-first helper check failed: $($agyAlreadyFirst.Output) $($agyAlreadyFirst.Error)" }

    $agyFirstWithDupBody = @"
`$upperDup = '$escapedShims'.ToUpperInvariant() + '\'
`$env:Path = '$escapedShims;$escapedOther;' + `$upperDup
if (-not (Set-SaiaiShimsFirstInSessionPath -Directory '$escapedShims')) { throw 'helper returned false' }
if (`$env:Path -cne '$escapedShims;$escapedOther') { throw "first-with-duplicate was not deduplicated: `$env:Path" }
exit 0
"@
    $agyFirstWithDup = Invoke-WrapperChild $agyFirstWithDupBody $agyShimsEnv
    if ($agyFirstWithDup.ExitCode -ne 0) { throw "first-with-duplicate helper check failed: $($agyFirstWithDup.Output) $($agyFirstWithDup.Error)" }

    $agyWhitespaceHomeEnv = $agyDefaultHomeEnv.Clone()
    $agyWhitespaceHomeEnv.SAIAI_HOME = '   '
    $agyWhitespacePromoted = Invoke-WrapperChild $agyDefaultPromotedBody $agyWhitespaceHomeEnv
    if ($agyWhitespacePromoted.ExitCode -ne 0) { throw "whitespace SAIAI_HOME fallback failed: $($agyWhitespacePromoted.Output) $($agyWhitespacePromoted.Error)" }
    Assert-Lines (Get-Lines $agyWhitespacePromoted.Output) @(
        'NATIVE_INFO_LINE',
        'Done: Antigravity now goes through the SAIAI local proxy.',
        'Next: run agy (or saiai agy)',
        'Check: saiai doctor antigravity    Disable: saiai agy logout    Remove all: saiai uninstall'
    ) 'unexpected whitespace SAIAI_HOME promoted Antigravity output'

    $agyInvalidHomeEnv = $setupEnvironment.Clone()
    $agyInvalidHomeEnv.SAIAI_HOME = 'C:\invalid|path<>'
    $agyInvalidHomeResult = Invoke-WrapperChild "exit (Invoke-Saiai init-antigravity 'https://gateway.example.test' 'TEST_ONLY_AGY_KEY')" $agyInvalidHomeEnv
    if ($agyInvalidHomeResult.ExitCode -ne 0) { throw "invalid SAIAI_HOME turned successful init into failure: $($agyInvalidHomeResult.Output) $($agyInvalidHomeResult.Error)" }
    Assert-Lines (Get-Lines $agyInvalidHomeResult.Output) @(
        'NATIVE_INFO_LINE',
        'Done: Antigravity now goes through the SAIAI local proxy.',
        'Next: run agy (in a new terminal) or saiai agy',
        'Check: saiai doctor antigravity    Disable: saiai agy logout    Remove all: saiai uninstall'
    ) 'invalid SAIAI_HOME did not keep new-terminal guidance'

    $agyNoProfileEnv = $setupEnvironment.Clone()
    $agyNoProfileEnv.SAIAI_HOME = ''
    $agyNoProfileEnv.USERPROFILE = ''
    $agyNoProfileResult = Invoke-WrapperChild "exit (Invoke-Saiai init-antigravity 'https://gateway.example.test' 'TEST_ONLY_AGY_KEY')" $agyNoProfileEnv
    if ($agyNoProfileResult.ExitCode -ne 0) { throw "missing USERPROFILE/SAIAI_HOME turned successful init into failure: $($agyNoProfileResult.Output) $($agyNoProfileResult.Error)" }
    Assert-Lines (Get-Lines $agyNoProfileResult.Output) @(
        'NATIVE_INFO_LINE',
        'Done: Antigravity now goes through the SAIAI local proxy.',
        'Next: run agy (in a new terminal) or saiai agy',
        'Check: saiai doctor antigravity    Disable: saiai agy logout    Remove all: saiai uninstall'
    ) 'missing USERPROFILE/SAIAI_HOME did not keep new-terminal guidance'

    $agyShimsSkipEnv = $agyShimsEnv.Clone()
    $agyShimsSkipEnv.SAIAI_SKIP_START = '1'
    $agyShimsSkipped = Invoke-WrapperChild "exit (Invoke-Saiai init-antigravity 'https://gateway.example.test' 'TEST_ONLY_AGY_KEY')" $agyShimsSkipEnv
    if ($agyShimsSkipped.ExitCode -ne 0) { throw "SAIAI_SKIP_START=1 promoted Antigravity failed: $($agyShimsSkipped.Output) $($agyShimsSkipped.Error)" }
    Assert-Lines (Get-Lines $agyShimsSkipped.Output) @(
        'NATIVE_INFO_LINE',
        'Done: Antigravity is set up for the SAIAI local proxy; setup did not start it.',
        'Next: saiai --environment default start, then run agy (or saiai agy)',
        'Check: saiai doctor antigravity    Disable: saiai agy logout    Remove all: saiai uninstall'
    ) 'unexpected SAIAI_SKIP_START=1 promoted Antigravity output'

    $agyStandaloneWithShims = Invoke-WrapperChild "`$script:SaiaiStandalone = `$true`r`nexit (Invoke-Saiai init-antigravity 'https://gateway.example.test' 'TEST_ONLY_AGY_KEY')" $agyShimsEnv
    if ($agyStandaloneWithShims.ExitCode -ne 0) { throw "standalone with shims failed: $($agyStandaloneWithShims.Output) $($agyStandaloneWithShims.Error)" }
    Assert-Lines (Get-Lines $agyStandaloneWithShims.Output) @(
        'NATIVE_INFO_LINE',
        'Done: Antigravity now goes through the SAIAI local proxy.',
        'Next: run agy (in a new terminal) or saiai agy',
        'Check: saiai doctor antigravity    Disable: saiai agy logout    Remove all: saiai uninstall'
    ) 'standalone Antigravity with existing shims dropped new-terminal guidance'

    $agyStandaloneNewPathWithShims = Invoke-WrapperChild "function Add-SaiaiPath { param([string]`$Directory) `$env:Path = `"`$Directory;`$env:Path`"; `$script:SaiaiPathAdded = `$true }`r`n`$script:SaiaiStandalone = `$true`r`nexit (Invoke-Saiai init-antigravity 'https://gateway.example.test' 'TEST_ONLY_AGY_KEY')" $agyShimsSkipEnv
    if ($agyStandaloneNewPathWithShims.ExitCode -ne 0) { throw "standalone new-path with shims failed: $($agyStandaloneNewPathWithShims.Output) $($agyStandaloneNewPathWithShims.Error)" }
    Assert-Lines (Get-Lines $agyStandaloneNewPathWithShims.Output) @(
        'NATIVE_INFO_LINE',
        'Done: Antigravity is set up for the SAIAI local proxy; setup did not start it.',
        'Next: saiai --environment default start, then run agy or saiai agy  (in a new terminal)',
        'Check: saiai doctor antigravity    Disable: saiai agy logout    Remove all: saiai uninstall  (in a new terminal)'
    ) 'standalone new-path Antigravity with existing shims output differs'

    $agyShimsFailEnv = $agyShimsEnv.Clone()
    $agyShimsFailEnv.SAIAI_TEST_EXIT = '7'
    $agyFailBody = @"
function Add-SaiaiPath { param([string]`$Directory) }
`$before = '$escapedOther;' + `$env:Path
`$env:Path = `$before
`$code = Invoke-Saiai init-antigravity 'https://gateway.example.test' 'TEST_ONLY_AGY_KEY'
if (`$code -ne 7) { throw "expected exit 7, got `$code" }
if (`$env:Path -cne `$before) { throw "failed init-antigravity modified session PATH: `$env:Path" }
exit 0
"@
    $agyShimsFailed = Invoke-WrapperChild $agyFailBody $agyShimsFailEnv
    if ($agyShimsFailed.ExitCode -ne 0) { throw "failed init-antigravity PATH guard failed: $($agyShimsFailed.Output) $($agyShimsFailed.Error)" }

    if (Test-Path $calls) { Remove-Item $calls }
    $agyBare = Invoke-WrapperChild "exit (Invoke-Saiai init-antigravity)" $setupEnvironment
    if ($agyBare.ExitCode -ne 2 -or -not $agyBare.Error.Contains('Usage: Invoke-Saiai') -or (Test-Path $calls)) { throw "bare init-antigravity was not refused with exit 2: $($agyBare.ExitCode) $($agyBare.Error)" }

    # Grok Gateway mode: exact argv, summary, verbose, skip-start, shims session PATH promotion, bare and mixed-case refusals.
    $grok = Invoke-WrapperChild "exit (Invoke-Saiai init-grok 'https://gateway.example.test' 'TEST_ONLY_GROK_KEY' --replace)" $setupEnvironment
    if ($grok.ExitCode -ne 0) { throw "default Grok setup failed: $($grok.Output) $($grok.Error)" }
    Assert-Lines @([IO.File]::ReadAllLines($calls)) @('init-grok', '--brief', 'https://gateway.example.test', 'TEST_ONLY_GROK_KEY', '--replace') 'default Grok setup arguments differ'
    Assert-Lines (Get-Lines $grok.Output) @(
        'NATIVE_INFO_LINE',
        'Done: Grok now goes through the SAIAI local proxy.',
        'Next: run grok (in a new terminal) or saiai grok',
        'Check: saiai doctor grok    Disable: saiai grok logout    Remove all: saiai uninstall'
    ) 'unexpected default Grok setup output'
    if ($grok.Error -or $grok.Output.Contains('TEST_ONLY_GROK_KEY')) { throw "default Grok setup leaked error or key: $($grok.Error)" }

    $grokVerbose = Invoke-WrapperChild "exit (Invoke-Saiai init-grok 'https://gateway.example.test' 'TEST_ONLY_GROK_KEY' --verbose)" $setupEnvironment
    if ($grokVerbose.ExitCode -ne 0) { throw "verbose Grok setup failed: $($grokVerbose.Output) $($grokVerbose.Error)" }
    Assert-Lines @([IO.File]::ReadAllLines($calls)) @('init-grok', 'https://gateway.example.test', 'TEST_ONLY_GROK_KEY') 'verbose Grok setup arguments differ'
    if ($grokVerbose.Output.Contains('Done:')) { throw 'verbose Grok setup printed short summary' }

    $grokSkipped = Invoke-WrapperChild "exit (Invoke-Saiai init-grok 'https://gateway.example.test' 'TEST_ONLY_GROK_KEY')" $agyNotStarted
    Assert-Lines (Get-Lines $grokSkipped.Output) @(
        'NATIVE_INFO_LINE',
        'Done: Grok is set up for the SAIAI local proxy; setup did not start it.',
        'Next: saiai --environment default start, then run grok (in a new terminal) or saiai grok',
        'Check: saiai doctor grok    Disable: saiai grok logout    Remove all: saiai uninstall'
    ) 'unexpected SAIAI_SKIP_START=1 Grok output'

    $grokPromotedBody = @"
`$env:Path = '$escapedOther;$escapedThird;' + `$env:Path
`$code = Invoke-Saiai init-grok 'https://gateway.example.test' 'TEST_ONLY_GROK_KEY'
if (`$code) { exit `$code }
`$parts = @(([string]`$env:Path).Split(';') | Where-Object { -not [string]::IsNullOrWhiteSpace(`$_) })
if (`$parts.Count -eq 0 -or -not [string]::Equals(`$parts[0].TrimEnd('\'), '$escapedShims', [StringComparison]::OrdinalIgnoreCase)) {
    throw "grok shims not first on session PATH: `$env:Path"
}
exit 0
"@
    $grokPromoted = Invoke-WrapperChild $grokPromotedBody $agyShimsEnv
    if ($grokPromoted.ExitCode -ne 0) { throw "Grok session PATH promotion failed: $($grokPromoted.Output) $($grokPromoted.Error)" }
    Assert-Lines (Get-Lines $grokPromoted.Output) @(
        'NATIVE_INFO_LINE',
        'Done: Grok now goes through the SAIAI local proxy.',
        'Next: run grok (or saiai grok)',
        'Check: saiai doctor grok    Disable: saiai grok logout    Remove all: saiai uninstall'
    ) 'unexpected promoted Grok setup output'

    if (Test-Path $calls) { Remove-Item $calls }
    $grokBare = Invoke-WrapperChild "exit (Invoke-Saiai init-grok)" $setupEnvironment
    if ($grokBare.ExitCode -ne 2 -or -not $grokBare.Error.Contains('Usage: Invoke-Saiai') -or (Test-Path $calls)) { throw "bare init-grok was not refused with exit 2: $($grokBare.ExitCode) $($grokBare.Error)" }

    foreach ($mixed in @('Init-Antigravity', 'INIT-ANTIGRAVITY', 'Init-Grok', 'INIT-GROK', 'Init-Codex', 'INIT-CODEX')) {
        $canary = "TEST_ONLY_CANARY_$mixed"
        $mixedResult = Invoke-WrapperChild "exit (Invoke-Saiai $mixed 'https://gateway.example.test' '$canary')" $setupEnvironment
        if ($mixedResult.ExitCode -ne 2 -or -not $mixedResult.Error.Contains('Usage: Invoke-Saiai') -or (Test-Path $calls)) { throw "mixed-case $mixed was not refused with exit 2: $($mixedResult.ExitCode) $($mixedResult.Error)" }
        if ($mixedResult.Output.Contains($canary) -or $mixedResult.Error.Contains($canary)) { throw "mixed-case $mixed leaked canary secret" }
    }

    $notStarted = $setupEnvironment.Clone()
    $notStarted.SAIAI_SKIP_START = '1'
    $skipped = Invoke-WrapperChild "exit (Invoke-Saiai 'https://gateway.example.test' 'TEST_ONLY_KEY')" $notStarted
    Assert-Lines (Get-Lines $skipped.Output) @(
        'NATIVE_INFO_LINE',
        'Done: Claude Code is set up for the SAIAI local proxy; setup did not start it.',
        'Next: saiai --environment claude start, then run claude',
        'Check: saiai doctor claude    Remove: saiai uninstall'
    ) 'unexpected SAIAI_SKIP_START=1 setup output'

    # Typed as the site shows it (irm ... | iex; Invoke-Saiai ...): nothing
    # under the summary (no stray "0"); $LASTEXITCODE carries the exit code.
    $typed = Invoke-WrapperChild "Invoke-Saiai 'https://gateway.example.test' 'TEST_ONLY_KEY'`r`nexit `$LASTEXITCODE" $notStarted
    if ($typed.ExitCode -ne 0 -or $typed.Error) { throw "typed setup failed: $($typed.Output) $($typed.Error)" }
    Assert-Lines (Get-Lines $typed.Output) @(
        'NATIVE_INFO_LINE',
        'Done: Claude Code is set up for the SAIAI local proxy; setup did not start it.',
        'Next: saiai --environment claude start, then run claude',
        'Check: saiai doctor claude    Remove: saiai uninstall'
    ) 'typed setup printed more than the summary'

    # Run as its own process (-File) with the install directory new on PATH:
    # the console that started it finds saiai only in a new terminal.
    $standalone = Invoke-WrapperChild "function Add-SaiaiPath { param([string]`$Directory) `$env:Path = `"`$Directory;`$env:Path`"; `$script:SaiaiPathAdded = `$true }`r`n`$script:SaiaiStandalone = `$true`r`nexit (Invoke-Saiai 'https://gateway.example.test' 'TEST_ONLY_KEY')" $notStarted
    Assert-Lines (Get-Lines $standalone.Output) @(
        'NATIVE_INFO_LINE',
        'Done: Claude Code is set up for the SAIAI local proxy; setup did not start it.',
        'Next: saiai --environment claude start, then run claude  (in a new terminal)',
        'Check: saiai doctor claude    Remove: saiai uninstall  (in a new terminal)'
    ) 'unexpected standalone setup output'

    # A failing client: its exit code and how to see every step, no summary.
    $failing = $setupEnvironment.Clone()
    $failing.SAIAI_TEST_EXIT = '7'
    $failed = Invoke-WrapperChild "exit (Invoke-Saiai 'https://gateway.example.test' 'TEST_ONLY_KEY')" $failing
    if ($failed.ExitCode -ne 7 -or $failed.Output.Contains('Done:') -or -not $failed.Error.Contains('SAIAI setup failed (saiai exited with 7). Run the same command with --verbose to see every step.')) {
        throw "failed default setup output differs: $($failed.Output) $($failed.Error)"
    }
    $failedTyped = Invoke-WrapperChild "Invoke-Saiai 'https://gateway.example.test' 'TEST_ONLY_KEY'`r`nexit `$LASTEXITCODE" $failing
    if ($failedTyped.ExitCode -ne 7 -or $failedTyped.Output.Contains('Done:')) { throw "failed typed setup lost its exit code: $($failedTyped.ExitCode) $($failedTyped.Output)" }
    $failedVerbose = Invoke-WrapperChild "exit (Invoke-Saiai 'https://gateway.example.test' 'TEST_ONLY_KEY' --verbose)" $failing
    if ($failedVerbose.ExitCode -ne 7 -or $failedVerbose.Error.Contains('SAIAI setup failed')) { throw "failed --verbose setup output differs: $($failedVerbose.Error)" }

    # Usage errors return exit 2 on stderr without throwing under Stop, with
    # -Verbose / --verbose and uninstall included, before anything is
    # downloaded or run.
    if (Test-Path $calls) { Remove-Item $calls }
    foreach ($form in @("Invoke-Saiai 'https://gateway.example.test'", "Invoke-Saiai '--verbose' uninstall --yes", "Invoke-Saiai -Verbose uninstall --dry-run")) {
        $usage = Invoke-WrapperChild "exit ($form)" $setupEnvironment
        if ($usage.ExitCode -ne 2 -or -not $usage.Error.Contains('Usage: Invoke-Saiai') -or (Test-Path $calls)) { throw "$form usage differs: $($usage.ExitCode) $($usage.Output) $($usage.Error)" }
    }

    # The value after --api-key / --base-url is passed on as given, even when
    # it reads --verbose (and it does not turn on verbose output).
    $role = Invoke-WrapperChild "exit (Invoke-Saiai --base-url '--verbose' --api-key '--verbose')" $setupEnvironment
    Assert-Lines (Get-Lines ([IO.File]::ReadAllText($calls))) @('init', '--brief', '--base-url', '--verbose', '--api-key', '--verbose') 'option values were not passed on as given'
    if (-not $role.Output.Contains('Done:')) { throw "option value --verbose turned on verbose output: $($role.Output)" }

    # SAIAI_SETUP_VERBOSE=1 is the same as --verbose.
    $environmentVerbose = $setupEnvironment.Clone()
    $environmentVerbose.SAIAI_SETUP_VERBOSE = '1'
    $byEnvironment = Invoke-WrapperChild "exit (Invoke-Saiai 'https://gateway.example.test' 'TEST_ONLY_KEY')" $environmentVerbose
    Assert-Lines (Get-Lines ([IO.File]::ReadAllText($calls))) @('init', 'https://gateway.example.test', 'TEST_ONLY_KEY') 'SAIAI_SETUP_VERBOSE=1 passed --brief'
    if (-not $byEnvironment.Output.Contains('Checking SAIAI client release metadata...') -or $byEnvironment.Output.Contains('Done:')) { throw "SAIAI_SETUP_VERBOSE=1 output differs: $($byEnvironment.Output)" }

    # saiai not found on PATH (or another one first): the summary names the
    # installed program by its path.
    $byPath = Invoke-WrapperChild "function Add-SaiaiPath { param([string]`$Directory) }`r`nexit (Invoke-Saiai 'https://gateway.example.test' 'TEST_ONLY_KEY')" $setupEnvironment
    $installedPath = Join-Path $setupEnvironment.SAIAI_INSTALL_DIR 'saiai.exe'
    if (-not $byPath.Output.Contains("Check: & '$installedPath' doctor claude    Remove: & '$installedPath' uninstall")) { throw "summary without saiai on PATH differs: $($byPath.Output)" }

    # A failure before the release check (unsupported architecture) also says
    # how to see every step.
    $otherMachine = $setupEnvironment.Clone()
    $otherMachine.PROCESSOR_ARCHITECTURE = 'TEST_ONLY_ARCH'
    $otherMachine.PROCESSOR_ARCHITEW6432 = ''
    $unsupported = Invoke-WrapperChild "exit (Invoke-Saiai 'https://gateway.example.test' 'TEST_ONLY_KEY')" $otherMachine
    if ($unsupported.ExitCode -eq 0 -or -not $unsupported.Error.Contains('Unsupported Windows architecture') -or -not $unsupported.Error.Contains('Run the same command with --verbose to see every step.')) {
        throw "unsupported architecture output differs: $($unsupported.Output) $($unsupported.Error)"
    }

    # A failed download: the error and the hint.
    $missing = $setupEnvironment.Clone()
    $missing.SAIAI_DOWNLOAD_BASE = ([Uri](Join-Path $temporary 'missing')).AbsoluteUri
    $unreachable = Invoke-WrapperChild "exit (Invoke-Saiai 'https://gateway.example.test' 'TEST_ONLY_KEY')" $missing
    if ($unreachable.ExitCode -eq 0 -or -not $unreachable.Error.Contains('Run the same command with --verbose to see every step.')) {
        throw "failed download hid the hint: $($unreachable.Output) $($unreachable.Error)"
    }

    # A SAIAI_INSTALL_DIR that `saiai uninstall` would refuse (relative,
    # drive-relative, rooted without a drive, with a `..` component) is
    # refused by setup and uninstall alike: exit 2 and the reason, before
    # anything is downloaded, created or run. setup.cmd and the full table
    # against the native client: test-windows-release.ps1.
    if (Test-Path $calls) { Remove-Item $calls }
    $relativeName = 'TEST_ONLY_REFUSED_INSTALL_' + [guid]::NewGuid().ToString('N')
    foreach ($refused in @($relativeName, ".\$relativeName", "..\$relativeName", "C:$relativeName", "\$relativeName", (Join-Path $temporary "a\..\$relativeName"))) {
        $refusedEnvironment = $setupEnvironment.Clone()
        $refusedEnvironment.SAIAI_INSTALL_DIR = $refused
        $refusedEnvironment.SAIAI_DOWNLOAD_BASE = ([Uri](Join-Path $temporary 'missing')).AbsoluteUri
        foreach ($form in @("exit (Invoke-Saiai 'https://gateway.example.test' 'TEST_ONLY_KEY')", "Invoke-Saiai 'https://gateway.example.test' 'TEST_ONLY_KEY'`r`nexit `$LASTEXITCODE", "exit (Invoke-Saiai uninstall --yes)")) {
            $result = Invoke-WrapperChild $form $refusedEnvironment
            if ($result.ExitCode -ne 2 -or -not $result.Error.Contains("SAIAI_INSTALL_DIR must be an absolute path without ``..`` components, got $refused; nothing was changed.") -or
                $result.Output.Contains('Installing') -or $result.Output.Contains('downloading') -or (Test-Path $calls)) {
                throw "SAIAI_INSTALL_DIR=$refused was not refused by $($form): $($result.ExitCode) $($result.Output) $($result.Error)"
            }
        }
    }
    foreach ($directory in @((Join-Path $temporary $relativeName), (Join-Path (Split-Path -Parent $temporary) $relativeName), (Join-Path $PWD $relativeName))) {
        if (Test-Path -LiteralPath $directory) { throw "a refused SAIAI_INSTALL_DIR was created: $directory" }
    }
    Write-Host 'Windows wrapper short and --verbose output passed; no real service or network operations'
}
finally {
    foreach ($name in $names) { [Environment]::SetEnvironmentVariable($name, $saved[$name], 'Process') }
    Remove-Item $temporary -Recurse -Force
}
