[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)][string]$BundleDir,
    [Parameter(Mandatory = $true)][string]$SetupPs1,
    [Parameter(Mandatory = $true)][string]$SetupCmd,
    [Parameter(Mandatory = $true)][string]$AssetName
)

$ErrorActionPreference = "Stop"
Set-StrictMode -Version Latest

function Assert-Saiai {
    param([bool]$Condition, [string]$Message)
    if (-not $Condition) { throw $Message }
}

function Get-Sha256 {
    param([string]$Path)
    return (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.ToLowerInvariant()
}

function Invoke-SaiaiProcess {
    param(
        [Parameter(Mandatory = $true)][string]$Path,
        [Parameter(Mandatory = $true)][string[]]$Arguments,
        [bool]$CaptureOutput = $true,
        [int]$TimeoutMilliseconds = 15000
    )

    $startInfo = [Diagnostics.ProcessStartInfo]::new()
    $startInfo.FileName = $Path
    $startInfo.UseShellExecute = $false
    $startInfo.CreateNoWindow = $true
    $startInfo.RedirectStandardOutput = $CaptureOutput
    $startInfo.RedirectStandardError = $CaptureOutput
    foreach ($argument in $Arguments) {
        $null = $startInfo.ArgumentList.Add($argument)
    }
    $process = [Diagnostics.Process]::new()
    $process.StartInfo = $startInfo
    try {
        $null = $process.Start()
        if ($CaptureOutput) {
            $stdout = $process.StandardOutput.ReadToEndAsync()
            $stderr = $process.StandardError.ReadToEndAsync()
        }
        if (-not $process.WaitForExit($TimeoutMilliseconds)) {
            $process.Kill($true)
            throw "$Path $($Arguments -join ' ') did not return within $TimeoutMilliseconds ms"
        }
        $output = if ($CaptureOutput) {
            $stdout.GetAwaiter().GetResult() + $stderr.GetAwaiter().GetResult()
        }
        else {
            ""
        }
        return [pscustomobject]@{
            ExitCode = $process.ExitCode
            Output = $output
        }
    }
    finally {
        $process.Dispose()
    }
}

$bundle = (Resolve-Path -LiteralPath $BundleDir).Path
$setupPowerShell = (Resolve-Path -LiteralPath $SetupPs1).Path
$setupCommand = (Resolve-Path -LiteralPath $SetupCmd).Path
$binary = Join-Path $bundle $AssetName
$manifest = Get-Content -LiteralPath (Join-Path $bundle "manifest.json") -Raw | ConvertFrom-Json
Assert-Saiai ([int]$manifest.manifest_schema -eq 1) "Windows manifest schema differs"
Assert-Saiai ([string]$manifest.client_mode -ceq "local-proxy") "Windows manifest mode differs"
Assert-Saiai ([int]$manifest.configuration_schema_version -eq 1) "Windows configuration schema differs"
Assert-Saiai ($null -eq $manifest.PSObject.Properties["bootstrap_schema_version"]) "Windows manifest still claims V2 bootstrap"
$entry = $manifest.assets.PSObject.Properties[$AssetName]
Assert-Saiai ($null -ne $entry) "Windows asset is absent from manifest"
Assert-Saiai ((Get-Sha256 $binary) -ceq [string]$entry.Value.sha256) "Windows asset hash differs"
Assert-Saiai ((Get-Item -LiteralPath $binary).Length -eq [long]$entry.Value.size) "Windows asset size differs"
Assert-Saiai ((Get-Content -LiteralPath $setupCommand -Raw).Contains("local-proxy")) "CMD wrapper contract differs"

$temporary = Join-Path ([IO.Path]::GetTempPath()) ("saiai-config-windows-release-" + [guid]::NewGuid().ToString("N"))
$testHome = Join-Path $temporary "home"
$install = Join-Path $temporary "install"
$null = New-Item -ItemType Directory -Path $testHome, $install -Force
$downloadBase = ([Uri](Resolve-Path -LiteralPath $bundle).Path).AbsoluteUri.TrimEnd('/')
$testKey = "TEST_ONLY_WINDOWS_RELEASE_KEY"

$saved = @{}
foreach ($name in @("HOME", "USERPROFILE", "LOCALAPPDATA", "APPDATA", "CLAUDE_CONFIG_DIR", "SAIAI_HOME", "SAIAI_INSTALL_DIR", "SAIAI_DOWNLOAD_BASE", "SAIAI_SKIP_START")) {
    $saved[$name] = [Environment]::GetEnvironmentVariable($name, "Process")
}
$savedUserPath = [Environment]::GetEnvironmentVariable("Path", "User")

try {
    $env:HOME = $testHome
    $env:USERPROFILE = $testHome
    $env:LOCALAPPDATA = Join-Path $temporary "local-app-data"
    $env:APPDATA = Join-Path $temporary "roaming-app-data"
    $env:CLAUDE_CONFIG_DIR = Join-Path $testHome ".claude"
    $env:SAIAI_HOME = Join-Path $testHome ".saiai"
    $env:SAIAI_INSTALL_DIR = $install
    $env:SAIAI_DOWNLOAD_BASE = $downloadBase
    $env:SAIAI_SKIP_START = "1"

    . $setupPowerShell
    # Success returns nothing (no stray "0" when typed) and sets $LASTEXITCODE.
    $result = Invoke-Saiai "https://gateway.example.test" $testKey
    Assert-Saiai ($null -eq $result) "PowerShell wrapper returned output on success: $result"
    Assert-Saiai ($LASTEXITCODE -eq 0) "PowerShell wrapper failed"
    $installed = Join-Path $install "saiai.exe"
    Assert-Saiai (Test-Path -LiteralPath $installed -PathType Leaf) "PowerShell wrapper did not install saiai.exe"
    Assert-Saiai ((Get-Sha256 $installed) -ceq (Get-Sha256 $binary)) "PowerShell wrapper changed the binary"

    $settingsPath = Join-Path $env:CLAUDE_CONFIG_DIR "settings.json"
    $settings = Get-Content -LiteralPath $settingsPath -Raw | ConvertFrom-Json
    $proxyConfig = Get-Content -LiteralPath (Join-Path $env:SAIAI_HOME "config.json") -Raw | ConvertFrom-Json
    $proxyUrl = "http://$([string]$proxyConfig.listen)"
    Assert-Saiai ([string]$settings.env.CLAUDE_CODE_OAUTH_TOKEN -ceq $testKey) "PowerShell wrapper did not apply the key"
    Assert-Saiai ($null -eq $settings.env.PSObject.Properties["ANTHROPIC_BASE_URL"]) "PowerShell wrapper left a direct gateway override"
    Assert-Saiai ([string]$settings.env.http_proxy -ceq $proxyUrl) "PowerShell wrapper did not apply the local proxy"

    $second = Invoke-Saiai "https://new-gateway.example.test" "TEST_ONLY_WINDOWS_REPLACEMENT_KEY"
    Assert-Saiai ($null -eq $second) "Repeat PowerShell wrapper returned output on success: $second"
    Assert-Saiai ($LASTEXITCODE -eq 0) "Repeat PowerShell wrapper failed"
    $proxyConfig = Get-Content -LiteralPath (Join-Path $env:SAIAI_HOME "config.json") -Raw | ConvertFrom-Json
    Assert-Saiai ([string]$proxyConfig.base_url -ceq "https://new-gateway.example.test") "Repeat setup did not replace the gateway"

    # Appended PE overlay data keeps the executable runnable while making its
    # hash differ from the release manifest. This models upgrading an older
    # installed binary while its background worker has the executable locked.
    [IO.File]::AppendAllText($installed, "OLDER_TEST_BUILD")
    Assert-Saiai ((Get-Sha256 $installed) -cne (Get-Sha256 $binary)) "Upgrade fixture still matches the release binary"
    $oldStart = Invoke-SaiaiProcess -Path $installed -Arguments @("start") -CaptureOutput $false
    Assert-Saiai ($oldStart.ExitCode -eq 0) "Upgrade fixture could not start: $($oldStart.Output)"

    # Keep a second process from the same installed image alive. The updater
    # must terminate exact-path stragglers as well as the managed background
    # PID before replacing the executable.
    $stragglerInfo = [Diagnostics.ProcessStartInfo]::new()
    $stragglerInfo.FileName = $installed
    $stragglerInfo.UseShellExecute = $false
    $stragglerInfo.CreateNoWindow = $true
    $null = $stragglerInfo.ArgumentList.Add("logs")
    $stragglerInfo.RedirectStandardOutput = $true
    $stragglerInfo.RedirectStandardError = $true
    $straggler = [Diagnostics.Process]::new()
    $straggler.StartInfo = $stragglerInfo
    $null = $straggler.Start()
    Start-Sleep -Milliseconds 500
    Assert-Saiai (-not $straggler.HasExited) "Upgrade straggler fixture exited before replacement"

    Remove-Item Env:SAIAI_SKIP_START
    $escapedSetup = $setupPowerShell.Replace("'", "''")
    $childScript = @"
. '$escapedSetup'
`$result = Invoke-Saiai 'https://upgrade.example.test' 'TEST_ONLY_WINDOWS_UPGRADE_KEY'
if (`$result) { exit `$result }
exit 0
"@
    $powerShellPath = [Diagnostics.Process]::GetCurrentProcess().MainModule.FileName
    $upgrade = Invoke-SaiaiProcess -Path $powerShellPath -Arguments @("-NoProfile", "-NonInteractive", "-Command", $childScript) -CaptureOutput $false -TimeoutMilliseconds 45000
    Assert-Saiai ($upgrade.ExitCode -eq 0) "Running-client upgrade failed: $($upgrade.Output)"
    $straggler.WaitForExit(5000) | Out-Null
    Assert-Saiai ($straggler.HasExited) "Running-client upgrade left an exact-path SAIAI process alive"
    $straggler.Dispose()
    Assert-Saiai ((Get-Sha256 $installed) -ceq (Get-Sha256 $binary)) "Running-client upgrade did not install the release binary"
    $upgradedStatus = Invoke-SaiaiProcess -Path $installed -Arguments @("status")
    Assert-Saiai ($upgradedStatus.ExitCode -eq 0) "Upgraded client status failed: $($upgradedStatus.Output)"
    Assert-Saiai ($upgradedStatus.Output.Contains("service active: yes")) "Upgraded background proxy is not active: $($upgradedStatus.Output)"

    # Both initialization paths own one native start/refresh. Stopping first
    # makes this prove that legacy Codex initialization starts a new managed
    # proxy even when there was no active process to refresh.
    & $installed stop *> $null
    Assert-Saiai ($LASTEXITCODE -eq 0) "Could not stop the proxy before Codex initialization"
    $codexInit = Invoke-Saiai init-codex "https://codex-gateway.example.test/v1" "TEST_ONLY_WINDOWS_CODEX_KEY"
    Assert-Saiai ($null -eq $codexInit) "Codex PowerShell initialization returned output on success: $codexInit"
    Assert-Saiai ($LASTEXITCODE -eq 0) "Codex PowerShell initialization failed"
    $codexStatus = Invoke-SaiaiProcess -Path $installed -Arguments @("status")
    Assert-Saiai ($codexStatus.ExitCode -eq 0) "Codex-initialized client status failed: $($codexStatus.Output)"
    Assert-Saiai ($codexStatus.Output.Contains("service active: yes")) "Codex initialization did not start the background proxy: $($codexStatus.Output)"

    # GitHub's default pwsh shell is PowerShell 7, while many installed
    # Windows systems still use inbox Windows PowerShell 5.1. Run the public
    # wrapper in that exact host so a modern-.NET-only ProcessStartInfo API
    # cannot regress either initialization entrypoint unnoticed.
    $legacyPowerShell = Join-Path $env:WINDIR "System32\\WindowsPowerShell\\v1.0\\powershell.exe"
    Assert-Saiai (Test-Path -LiteralPath $legacyPowerShell -PathType Leaf) "Windows PowerShell 5.1 is unavailable on this runner"
    $legacySetup = $setupPowerShell.Replace("'", "''")
    $legacyScript = @"
`$ErrorActionPreference = 'Stop'
. '$legacySetup'
`$claudeResult = Invoke-Saiai 'https://powershell51-claude.example.test' 'TEST_ONLY_WINDOWS_PS51_CLAUDE_KEY WITH SPACE'
if (`$claudeResult) { exit `$claudeResult }
`$codexResult = Invoke-Saiai init-codex 'https://powershell51-codex.example.test/v1' 'TEST_ONLY_WINDOWS_PS51_CODEX_KEY WITH SPACE'
if (`$codexResult) { exit `$codexResult }
exit 0
"@
    $legacy = Invoke-SaiaiProcess -Path $legacyPowerShell -Arguments @("-NoProfile", "-NonInteractive", "-Command", $legacyScript) -CaptureOutput $false -TimeoutMilliseconds 60000
    Assert-Saiai ($legacy.ExitCode -eq 0) "Windows PowerShell 5.1 setup wrapper smoke failed"
    $legacyConfig = Get-Content -LiteralPath (Join-Path $env:SAIAI_HOME "config.json") -Raw | ConvertFrom-Json
    Assert-Saiai ([string]$legacyConfig.api_key -ceq "TEST_ONLY_WINDOWS_PS51_CODEX_KEY WITH SPACE") "Windows PowerShell 5.1 wrapper did not preserve the Codex Key argument"
    $legacyStatus = Invoke-SaiaiProcess -Path $installed -Arguments @("status")
    Assert-Saiai ($legacyStatus.ExitCode -eq 0) "Windows PowerShell 5.1 initialized client status failed: $($legacyStatus.Output)"
    Assert-Saiai ($legacyStatus.Output.Contains("service active: yes")) "Windows PowerShell 5.1 initialization did not start the background proxy: $($legacyStatus.Output)"

    # The console text of both wrappers, short and --verbose. With
    # SAIAI_SKIP_START=1 initialization starts no proxy that could hold the
    # redirected output open.
    $env:SAIAI_SKIP_START = "1"
    $outputScript = Join-Path $temporary "wrapper-output.ps1"
    foreach ($case in @(
        @{ Arguments = ""; Short = $true },
        @{ Arguments = " --verbose"; Short = $false },
        @{ Arguments = " -Verbose"; Short = $false }
    )) {
        [IO.File]::WriteAllText($outputScript, ". '$legacySetup'`r`nexit (Invoke-Saiai 'https://output.example.test' 'TEST_ONLY_WINDOWS_OUTPUT_KEY'$($case.Arguments))`r`n")
        $wrapperOutput = Invoke-SaiaiProcess -Path $legacyPowerShell -Arguments @("-NoProfile", "-NonInteractive", "-ExecutionPolicy", "Bypass", "-File", $outputScript) -TimeoutMilliseconds 60000
        Assert-Saiai ($wrapperOutput.ExitCode -eq 0) "PowerShell wrapper output run failed: $($wrapperOutput.Output)"
        Assert-Saiai (-not $wrapperOutput.Output.Contains("TEST_ONLY_WINDOWS_OUTPUT_KEY")) "PowerShell wrapper printed the API key"
        if ($case.Short) {
            Assert-Saiai ($wrapperOutput.Output.Contains("Done: Claude Code is set up for the SAIAI local proxy; setup did not start it.")) "Short PowerShell wrapper output lacks the summary: $($wrapperOutput.Output)"
            Assert-Saiai (-not $wrapperOutput.Output.Contains("configured Claude Code for local proxy mode") -and -not $wrapperOutput.Output.Contains("Checking SAIAI client release metadata")) "Short PowerShell wrapper output shows every step: $($wrapperOutput.Output)"
        }
        else {
            Assert-Saiai ($wrapperOutput.Output.Contains("binary download skipped") -and $wrapperOutput.Output.Contains("configured Claude Code for local proxy mode")) "PowerShell wrapper$($case.Arguments) output lacks the steps: $($wrapperOutput.Output)"
            Assert-Saiai (-not $wrapperOutput.Output.Contains("Done:")) "PowerShell wrapper$($case.Arguments) output has the short summary: $($wrapperOutput.Output)"
        }
    }
    $commandShell = Join-Path $env:WINDIR "System32\cmd.exe"
    $cmdShort = Invoke-SaiaiProcess -Path $commandShell -Arguments @("/d", "/c", $setupCommand, "https://output.example.test", "TEST_ONLY_WINDOWS_OUTPUT_KEY") -TimeoutMilliseconds 60000
    Assert-Saiai ($cmdShort.ExitCode -eq 0) "CMD wrapper failed: $($cmdShort.Output)"
    Assert-Saiai ($cmdShort.Output.Contains("Done: Claude Code is set up for the SAIAI local proxy; setup did not start it.") -and -not $cmdShort.Output.Contains("configured Claude Code for local proxy mode")) "Short CMD wrapper output differs: $($cmdShort.Output)"
    # setup.cmd passes its arguments on exactly as given: a Key with = and ,
    # (which cmd would split if it rebuilt the arguments) arrives whole.
    $cmdKey = "TEST_ONLY_WINDOWS_CMD_KEY==,x"
    $cmdWhole = Invoke-SaiaiProcess -Path $commandShell -Arguments @("/d", "/c", $setupCommand, "https://output.example.test", $cmdKey) -TimeoutMilliseconds 60000
    Assert-Saiai ($cmdWhole.ExitCode -eq 0) "CMD wrapper with = and , in the Key failed: $($cmdWhole.Output)"
    $cmdConfig = Get-Content -LiteralPath (Join-Path $env:SAIAI_HOME "config.json") -Raw | ConvertFrom-Json
    Assert-Saiai ([string]$cmdConfig.api_key -ceq $cmdKey) "CMD wrapper changed the Key: $([string]$cmdConfig.api_key)"
    # Verbose output: SAIAI_SETUP_VERBOSE=1; a --verbose argument is refused.
    $env:SAIAI_SETUP_VERBOSE = "1"
    try {
        $cmdVerbose = Invoke-SaiaiProcess -Path $commandShell -Arguments @("/d", "/c", $setupCommand, "https://output.example.test", "TEST_ONLY_WINDOWS_OUTPUT_KEY") -TimeoutMilliseconds 60000
    }
    finally {
        Remove-Item Env:SAIAI_SETUP_VERBOSE
    }
    Assert-Saiai ($cmdVerbose.ExitCode -eq 0) "CMD wrapper with SAIAI_SETUP_VERBOSE=1 failed: $($cmdVerbose.Output)"
    Assert-Saiai ($cmdVerbose.Output.Contains("binary download skipped") -and $cmdVerbose.Output.Contains("configured Claude Code for local proxy mode") -and -not $cmdVerbose.Output.Contains("Done:")) "CMD wrapper verbose output differs: $($cmdVerbose.Output)"
    $cmdVerboseArgument = Invoke-SaiaiProcess -Path $commandShell -Arguments @("/d", "/c", $setupCommand, "https://output.example.test", "TEST_ONLY_WINDOWS_OUTPUT_KEY", "--verbose") -TimeoutMilliseconds 60000
    Assert-Saiai ($cmdVerboseArgument.ExitCode -eq 2 -and $cmdVerboseArgument.Output.Contains("set SAIAI_SETUP_VERBOSE=1")) "CMD wrapper did not refuse --verbose: $($cmdVerboseArgument.Output)"
    # A failing client, also with a plain ERRORLEVEL variable in the caller's
    # environment (it must not hide the client's exit code).
    foreach ($inherited in @($null, "0")) {
        $env:ERRORLEVEL = $inherited
        try {
            $cmdFailed = Invoke-SaiaiProcess -Path $commandShell -Arguments @("/d", "/c", $setupCommand, "ftp://output.example.test", "TEST_ONLY_WINDOWS_OUTPUT_KEY") -TimeoutMilliseconds 60000
        }
        finally {
            $env:ERRORLEVEL = $null
        }
        Assert-Saiai ($cmdFailed.ExitCode -eq 1 -and $cmdFailed.Output.Contains("The base URL scheme must be http or https") -and $cmdFailed.Output.Contains("SAIAI setup failed (saiai exited with 1).") -and -not $cmdFailed.Output.Contains("Done:")) "Failed CMD wrapper output differs (ERRORLEVEL=$inherited): $($cmdFailed.Output)"
    }
    # A first install through setup.cmd: download, size and SHA-256 check.
    $cmdInstall = Join-Path $temporary "cmd-install"
    $env:SAIAI_INSTALL_DIR = $cmdInstall
    try {
        $cmdFirst = Invoke-SaiaiProcess -Path $commandShell -Arguments @("/d", "/c", $setupCommand, "https://output.example.test", "TEST_ONLY_WINDOWS_OUTPUT_KEY") -TimeoutMilliseconds 60000
    }
    finally {
        $env:SAIAI_INSTALL_DIR = $install
    }
    Assert-Saiai ($cmdFirst.ExitCode -eq 0 -and $cmdFirst.Output.Contains("Installing SAIAI ") -and $cmdFirst.Output.Contains("Done:")) "CMD wrapper first install failed: $($cmdFirst.Output)"
    Assert-Saiai ((Get-Sha256 (Join-Path $cmdInstall "saiai.exe")) -ceq (Get-Sha256 $binary)) "CMD wrapper first install changed the binary"

    # CMD init-antigravity behavioral tests using a stub saiai.exe inside an
    # install directory containing parentheses (no real agy or network needed).
    $agyCmdInstall = Join-Path $temporary "install (agy)"
    $null = New-Item -ItemType Directory -Path $agyCmdInstall -Force
    $agyCmdArgsLog = Join-Path $temporary "agy-cmd-args.txt"
    $agyCmdStub = Join-Path $agyCmdInstall "saiai.exe"
    $agyStubSource = @"
using System;
using System.IO;
class Program {
    static int Main(string[] args) {
        string log = Environment.GetEnvironmentVariable("SAIAI_TEST_ARGS_LOG");
        if (!string.IsNullOrEmpty(log)) {
            File.WriteAllLines(log, args);
        }
        bool brief = false;
        foreach (string a in args) if (a == "--brief") brief = true;
        if (!brief) Console.WriteLine("AGY_STUB_INFO");
        return 0;
    }
}
"@
    $agyStubCs = Join-Path $temporary "agy-cmd-stub.cs"
    [IO.File]::WriteAllText($agyStubCs, $agyStubSource, [Text.Encoding]::UTF8)
    $escapedStubCs = $agyStubCs.Replace("'", "''")
    $escapedStubExe = $agyCmdStub.Replace("'", "''")
    $compileStub = Invoke-SaiaiProcess -Path $legacyPowerShell -Arguments @("-NoProfile", "-NonInteractive", "-Command", "Add-Type -Path '$escapedStubCs' -OutputAssembly '$escapedStubExe' -OutputType ConsoleApplication") -TimeoutMilliseconds 60000
    Assert-Saiai ($compileStub.ExitCode -eq 0) "Failed to compile CMD Antigravity stub executable: $($compileStub.Output)"
    $agyStubHash = Get-Sha256 $agyCmdStub
    $agyStubSize = (Get-Item -LiteralPath $agyCmdStub).Length
    $agyCmdBundle = Join-Path $temporary "agy-cmd-bundle"
    $null = New-Item -ItemType Directory -Path $agyCmdBundle -Force
    Copy-Item -LiteralPath $agyCmdStub -Destination (Join-Path $agyCmdBundle $AssetName)
    $agyManifest = '{"manifest_schema":1,"client_mode":"local-proxy","configuration_schema_version":1,"version":"9.9.9","assets":{"' + $AssetName + '":{"sha256":"' + $agyStubHash + '","size":' + $agyStubSize + '}}}'
    [IO.File]::WriteAllText((Join-Path $agyCmdBundle "manifest.json"), $agyManifest, [Text.Encoding]::ASCII)
    $savedAgyDownload = $env:SAIAI_DOWNLOAD_BASE
    $savedAgyInstall = $env:SAIAI_INSTALL_DIR
    $savedAgyArgsLog = $env:SAIAI_TEST_ARGS_LOG
    try {
        $env:SAIAI_DOWNLOAD_BASE = ([Uri]$agyCmdBundle).AbsoluteUri.TrimEnd('/')
        $env:SAIAI_INSTALL_DIR = $agyCmdInstall
        $env:SAIAI_TEST_ARGS_LOG = $agyCmdArgsLog
        $env:SAIAI_SKIP_START = "1"
        $agyKeySpecial = "TEST_ONLY_AGY_CMD_KEY==, WITH SPACE"
        $agyCmdShort = Invoke-SaiaiProcess -Path $commandShell -Arguments @("/d", "/c", $setupCommand, "init-antigravity", "https://output.example.test", $agyKeySpecial, "--replace") -TimeoutMilliseconds 60000
        Assert-Saiai ($agyCmdShort.ExitCode -eq 0) "CMD init-antigravity failed: $($agyCmdShort.Output)"
        $recorded = @([IO.File]::ReadAllLines($agyCmdArgsLog))
        Assert-Saiai (($recorded -join "|") -ceq "init-antigravity|https://output.example.test|$agyKeySpecial|--replace|--brief") "CMD init-antigravity changed arguments: $($recorded -join '|')"
        Assert-Saiai ($agyCmdShort.Output.Contains("Done: Antigravity is set up for the SAIAI local proxy; setup did not start it.") -and $agyCmdShort.Output.Contains("doctor antigravity") -and $agyCmdShort.Output.Contains("agy logout") -and $agyCmdShort.Output.Contains("uninstall") -and -not $agyCmdShort.Output.Contains("AGY_STUB_INFO") -and -not $agyCmdShort.Output.Contains($agyKeySpecial)) "CMD init-antigravity short output differs: $($agyCmdShort.Output)"

        $env:SAIAI_SETUP_VERBOSE = "1"
        try {
            $agyCmdVerbose = Invoke-SaiaiProcess -Path $commandShell -Arguments @("/d", "/c", $setupCommand, "init-antigravity", "https://output.example.test", $agyKeySpecial) -TimeoutMilliseconds 60000
        }
        finally {
            Remove-Item Env:SAIAI_SETUP_VERBOSE
        }
        Assert-Saiai ($agyCmdVerbose.ExitCode -eq 0 -and $agyCmdVerbose.Output.Contains("AGY_STUB_INFO") -and -not $agyCmdVerbose.Output.Contains("Done:")) "CMD init-antigravity verbose output differs: $($agyCmdVerbose.Output)"

        $agyCmdVerboseArg = Invoke-SaiaiProcess -Path $commandShell -Arguments @("/d", "/c", $setupCommand, "init-antigravity", "https://output.example.test", "TEST_ONLY_AGY_KEY", "--verbose") -TimeoutMilliseconds 60000
        Assert-Saiai ($agyCmdVerboseArg.ExitCode -eq 2) "CMD init-antigravity did not refuse --verbose: $($agyCmdVerboseArg.Output)"

        foreach ($dangling in @("--api-key", "--base-url")) {
            $agyCmdDangling = Invoke-SaiaiProcess -Path $commandShell -Arguments @("/d", "/c", $setupCommand, "init-antigravity", "https://output.example.test", $dangling) -TimeoutMilliseconds 60000
            Assert-Saiai ($agyCmdDangling.ExitCode -eq 2 -and $agyCmdDangling.Output.Contains("Usage:")) "CMD init-antigravity did not refuse dangling ${dangling}: $($agyCmdDangling.Output)"
        }

        $agyCmdBare = Invoke-SaiaiProcess -Path $commandShell -Arguments @("/d", "/c", $setupCommand, "init-antigravity") -TimeoutMilliseconds 60000
        Assert-Saiai ($agyCmdBare.ExitCode -eq 2 -and $agyCmdBare.Output.Contains("Usage:")) "CMD bare init-antigravity was not refused: $($agyCmdBare.Output)"

        $grokKeySpecial = "TEST_ONLY_GROK_CMD_KEY==, WITH SPACE"
        $grokCmdShort = Invoke-SaiaiProcess -Path $commandShell -Arguments @("/d", "/c", $setupCommand, "init-grok", "https://output.example.test", $grokKeySpecial, "--replace") -TimeoutMilliseconds 60000
        Assert-Saiai ($grokCmdShort.ExitCode -eq 0) "CMD init-grok failed: $($grokCmdShort.Output)"
        $grokRecorded = @([IO.File]::ReadAllLines($agyCmdArgsLog))
        Assert-Saiai (($grokRecorded -join "|") -ceq "init-grok|https://output.example.test|$grokKeySpecial|--replace|--brief") "CMD init-grok changed arguments: $($grokRecorded -join '|')"
        Assert-Saiai ($grokCmdShort.Output.Contains("Done: Grok is set up for the SAIAI local proxy; setup did not start it.") -and $grokCmdShort.Output.Contains("doctor grok") -and $grokCmdShort.Output.Contains("grok logout") -and $grokCmdShort.Output.Contains("uninstall") -and -not $grokCmdShort.Output.Contains("AGY_STUB_INFO") -and -not $grokCmdShort.Output.Contains($grokKeySpecial)) "CMD init-grok short output differs: $($grokCmdShort.Output)"

        $env:SAIAI_SETUP_VERBOSE = "1"
        try {
            $grokCmdVerbose = Invoke-SaiaiProcess -Path $commandShell -Arguments @("/d", "/c", $setupCommand, "init-grok", "https://output.example.test", $grokKeySpecial) -TimeoutMilliseconds 60000
        }
        finally {
            Remove-Item Env:SAIAI_SETUP_VERBOSE
        }
        Assert-Saiai ($grokCmdVerbose.ExitCode -eq 0 -and $grokCmdVerbose.Output.Contains("AGY_STUB_INFO") -and -not $grokCmdVerbose.Output.Contains("Done:")) "CMD init-grok verbose output differs: $($grokCmdVerbose.Output)"

        $grokCmdVerboseArg = Invoke-SaiaiProcess -Path $commandShell -Arguments @("/d", "/c", $setupCommand, "init-grok", "https://output.example.test", "TEST_ONLY_GROK_KEY", "--verbose") -TimeoutMilliseconds 60000
        Assert-Saiai ($grokCmdVerboseArg.ExitCode -eq 2) "CMD init-grok did not refuse --verbose: $($grokCmdVerboseArg.Output)"

        foreach ($dangling in @("--api-key", "--base-url")) {
            $grokCmdDangling = Invoke-SaiaiProcess -Path $commandShell -Arguments @("/d", "/c", $setupCommand, "init-grok", "https://output.example.test", $dangling) -TimeoutMilliseconds 60000
            Assert-Saiai ($grokCmdDangling.ExitCode -eq 2 -and $grokCmdDangling.Output.Contains("Usage:")) "CMD init-grok did not refuse dangling ${dangling}: $($grokCmdDangling.Output)"
        }

        $grokCmdBare = Invoke-SaiaiProcess -Path $commandShell -Arguments @("/d", "/c", $setupCommand, "init-grok") -TimeoutMilliseconds 60000
        Assert-Saiai ($grokCmdBare.ExitCode -eq 2 -and $grokCmdBare.Output.Contains("Usage:")) "CMD bare init-grok was not refused: $($grokCmdBare.Output)"

        foreach ($mixedSub in @("Init-Antigravity", "Init-Grok", "Init-Codex")) {
            Remove-Item -LiteralPath $agyCmdArgsLog -Force -ErrorAction SilentlyContinue
            $mixedCanary = "TEST_ONLY_CMD_CANARY_$mixedSub"
            $cmdMixed = Invoke-SaiaiProcess -Path $commandShell -Arguments @("/d", "/c", $setupCommand, $mixedSub, "https://output.example.test", $mixedCanary) -TimeoutMilliseconds 60000
            Assert-Saiai ($cmdMixed.ExitCode -eq 2 -and $cmdMixed.Output.Contains("Usage:") -and -not $cmdMixed.Output.Contains($mixedCanary) -and -not (Test-Path -LiteralPath $agyCmdArgsLog)) "CMD mixed-case $mixedSub failed safety check: $($cmdMixed.Output)"
        }
    }
    finally {
        $env:SAIAI_DOWNLOAD_BASE = $savedAgyDownload
        $env:SAIAI_INSTALL_DIR = $savedAgyInstall
        $env:SAIAI_TEST_ARGS_LOG = $savedAgyArgsLog
    }

    # SAIAI_INSTALL_DIR: the wrappers refuse exactly the values `saiai
    # uninstall` refuses (kernel src/uninstall.rs explicit_install_dir_ok:
    # absolute and without a `..` component, as Rust reads a Windows path;
    # only whitespace is unset). Each value is checked against this client's
    # own uninstall dry run (nothing changes), setup.ps1 in Windows
    # PowerShell 5.1 and in this host, and setup.cmd.
    $installDirCases = @(
        @('C:\TEST_ONLY_SAIAI\bin', 'valid'), @('C:/TEST_ONLY_SAIAI/bin', 'valid'), @('c:\TEST_ONLY_SAIAI\bin', 'valid'),
        @('C:\', 'valid'), @('C:\TEST_ONLY_SAIAI\.\bin', 'valid'), @('C:\TEST_ONLY_SAIAI\..bin', 'valid'),
        @('C:\TEST_ONLY_SAIAI\bin..', 'valid'), @('C:\TEST_ONLY_SAIAI\...\bin', 'valid'), @('C:\TEST_ONLY_SAIAI\bin ', 'valid'),
        @('C:\TEST_ONLY_SAIAI\a&b (x) %PATH%\bin', 'valid'),
        @("C:\TEST_ONLY_SAIAI\.$([char]0x200B).\bin", 'valid'), @('\\?\C:', 'valid'),
        @('\\localhost\TEST_ONLY_SHARE\bin', 'valid'), @('//localhost/TEST_ONLY_SHARE/bin', 'valid'), @('\\localhost\TEST_ONLY_SHARE', 'valid'),
        @('\\?\C:\TEST_ONLY_SAIAI\bin', 'valid'), @('\\?\C:\TEST_ONLY_SAIAI/..\bin', 'valid'),
        @('\\?\UNC\localhost\TEST_ONLY_SHARE\bin', 'valid'), @('\\?\UNC\localhost\..\bin', 'valid'), @('\\localhost\..\bin', 'valid'),
        @('\\.\TEST_ONLY_DEVICE\bin', 'valid'), @('\\?/C:\TEST_ONLY_SAIAI', 'valid'),
        @('TEST_ONLY_SAIAI\bin', 'invalid'), @('.\bin', 'invalid'), @('..\bin', 'invalid'), @('.', 'invalid'), @('..', 'invalid'),
        @('C:TEST_ONLY_SAIAI\bin', 'invalid'), @('C:', 'invalid'), @('\TEST_ONLY_SAIAI\bin', 'invalid'), @('/TEST_ONLY_SAIAI/bin', 'invalid'),
        @('C:\TEST_ONLY_SAIAI\..\bin', 'invalid'), @('C:/TEST_ONLY_SAIAI/../bin', 'invalid'), @('C:\TEST_ONLY_SAIAI\..', 'invalid'),
        @('C:\..', 'invalid'), @('C:\TEST_ONLY_SAIAI/..\bin', 'invalid'), @('\\localhost\TEST_ONLY_SHARE\a\..\bin', 'invalid'),
        @('\\localhost', 'invalid'), @('\\localhost\', 'invalid'), @('\\', 'invalid'), @('\\?\C:\TEST_ONLY_SAIAI\..\bin', 'invalid'),
        @('\\?\C:/..', 'invalid'), @('//?/C:/TEST_ONLY_SAIAI/../bin', 'invalid'), @('\\.\TEST_ONLY_DEVICE\..\bin', 'invalid'),
        @('\\?\unc\localhost\..\bin', 'invalid'),
        @(' C:\TEST_ONLY_SAIAI\bin', 'invalid'), @('~\bin', 'invalid'), @('%LOCALAPPDATA%\bin', 'invalid'), @('..\a&b (x)\bin', 'invalid'),
        @(' ', 'unset'), @("`t ", 'unset')
    )
    $refusal = "SAIAI_INSTALL_DIR must be an absolute path without"
    $casesPath = Join-Path $temporary "install-dir-cases.json"
    [IO.File]::WriteAllText($casesPath, (ConvertTo-Json -InputObject @($installDirCases | ForEach-Object { $_[0] }) -Compress), [Text.Encoding]::UTF8)
    $legacyStatesScript = Join-Path $temporary "install-dir-states.ps1"
    [IO.File]::WriteAllText($legacyStatesScript, ". '$legacySetup'`r`n`$values = Get-Content -LiteralPath '$($casesPath.Replace("'", "''"))' -Raw -Encoding UTF8 | ConvertFrom-Json`r`nforeach (`$value in `$values) { Get-SaiaiInstallDirectoryState -Value `$value }`r`n", [Text.Encoding]::UTF8)
    $legacyStates = Invoke-SaiaiProcess -Path $legacyPowerShell -Arguments @("-NoProfile", "-NonInteractive", "-ExecutionPolicy", "Bypass", "-File", $legacyStatesScript) -TimeoutMilliseconds 60000
    Assert-Saiai ($legacyStates.ExitCode -eq 0) "Windows PowerShell 5.1 could not read the install directory states: $($legacyStates.Output)"
    $legacyStateLines = @($legacyStates.Output -split "`r?`n" | Where-Object { $_ -ne "" })
    Assert-Saiai ($legacyStateLines.Count -eq $installDirCases.Count) "Windows PowerShell 5.1 install directory states differ in number: $($legacyStates.Output)"
    $uninstallBinary = Join-Path $temporary "saiai-install-dir-check.exe"
    Copy-Item -LiteralPath $binary -Destination $uninstallBinary
    for ($index = 0; $index -lt $installDirCases.Count; $index++) {
        $value = $installDirCases[$index][0]
        $expected = $installDirCases[$index][1]
        $shown = "[" + $value + "]"
        Assert-Saiai ((Get-SaiaiInstallDirectoryState -Value $value) -ceq $expected) "setup.ps1 reads SAIAI_INSTALL_DIR=$shown as $(Get-SaiaiInstallDirectoryState -Value $value), expected $expected"
        Assert-Saiai ($legacyStateLines[$index] -ceq $expected) "setup.ps1 in Windows PowerShell 5.1 reads SAIAI_INSTALL_DIR=$shown as $($legacyStateLines[$index]), expected $expected"
        $env:SAIAI_INSTALL_DIR = $value
        try {
            $native = Invoke-SaiaiProcess -Path $uninstallBinary -Arguments @("uninstall", "--dry-run", "--yes") -TimeoutMilliseconds 60000
            $cmdUninstall = Invoke-SaiaiProcess -Path $commandShell -Arguments @("/d", "/c", $setupCommand, "uninstall", "--dry-run") -TimeoutMilliseconds 60000
        }
        finally {
            $env:SAIAI_INSTALL_DIR = $install
        }
        if ($expected -ceq "invalid") {
            Assert-Saiai ($native.ExitCode -ne 0 -and $native.Output.Contains($refusal)) "saiai uninstall did not refuse SAIAI_INSTALL_DIR=$shown (exit $($native.ExitCode)): $($native.Output)"
            Assert-Saiai ($cmdUninstall.ExitCode -eq 2 -and $cmdUninstall.Output.Contains("$refusal ``..`` components, got $value; nothing was changed.")) "setup.cmd did not refuse SAIAI_INSTALL_DIR=$shown (exit $($cmdUninstall.ExitCode)): $($cmdUninstall.Output)"
        }
        else {
            Assert-Saiai (-not $native.Output.Contains($refusal)) "saiai uninstall refused SAIAI_INSTALL_DIR=$shown that the wrappers accept: $($native.Output)"
            # A plain drive path or none: the dry run itself succeeds (UNC and
            # device paths may fail later, on the file system).
            if ($expected -ceq "unset" -or $value -cmatch '^[A-Za-z]:[\\/]') {
                Assert-Saiai ($native.ExitCode -eq 0 -and $native.Output.Contains("SAIAI uninstall plan")) "saiai uninstall dry run failed with SAIAI_INSTALL_DIR=$shown (exit $($native.ExitCode)): $($native.Output)"
            }
            # Nothing is installed there: setup.cmd gets past the check.
            Assert-Saiai ($cmdUninstall.ExitCode -eq 1 -and $cmdUninstall.Output.Contains("SAIAI is not installed") -and -not $cmdUninstall.Output.Contains($refusal)) "setup.cmd refused SAIAI_INSTALL_DIR=$shown (exit $($cmdUninstall.ExitCode)): $($cmdUninstall.Output)"
        }
    }
    # setup.cmd uses an accepted value as given (not the default directory):
    # a client placed there runs.
    foreach ($directory in @((Join-Path $temporary "cmd valid a&b (x) %PATH%\.\bin"), (Join-Path $temporary "cmd-valid\..b\bin"))) {
        $null = New-Item -ItemType Directory -Path $directory -Force
        Copy-Item -LiteralPath $binary -Destination (Join-Path $directory "saiai.exe")
        $env:SAIAI_INSTALL_DIR = $directory
        try {
            $cmdAccepted = Invoke-SaiaiProcess -Path $commandShell -Arguments @("/d", "/c", $setupCommand, "uninstall", "--dry-run") -TimeoutMilliseconds 60000
        }
        finally {
            $env:SAIAI_INSTALL_DIR = $install
        }
        Assert-Saiai ($cmdAccepted.ExitCode -eq 0 -and $cmdAccepted.Output.Contains("SAIAI uninstall plan")) "setup.cmd did not use SAIAI_INSTALL_DIR=[$directory]: $($cmdAccepted.Output)"
    }
    # A refused value stops setup.cmd before anything is downloaded or created.
    $refusedRelative = "TEST_ONLY_RELATIVE_INSTALL"
    $env:SAIAI_INSTALL_DIR = $refusedRelative
    try {
        $cmdRefused = Invoke-SaiaiProcess -Path $commandShell -Arguments @("/d", "/c", $setupCommand, "https://output.example.test", "TEST_ONLY_WINDOWS_OUTPUT_KEY") -TimeoutMilliseconds 60000
    }
    finally {
        $env:SAIAI_INSTALL_DIR = $install
    }
    Assert-Saiai ($cmdRefused.ExitCode -eq 2 -and $cmdRefused.Output.Contains($refusal) -and -not $cmdRefused.Output.Contains("Installing SAIAI")) "setup.cmd installed into a relative SAIAI_INSTALL_DIR: $($cmdRefused.Output)"
    Assert-Saiai (-not (Test-Path -LiteralPath (Join-Path $PWD $refusedRelative))) "setup.cmd created the relative SAIAI_INSTALL_DIR"
}
finally {
    $installedForCleanup = Join-Path $install "saiai.exe"
    if ((Test-Path -LiteralPath $installedForCleanup -PathType Leaf) -and (Test-Path -LiteralPath $env:SAIAI_HOME -PathType Container)) {
        & $installedForCleanup stop *> $null
    }
    foreach ($name in $saved.Keys) {
        [Environment]::SetEnvironmentVariable($name, $saved[$name], "Process")
    }
    [Environment]::SetEnvironmentVariable("Path", $savedUserPath, "User")
    Remove-Item -LiteralPath $temporary -Recurse -Force -ErrorAction SilentlyContinue
}

Write-Host "SAIAI local-proxy Windows release wrapper smoke passed"
$global:LASTEXITCODE = 0
