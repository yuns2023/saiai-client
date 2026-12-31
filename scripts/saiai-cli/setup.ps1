# Install or reuse SAIAI, apply the requested config, and start the Claude
# per-user local proxy service for the Claude setup path.

$ErrorActionPreference = "Stop"
# Set below when this script runs as its own process with arguments; set
# here too so that callers under Set-StrictMode can read it.
$script:SaiaiStandalone = $false

function Get-SaiaiAssetName {
    $architecture = [string]$env:PROCESSOR_ARCHITECTURE
    if ($architecture -ieq "X86" -and -not [string]::IsNullOrWhiteSpace($env:PROCESSOR_ARCHITEW6432)) {
        $architecture = [string]$env:PROCESSOR_ARCHITEW6432
    }
    switch ($architecture.Trim().ToUpperInvariant()) {
        "AMD64" { return "saiai-windows-x86_64.exe" }
        "X64" { return "saiai-windows-x86_64.exe" }
        "ARM64" { return "saiai-windows-aarch64.exe" }
        "AARCH64" { return "saiai-windows-aarch64.exe" }
        default { throw "Unsupported Windows architecture: $architecture" }
    }
}

function Get-SaiaiSha256 {
    param([Parameter(Mandatory = $true)][string]$Path)

    if (Get-Command Get-FileHash -ErrorAction SilentlyContinue) {
        return (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.ToLowerInvariant()
    }
    $algorithm = [System.Security.Cryptography.SHA256]::Create()
    $stream = [System.IO.File]::OpenRead($Path)
    try {
        return ([BitConverter]::ToString($algorithm.ComputeHash($stream))).Replace("-", "").ToLowerInvariant()
    }
    finally {
        $stream.Dispose()
        $algorithm.Dispose()
    }
}

function Get-SaiaiInstallPath {
    if (-not [string]::IsNullOrWhiteSpace($env:SAIAI_INSTALL_DIR)) {
        $directory = $env:SAIAI_INSTALL_DIR
    }
    elseif (-not [string]::IsNullOrWhiteSpace($env:LOCALAPPDATA)) {
        $directory = Join-Path $env:LOCALAPPDATA "SAIAI\bin"
    }
    elseif (-not [string]::IsNullOrWhiteSpace($env:USERPROFILE)) {
        $directory = Join-Path $env:USERPROFILE "AppData\Local\SAIAI\bin"
    }
    else {
        throw "Cannot resolve the per-user install directory. Set SAIAI_INSTALL_DIR."
    }
    return [System.IO.Path]::GetFullPath((Join-Path $directory "saiai.exe"))
}

# How `saiai uninstall` reads SAIAI_INSTALL_DIR (kernel src/lib.rs
# env_dir_override and src/uninstall.rs explicit_install_dir_ok): "unset"
# (missing, empty or only whitespace: the default directory), "valid" or
# "invalid". A valid value is absolute and has no `..` component, both as
# Rust's std::path reads a Windows path: C:\x and C:/x, \\server\share\x,
# \\?\... and \\.\... are absolute; C:x, \x, x, .\x and ..\x are not. The
# uninstall refuses an invalid value and removes nothing, so setup must not
# install there either. Pure string work, so it is the same on every host.
function Get-SaiaiInstallDirectoryState {
    param([AllowNull()][AllowEmptyString()][string]$Value)

    if ([string]::IsNullOrWhiteSpace($Value)) { return "unset" }
    $ordinal = [StringComparison]::Ordinal
    # The end of the component starting at $Start: the next \ (or /, unless
    # $Verbatim) or the end of the value.
    $componentEnd = {
        param([int]$Start, [bool]$Verbatim)
        for ($index = $Start; $index -lt $Value.Length; $index++) {
            $character = $Value[$index]
            if ($character -ceq [char]'\' -or (-not $Verbatim -and $character -ceq [char]'/')) { return $index }
        }
        return $Value.Length
    }
    $isSeparator = { param([int]$Index) $Index -lt $Value.Length -and ($Value[$Index] -ceq [char]'\' -or $Value[$Index] -ceq [char]'/') }
    $isDrive = {
        param([int]$Index)
        if ($Index + 1 -ge $Value.Length -or $Value[$Index + 1] -cne [char]':') { return $false }
        $code = [int]$Value[$Index]
        return ($code -ge 65 -and $code -le 90) -or ($code -ge 97 -and $code -le 122)
    }
    # std's parse_prefix reads its first 8 bytes with / as \. Every prefix it
    # matches is ASCII, so counting UTF-16 characters here finds the same.
    $head = $Value.Substring(0, [Math]::Min(8, $Value.Length)).Replace('/', '\')
    $verbatim = $false
    $prefixLength = -1
    if ($head.StartsWith('\\', $ordinal)) {
        if ($head.StartsWith('\\?\', $ordinal) -and $Value.Substring(0, 4).IndexOf([char]'/') -lt 0) {
            # \\?\UNC\server\share, \\?\C:, \\?\anything: absolute; only \
            # separates.
            $verbatim = $true
            if ($head.StartsWith('\\?\UNC\', $ordinal)) {
                $serverEnd = & $componentEnd 8 $true
                $prefixLength = $serverEnd
                if ($serverEnd -lt $Value.Length) {
                    $shareEnd = & $componentEnd ($serverEnd + 1) $true
                    if ($shareEnd -gt $serverEnd + 1) { $prefixLength = $shareEnd }
                }
            }
            elseif ((& $isDrive 4) -and ($Value.Length -eq 6 -or (& $isSeparator 6))) {
                $prefixLength = 6
            }
            else {
                $prefixLength = & $componentEnd 4 $true
            }
        }
        elseif ($head.StartsWith('\\.\', $ordinal)) {
            # \\.\device: absolute.
            $prefixLength = & $componentEnd 4 $false
        }
        else {
            # \\server\share: absolute when both are named.
            $serverEnd = & $componentEnd 2 $false
            if ($serverEnd -gt 2 -and $serverEnd -lt $Value.Length) {
                $shareEnd = & $componentEnd ($serverEnd + 1) $false
                if ($shareEnd -gt $serverEnd + 1) { $prefixLength = $shareEnd }
            }
        }
    }
    elseif ((& $isDrive 0) -and (& $isSeparator 2)) {
        # C:\ or C:/ (C:x is relative to the drive's current directory).
        $prefixLength = 2
    }
    if ($prefixLength -lt 0) { return "invalid" }
    # After the prefix and its root separator, no component may be `..`.
    $rest = $Value.Substring($prefixLength)
    if (& $isSeparator $prefixLength) { $rest = $rest.Substring(1) }
    [char[]]$separators = if ($verbatim) { '\' } else { '\/' }
    foreach ($component in $rest.Split($separators)) {
        # Ordinal: -ceq compares strings by culture, which may ignore
        # characters such as U+200B that Rust compares byte for byte.
        if ([string]::Equals($component, "..", $ordinal)) { return "invalid" }
    }
    return "valid"
}

# Writes why and returns $false when `saiai uninstall` would refuse
# SAIAI_INSTALL_DIR (see Get-SaiaiInstallDirectoryState).
function Test-SaiaiInstallDirectory {
    $value = [Environment]::GetEnvironmentVariable("SAIAI_INSTALL_DIR", "Process")
    if ((Get-SaiaiInstallDirectoryState -Value $value) -cne "invalid") { return $true }
    [Console]::Error.WriteLine("SAIAI_INSTALL_DIR must be an absolute path without ``..`` components, got $value; nothing was changed.")
    [Console]::Error.WriteLine("Set it to the full path of the directory (as ``saiai uninstall`` requires), or remove it to use the default directory.")
    return $false
}

function Add-SaiaiPath {
    param([Parameter(Mandatory = $true)][string]$Directory)

    $comparison = [System.StringComparison]::OrdinalIgnoreCase
    $userPath = [string][Environment]::GetEnvironmentVariable("Path", "User")
    $userParts = @($userPath.Split(';') | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
    $present = $false
    foreach ($part in $userParts) {
        if ([string]::Equals($part.TrimEnd('\'), $Directory.TrimEnd('\'), $comparison)) {
            $present = $true
            break
        }
    }
    if (-not $present) {
        $newPath = if ([string]::IsNullOrWhiteSpace($userPath)) { $Directory } else { "$userPath;$Directory" }
        [Environment]::SetEnvironmentVariable("Path", $newPath, "User")
    }

    $processParts = @(([string]$env:Path).Split(';'))
    if (-not ($processParts | Where-Object {
        -not [string]::IsNullOrWhiteSpace($_) -and
        [string]::Equals($_.TrimEnd('\'), $Directory.TrimEnd('\'), $comparison)
    })) {
        $env:Path = "$Directory;$env:Path"
        # New to this process: a console that started this script as a
        # separate process does not have it yet.
        $script:SaiaiPathAdded = $true
    }
}

# Ensures the managed shims directory is the first entry in this PowerShell
# session's $env:Path without modifying the persisted User Path (which
# `saiai init-antigravity` / `saiai init-grok` already manages).
function Set-SaiaiShimsFirstInSessionPath {
    param([Parameter(Mandatory = $true)][string]$Directory)

    $comparison = [System.StringComparison]::OrdinalIgnoreCase
    $target = $Directory.TrimEnd('\')
    if ([string]::IsNullOrWhiteSpace($target)) { return $false }

    $rawPath = [string]$env:Path
    $parts = @($rawPath.Split(';') | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
    $remaining = @($parts | Where-Object {
        -not [string]::Equals($_.TrimEnd('\'), $target, $comparison)
    })
    if ($parts.Count -gt 0 -and [string]::Equals($parts[0].TrimEnd('\'), $target, $comparison) -and $remaining.Count -eq ($parts.Count - 1)) {
        return $true
    }

    $env:Path = (@($target) + $remaining) -join ';'
    return $true
}

function Test-SaiaiDirectoryOverride {
    param([string]$Name, [string]$Default)
    $raw = [Environment]::GetEnvironmentVariable($Name, "Process")
    if ($null -eq $raw) { return $false }
    if ([string]::IsNullOrWhiteSpace($raw)) { throw "$Name is empty; unset it to use the default environment." }
    return -not [string]::Equals([IO.Path]::GetFullPath($raw).TrimEnd('\'),
        [IO.Path]::GetFullPath($Default).TrimEnd('\'), [StringComparison]::OrdinalIgnoreCase)
}

function Stop-SaiaiForReplacement {
    param(
        [Parameter(Mandatory = $true)][string]$Path,
        [ValidateSet("claude", "codex", "antigravity", "grok")][string]$Product = "claude",
        # The short setup output: the stop's standard output is shown only if
        # it fails (stop starts no proxy, so reading its output cannot wait
        # on a detached worker); standard error always reaches the console.
        [switch]$Quiet
    )

    $helpText = (& $Path --help | Out-String)
    if ($LASTEXITCODE -ne 0) { throw "Could not inspect the installed SAIAI client's environment support." }
    $stopOutput = ""
    if ($helpText.Contains("--environment")) {
        $stopEnvironment = if ($Product -eq "antigravity" -or $Product -eq "grok") { "default" } else { $Product }
        if (-not $Quiet) { Write-Host "Stopping only the selected SAIAI environment before updating..." -ForegroundColor DarkGray }
        if ($Quiet) { $stopOutput = (& $Path --environment $stopEnvironment stop | Out-String) }
        else { & $Path --environment $stopEnvironment stop | Out-Host }
    }
    else {
        $preserveLegacy = if ($Product -eq "antigravity" -or $Product -eq "grok") {
            Test-SaiaiDirectoryOverride -Name "SAIAI_HOME" -Default (Join-Path $env:USERPROFILE ".saiai")
        }
        else {
            $variable = if ($Product -eq "codex") { "CODEX_HOME" } else { "CLAUDE_CONFIG_DIR" }
            $defaultDirectory = Join-Path $env:USERPROFILE ("." + $Product)
            (Test-SaiaiDirectoryOverride -Name $variable -Default $defaultDirectory) -or
                (Test-SaiaiDirectoryOverride -Name "SAIAI_HOME" -Default (Join-Path $env:USERPROFILE ".saiai"))
        }
        if ($preserveLegacy) {
            Write-Host "Preserving the old shared proxy while installing for a separate environment. If Windows prevents replacement, close the existing client explicitly and retry." -ForegroundColor DarkGray
            return
        }
        if (-not $Quiet) { Write-Host "Stopping the legacy default SAIAI proxy before updating..." -ForegroundColor DarkGray }
        if ($Quiet) { $stopOutput = (& $Path stop | Out-String) }
        else { & $Path stop | Out-Host }
    }
    $stopExitCode = [int]$LASTEXITCODE
    if ($stopExitCode -ne 0) {
        if ($stopOutput) { Write-Host $stopOutput.TrimEnd() }
        throw "Selected SAIAI environment could not be stopped before update (exit $stopExitCode)."
    }
}

function Move-SaiaiCandidate {
    param(
        [Parameter(Mandatory = $true)][string]$Source,
        [Parameter(Mandatory = $true)][string]$Destination
    )

    # taskkill can return before Windows releases every executable handle held
    # by the detached proxy worker. Retry long enough for that normal teardown
    # race, but return as soon as the replacement succeeds.
    $maximumAttempts = 120
    $lastError = $null
    foreach ($attempt in 1..$maximumAttempts) {
        try {
            if (Test-Path -LiteralPath $Destination -PathType Leaf) {
                # The staged candidate lives in the installation directory, so
                # it is on the same volume as the installed executable.
                # File.Replace is the explicit Windows PowerShell 5.1 API for
                # replacing an existing file; it avoids relying on the
                # FileSystem provider's Move-Item error mapping.
                # PowerShell binds a null backup path as an empty path, so use
                # a unique same-volume temporary backup and remove it after
                # replacement. The user-visible rollback backup is managed
                # separately as saiai-previous.exe.
                $replacementBackup = Join-Path (Split-Path -Parent $Destination) (".saiai.replace." + [guid]::NewGuid().ToString("N") + ".bak")
                try {
                    [System.IO.File]::Replace($Source, $Destination, $replacementBackup, $true)
                }
                finally {
                    Remove-Item -LiteralPath $replacementBackup -Force -ErrorAction SilentlyContinue
                }
            }
            else {
                [System.IO.File]::Move($Source, $Destination)
            }
            return
        }
        catch {
            $lastError = $_
            if ($attempt -lt $maximumAttempts) {
                Start-Sleep -Milliseconds 250
            }
        }
    }
    throw "Could not replace existing SAIAI binary at $Destination after $maximumAttempts attempts: $($lastError.Exception.Message)"
}

function ConvertTo-WindowsCommandLineArgument {
    param([AllowNull()][AllowEmptyString()][string]$Value)

    # The per-argument ProcessStartInfo collection is only available on modern
    # .NET. The public wrapper must also run from inbox Windows PowerShell 5.1,
    # whose .NET Framework ProcessStartInfo exposes only the string Arguments API.
    # Quote with the CommandLineToArgvW/MSVC rules so the native CLI receives
    # precisely the original URL, Key, and optional flags.
    if ($null -eq $Value -or $Value.Length -eq 0) {
        return '""'
    }
    if ($Value -notmatch '[\s"]') {
        return $Value
    }

    $builder = [System.Text.StringBuilder]::new()
    $null = $builder.Append('"')
    $backslashCount = 0
    foreach ($character in $Value.ToCharArray()) {
        if ($character -eq [char]'\') {
            $backslashCount++
            continue
        }
        if ($character -eq [char]'"') {
            $null = $builder.Append((('\' * (($backslashCount * 2) + 1)) -join ''))
            $null = $builder.Append('"')
            $backslashCount = 0
            continue
        }
        if ($backslashCount -gt 0) {
            $null = $builder.Append((('\' * $backslashCount) -join ''))
            $backslashCount = 0
        }
        $null = $builder.Append($character)
    }
    if ($backslashCount -gt 0) {
        $null = $builder.Append((('\' * ($backslashCount * 2)) -join ''))
    }
    $null = $builder.Append('"')
    return $builder.ToString()
}

function Invoke-SaiaiNative {
    param(
        [Parameter(Mandatory = $true)][string]$Path,
        [Parameter(Mandatory = $true)][string[]]$Arguments
    )

    # Native initialization may launch the detached local-proxy worker. Keep
    # its stdout attached to the invoking console rather than a PowerShell
    # output pipeline, whose inherited write handle could keep callers waiting
    # after the initializer has exited.
    $startInfo = [Diagnostics.ProcessStartInfo]::new()
    $startInfo.FileName = $Path
    $startInfo.UseShellExecute = $false
    $encodedArguments = @()
    foreach ($argument in $Arguments) {
        $encodedArguments += ConvertTo-WindowsCommandLineArgument -Value $argument
    }
    $startInfo.Arguments = [string]::Join(" ", [string[]]$encodedArguments)
    $process = [Diagnostics.Process]::new()
    $process.StartInfo = $startInfo
    try {
        $null = $process.Start()
        $process.WaitForExit()
        return [int]$process.ExitCode
    }
    finally {
        $process.Dispose()
    }
}

function Get-SaiaiRelease {
    param(
        [Parameter(Mandatory = $true)][Net.WebClient]$Client,
        [Parameter(Mandatory = $true)][string]$DownloadBase,
        [Parameter(Mandatory = $true)][string]$Asset,
        [Parameter(Mandatory = $true)][string]$ManifestPath,
        [switch]$Quiet
    )

    if (-not $Quiet) { Write-Host "Checking SAIAI client release metadata..." -ForegroundColor Cyan }
    $Client.DownloadFile("$DownloadBase/manifest.json", $ManifestPath)
    $manifest = Get-Content -LiteralPath $ManifestPath -Raw | ConvertFrom-Json
    if ([int]$manifest.manifest_schema -ne 1) {
        throw "Unsupported SAIAI manifest schema."
    }
    if ([string]$manifest.client_mode -cne "local-proxy") {
        throw "Release is not a SAIAI local-proxy client."
    }
    if ([int]$manifest.configuration_schema_version -ne 1) {
        throw "Unsupported SAIAI configuration schema."
    }
    $entry = $manifest.assets.PSObject.Properties[$Asset]
    if ($null -eq $entry) {
        throw "Manifest does not contain $Asset."
    }
    $release = [pscustomobject]@{
        Sha256 = [string]$entry.Value.sha256
        Size = [long]$entry.Value.size
        Version = [string]$manifest.version
    }
    if ($release.Sha256 -notmatch '^[0-9a-f]{64}$' -or $release.Size -le 0) {
        throw "Manifest metadata is invalid for $Asset."
    }
    return $release
}

function Save-SaiaiReleaseAsset {
    param(
        [Parameter(Mandatory = $true)][Net.WebClient]$Client,
        [Parameter(Mandatory = $true)][string]$DownloadBase,
        [Parameter(Mandatory = $true)][string]$Asset,
        [Parameter(Mandatory = $true)]$Release,
        [Parameter(Mandatory = $true)][string]$Destination,
        [switch]$Quiet
    )

    if (-not $Quiet) { Write-Host "Downloading $Asset..." -ForegroundColor Cyan }
    $Client.DownloadFile("$DownloadBase/$Asset", $Destination)
    if ((Get-Item -LiteralPath $Destination).Length -ne $Release.Size) {
        throw "Size mismatch for $Asset."
    }
    if ((Get-SaiaiSha256 -Path $Destination) -cne $Release.Sha256) {
        throw "SHA-256 mismatch for $Asset."
    }
}

function Get-SaiaiDownloadBase {
    if ([string]::IsNullOrWhiteSpace($env:SAIAI_DOWNLOAD_BASE)) {
        return "https://api.saiai.top/saiai-cli"
    }
    return $env:SAIAI_DOWNLOAD_BASE.TrimEnd('/')
}

function Test-SaiaiUninstallSupport {
    param([string]$Path, [string[]]$Arguments = @())

    if ([string]::IsNullOrWhiteSpace($Path) -or -not (Test-Path -LiteralPath $Path -PathType Leaf)) {
        return $false
    }
    $ErrorActionPreference = "Continue"
    try {
        $probe = @(& $Path uninstall --dry-run --yes @Arguments 2>$null)
        return ($LASTEXITCODE -eq 0) -and ($probe -ccontains "SAIAI uninstall plan")
    }
    catch {
        return $false
    }
}

# The native client is the only uninstall executor: find or download a capable
# client; this wrapper never deletes files itself.
function Invoke-SaiaiUninstall {
    param([string[]]$Arguments)

    foreach ($argument in $Arguments) {
        if (@("--yes", "--dry-run", "--forget-unknown-environments") -cnotcontains $argument) {
            [Console]::Error.WriteLine("Usage: Invoke-Saiai uninstall [--yes] [--dry-run] [--forget-unknown-environments]")
            return 2
        }
    }
    if (-not (Test-SaiaiInstallDirectory)) { return 2 }
    $candidates = @()
    try { $candidates += Get-SaiaiInstallPath } catch {}
    $command = Get-Command saiai -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
    if ($null -ne $command) { $candidates += $command.Source }
    $executor = $null
    foreach ($candidate in $candidates) {
        if (Test-SaiaiUninstallSupport -Path $candidate -Arguments $Arguments) {
            $executor = $candidate
            break
        }
    }
    $temporary = Join-Path ([System.IO.Path]::GetTempPath()) ("saiai-uninstall-" + [guid]::NewGuid().ToString("N"))
    try {
        if ($null -eq $executor) {
            Write-Host "No installed SAIAI client supports uninstall; downloading the current release to a temporary directory." -ForegroundColor DarkGray
            try {
                $null = New-Item -ItemType Directory -Path $temporary -Force
                [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
                $progressBefore = $ProgressPreference
                $ProgressPreference = "SilentlyContinue"
                $client = New-Object Net.WebClient
                try {
                    $asset = Get-SaiaiAssetName
                    $downloadBase = Get-SaiaiDownloadBase
                    $release = Get-SaiaiRelease -Client $client -DownloadBase $downloadBase -Asset $asset -ManifestPath (Join-Path $temporary "manifest.json")
                    $executor = Join-Path $temporary "saiai-uninstall.exe"
                    Save-SaiaiReleaseAsset -Client $client -DownloadBase $downloadBase -Asset $asset -Release $release -Destination $executor
                }
                finally {
                    $client.Dispose()
                    $ProgressPreference = $progressBefore
                }
            }
            catch {
                [Console]::Error.WriteLine("Could not download a SAIAI client that supports uninstall ($($_.Exception.Message)). Nothing was changed.")
                [Console]::Error.WriteLine("Retry when the network is available, or remove SAIAI manually: run ``saiai stop``, delete %USERPROFILE%\.saiai and %LOCALAPPDATA%\SAIAI, remove the SAIAI env entries from %USERPROFILE%\.claude\settings.json and the `"# BEGIN SAIAI CODEX IDE (managed)`" block from %USERPROFILE%\.codex\.env, then run ``codex login``.")
                return 1
            }
        }
        return Invoke-SaiaiNative -Path $executor -Arguments (@("uninstall") + $Arguments)
    }
    finally {
        Remove-Item -LiteralPath $temporary -Recurse -Force -ErrorAction SilentlyContinue
    }
}

# Invoke-Saiai's result. It sets $LASTEXITCODE to the exit code and returns
# it only when it is not 0: typed as the site shows it (irm ... | iex;
# Invoke-Saiai ...), a success leaves no stray "0" under the summary, while
# exit (Invoke-Saiai ...) and the standalone run below still exit with it.
function Complete-SaiaiCommand {
    param([int]$ExitCode)
    $global:LASTEXITCODE = $ExitCode
    if ($ExitCode -ne 0) { return $ExitCode }
}

function Invoke-Saiai {
    param(
        [Parameter(ValueFromRemainingArguments = $true)]
        [string[]]$Arguments
    )

    $provided = @($Arguments)
    # Setup prints a short summary; --verbose, -Verbose or SAIAI_SETUP_VERBOSE=1
    # shows every step and the full saiai init output. Warnings and errors
    # always show. Invoke-Saiai is an advanced function ([Parameter()]), so
    # -Verbose arrives as the common parameter, not in $Arguments. The option is
    # the wrapper's own (saiai init rejects it) and is not passed on; the value
    # after --api-key or --base-url is always passed on as given.
    $verbose = [bool]$PSBoundParameters["Verbose"] -or ([string]$env:SAIAI_SETUP_VERBOSE -ceq "1")
    # -Verbose would also make cmdlets such as New-Item print their own lines.
    $VerbosePreference = "SilentlyContinue"
    $verboseArgument = $false
    $remaining = @()
    $valueNext = $false
    foreach ($argument in $provided) {
        if ($valueNext) { $remaining += $argument; $valueNext = $false }
        elseif ($argument -ieq "--verbose" -or $argument -ieq "-Verbose") { $verboseArgument = $true }
        else {
            $remaining += $argument
            $valueNext = ($argument -ieq "--api-key" -or $argument -ieq "--base-url")
        }
    }
    $usage = "Usage: Invoke-Saiai <base_url> <api_key> [--verbose] OR Invoke-Saiai init-codex <base_url> <api_key> [--websockets] [--verbose] OR Invoke-Saiai init-antigravity <base_url> <api_key> [--replace] [--verbose] OR Invoke-Saiai init-grok <base_url> <api_key> [--replace] [--verbose] OR Invoke-Saiai uninstall [--yes] [--dry-run] [--forget-unknown-environments]"
    if ($remaining.Count -ge 1 -and $remaining[0] -ceq "uninstall") {
        # Uninstall has no verbose mode (it always shows everything).
        if ([bool]$PSBoundParameters["Verbose"] -or $verboseArgument) {
            [Console]::Error.WriteLine($usage)
            return Complete-SaiaiCommand 2
        }
        $uninstallExitCode = Invoke-SaiaiUninstall -Arguments @($remaining | Select-Object -Skip 1)
        return Complete-SaiaiCommand $uninstallExitCode
    }
    if ($remaining.Count -ge 1 -and (
        ($remaining[0] -ieq "init-antigravity" -and $remaining[0] -cne "init-antigravity") -or
        ($remaining[0] -ieq "init-grok" -and $remaining[0] -cne "init-grok") -or
        ($remaining[0] -ieq "init-codex" -and $remaining[0] -cne "init-codex")
    )) {
        [Console]::Error.WriteLine($usage)
        return Complete-SaiaiCommand 2
    }
    $verbose = $verbose -or $verboseArgument
    $provided = $remaining
    if ($provided.Count -lt 2) {
        [Console]::Error.WriteLine($usage)
        return Complete-SaiaiCommand 2
    }
    if (-not (Test-SaiaiInstallDirectory)) { return Complete-SaiaiCommand 2 }
    $quiet = -not $verbose
    $product = if ($provided[0] -ceq "init-codex") { "codex" } elseif ($provided[0] -ceq "init-antigravity") { "antigravity" } elseif ($provided[0] -ceq "init-grok") { "grok" } else { "claude" }
    $temporary = Join-Path ([System.IO.Path]::GetTempPath()) ("saiai-install-" + [guid]::NewGuid().ToString("N"))

    try {
        $asset = Get-SaiaiAssetName
        $downloadBase = Get-SaiaiDownloadBase
        $installPath = Get-SaiaiInstallPath
        $installDirectory = Split-Path -Parent $installPath
        $backupPath = Join-Path $installDirectory "saiai-previous.exe"
        $null = New-Item -ItemType Directory -Path $temporary -Force
        $manifestPath = Join-Path $temporary "manifest.json"
        $candidatePath = Join-Path $temporary "saiai.exe"

        [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
        $progressBefore = $ProgressPreference
        $ProgressPreference = "SilentlyContinue"
        $client = New-Object Net.WebClient
        try {
            $release = Get-SaiaiRelease -Client $client -DownloadBase $downloadBase -Asset $asset -ManifestPath $manifestPath -Quiet:$quiet
            $expectedSha256 = $release.Sha256
            $releaseVersion = $release.Version

            $null = New-Item -ItemType Directory -Path $installDirectory -Force
            if (Test-Path -LiteralPath $installPath -PathType Container) {
                throw "Install path is a directory: $installPath"
            }
            if (Test-Path -LiteralPath $installPath -PathType Leaf) {
                $installedItem = Get-Item -LiteralPath $installPath -Force
                if (($installedItem.Attributes -band [System.IO.FileAttributes]::ReparsePoint) -ne 0) {
                    throw "Refusing to use reparse-point install path: $installPath"
                }
            }

            $installedMatches = (Test-Path -LiteralPath $installPath -PathType Leaf) -and
                ((Get-SaiaiSha256 -Path $installPath) -ceq $expectedSha256)
            $binaryUpdated = $false
            if ($installedMatches) {
                if ($verbose) { Write-Host "SAIAI $releaseVersion is already installed; binary download skipped." -ForegroundColor DarkGray }
            }
            else {
                $binaryUpdated = $true
                if ($quiet) { Write-Host ("Installing SAIAI " + $(if ($releaseVersion) { "$releaseVersion " } else { "" }) + "...") }
                Save-SaiaiReleaseAsset -Client $client -DownloadBase $downloadBase -Asset $asset -Release $release -Destination $candidatePath -Quiet:$quiet

                $installedExists = Test-Path -LiteralPath $installPath -PathType Leaf
                if ($installedExists) {
                    Stop-SaiaiForReplacement -Path $installPath -Product $product -Quiet:$quiet
                }
                if ($installedExists -and
                    -not (Test-Path -LiteralPath $backupPath)) {
                    [System.IO.File]::Copy($installPath, $backupPath, $false)
                    if ($verbose) { Write-Host "Preserved the previous client at $backupPath." -ForegroundColor DarkGray }
                }
                $stagedPath = Join-Path $installDirectory (".saiai.install." + [guid]::NewGuid().ToString("N") + ".exe")
                try {
                    [System.IO.File]::Copy($candidatePath, $stagedPath, $false)
                    Move-SaiaiCandidate -Source $stagedPath -Destination $installPath
                }
                finally {
                    Remove-Item -LiteralPath $stagedPath -Force -ErrorAction SilentlyContinue
                }
                if ($verbose) { Write-Host "Installed SAIAI $releaseVersion at $installPath." -ForegroundColor Green }
            }
        }
        finally {
            $client.Dispose()
            $ProgressPreference = $progressBefore
        }

        $script:SaiaiPathAdded = $false
        Add-SaiaiPath -Directory $installDirectory
        # The summary says plain saiai only when that runs the program just set
        # up (an older saiai may come first on PATH).
        $resolved = Get-Command saiai -CommandType Application -ErrorAction SilentlyContinue | Select-Object -First 1
        $saiaiCommand = "& '" + $installPath.Replace("'", "''") + "'"
        if ($null -ne $resolved -and [string]::Equals([IO.Path]::GetFullPath([string]$resolved.Source), $installPath, [StringComparison]::OrdinalIgnoreCase)) {
            $saiaiCommand = "saiai"
        }
        $previousBinaryUpdated = $env:SAIAI_BINARY_UPDATED
        $env:SAIAI_BINARY_UPDATED = if ($binaryUpdated) { "1" } else { "0" }
        # Keep the native client's human-readable stdout visible without
        # mixing it into this function's scalar exit-code result. PowerShell
        # otherwise captures both values when callers assign Invoke-Saiai.
        # saiai init prints only warnings and errors with --brief; the summary
        # below replaces its step-by-step lines. Success is its exit code,
        # never its output.
        # --brief goes right after the subcommand: after the user's arguments
        # it could be taken as the value of a trailing --api-key or --base-url.
        try {
            if ($product -eq "codex" -or $product -eq "antigravity" -or $product -eq "grok") {
                $subArgs = @($provided | Select-Object -Skip 1)
                $nativeArguments = if ($quiet) { @($provided[0], "--brief") + $subArgs } else { @($provided[0]) + $subArgs }
                $exitCode = Invoke-SaiaiNative -Path $installPath -Arguments $nativeArguments
            }
            else {
                $nativeArguments = if ($quiet) { @("init", "--brief") + $provided } else { @("init") + $provided }
                $exitCode = Invoke-SaiaiNative -Path $installPath -Arguments $nativeArguments
            }
        }
        finally {
            $env:SAIAI_BINARY_UPDATED = $previousBinaryUpdated
        }
        $shimsReadyInSession = $false
        if (($product -eq "antigravity" -or $product -eq "grok") -and $exitCode -eq 0) {
            try {
                $saiaiHomeRaw = [Environment]::GetEnvironmentVariable("SAIAI_HOME", "Process")
                $shimsDir = $null
                if (-not [string]::IsNullOrWhiteSpace($saiaiHomeRaw)) {
                    $shimsDir = Join-Path ([IO.Path]::GetFullPath($saiaiHomeRaw)) "shims"
                }
                elseif (-not [string]::IsNullOrWhiteSpace($env:USERPROFILE)) {
                    $shimsDir = Join-Path ([IO.Path]::GetFullPath($env:USERPROFILE)) ".saiai\shims"
                }
                if (-not [string]::IsNullOrWhiteSpace($shimsDir) -and (Test-Path -LiteralPath $shimsDir -PathType Container)) {
                    $shimsReadyInSession = [bool](Set-SaiaiShimsFirstInSessionPath -Directory $shimsDir)
                }
            }
            catch {
                $shimsReadyInSession = $false
            }
        }
        if ($quiet) {
            if ($exitCode -ne 0) {
                [Console]::Error.WriteLine("SAIAI setup failed (saiai exited with $exitCode). Run the same command with --verbose to see every step.")
            }
            else {
                Write-SaiaiSummary -Product $product -Command $saiaiCommand -NewTerminal:($saiaiCommand -ceq "saiai" -and [bool]$script:SaiaiStandalone -and [bool]$script:SaiaiPathAdded) -ShimsReadyInSession:($shimsReadyInSession -and -not [bool]$script:SaiaiStandalone)
            }
        }
        return Complete-SaiaiCommand $exitCode
    }
    catch {
        if ($quiet) {
            [Console]::Error.WriteLine("SAIAI setup failed: $($_.Exception.Message) Run the same command with --verbose to see every step.")
        }
        throw
    }
    finally {
        Remove-Item -LiteralPath $temporary -Recurse -Force -ErrorAction SilentlyContinue
    }
}

# The short summary after a successful setup. SAIAI_SKIP_START=1 (and only
# that value) makes saiai init skip the start. Setup has put the install
# directory on PATH, for this session as well.
# -Command: how to run the installed saiai (plain saiai, or its path).
# -NewTerminal: this script ran as its own process (powershell -File) and
# put the install directory on PATH just now; the console that started it
# finds saiai only in a new terminal. (Piped into iex, this session has it.)
# -ShimsReadyInSession: for Antigravity or Grok in an iex session, the managed
# shims directory exists and has been placed first on this session's $env:Path.
function Write-SaiaiSummary {
    param(
        [ValidateSet("claude", "codex", "antigravity", "grok")][string]$Product,
        [string]$Command = "saiai",
        [switch]$NewTerminal,
        [switch]$ShimsReadyInSession
    )

    $later = if ($NewTerminal) { "  (in a new terminal)" } else { "" }
    $skipped = [string]$env:SAIAI_SKIP_START -ceq "1"
    if ($Product -eq "antigravity") {
        if ($skipped) {
            Write-Host "Done: Antigravity is set up for the SAIAI local proxy; setup did not start it."
            if ($NewTerminal) { Write-Host "Next: $Command --environment default start, then run agy or $Command agy  (in a new terminal)" }
            elseif ($ShimsReadyInSession) { Write-Host "Next: $Command --environment default start, then run agy (or $Command agy)" }
            else { Write-Host "Next: $Command --environment default start, then run agy (in a new terminal) or $Command agy" }
        }
        else {
            Write-Host "Done: Antigravity now goes through the SAIAI local proxy."
            if ($NewTerminal) { Write-Host "Next: run agy or $Command agy  (in a new terminal)" }
            elseif ($ShimsReadyInSession) { Write-Host "Next: run agy (or $Command agy)" }
            else { Write-Host "Next: run agy (in a new terminal) or $Command agy" }
        }
        Write-Host "Check: $Command doctor antigravity    Disable: $Command agy logout    Remove all: $Command uninstall$later"
        return
    }
    if ($Product -eq "grok") {
        if ($skipped) {
            Write-Host "Done: Grok is set up for the SAIAI local proxy; setup did not start it."
            if ($NewTerminal) { Write-Host "Next: $Command --environment default start, then run grok or $Command grok  (in a new terminal)" }
            elseif ($ShimsReadyInSession) { Write-Host "Next: $Command --environment default start, then run grok (or $Command grok)" }
            else { Write-Host "Next: $Command --environment default start, then run grok (in a new terminal) or $Command grok" }
        }
        else {
            Write-Host "Done: Grok now goes through the SAIAI local proxy."
            if ($NewTerminal) { Write-Host "Next: run grok or $Command grok  (in a new terminal)" }
            elseif ($ShimsReadyInSession) { Write-Host "Next: run grok (or $Command grok)" }
            else { Write-Host "Next: run grok (in a new terminal) or $Command grok" }
        }
        Write-Host "Check: $Command doctor grok    Disable: $Command grok logout    Remove all: $Command uninstall$later"
        return
    }
    if ($Product -eq "codex") {
        if ($skipped) { Write-Host "Done: Codex is set up for the SAIAI local proxy; setup did not start it." }
        else { Write-Host "Done: Codex is set up for the SAIAI local proxy." }
        # `saiai codex` starts the proxy when it is not running.
        Write-Host "Next: run $Command codex$later"
        Write-Host "Check: $Command doctor codex    Remove: $Command uninstall$later"
        return
    }
    if ($skipped) {
        Write-Host "Done: Claude Code is set up for the SAIAI local proxy; setup did not start it."
        Write-Host "Next: $Command --environment claude start, then run claude$later"
    }
    else {
        Write-Host "Done: Claude Code now goes through the SAIAI local proxy."
        Write-Host "Next: run claude"
    }
    Write-Host "Check: $Command doctor claude    Remove: $Command uninstall$later"
}

if ($args.Count -gt 0) {
    $script:SaiaiStandalone = $true
    # Invoke-Saiai returns only a non-zero exit code (nothing on success).
    $exitCode = Invoke-Saiai @args
    if ($exitCode) {
        exit $exitCode
    }
}
