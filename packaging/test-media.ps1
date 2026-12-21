[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)][string]$AppDir,
    [Parameter(Mandatory = $true)][string]$TestExecutable,
    [string]$MediaArchive = '',
    [string]$PluginSeedDirectory = ''
)

$ErrorActionPreference = "Stop"
$app = (Resolve-Path -LiteralPath $AppDir).Path
$testSource = (Resolve-Path -LiteralPath $TestExecutable).Path
$resources = Join-Path $app "resources"
. "$PSScriptRoot\media-runtime.ps1"
. "$PSScriptRoot\media-package-policy.ps1"
$repo = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot "..")).Path
$manifest = Get-MediaRuntimeManifest
if (-not $MediaArchive) { $MediaArchive = Join-Path $repo "resources\vendor\$($manifest.archive)" }
$archivePath = (Resolve-Path -LiteralPath $MediaArchive).Path
$archiveHash = (Get-FileHash -LiteralPath $archivePath -Algorithm SHA256).Hash.ToLowerInvariant()
if ($archiveHash -ne $manifest.sha256) { throw "Media plugin test archive checksum mismatch: $archivePath" }
Assert-NoBundledMedia -Directory $app
$seedDirectory = ''
if ($PluginSeedDirectory) {
    $seedDirectory = (Resolve-Path -LiteralPath $PluginSeedDirectory).Path
    # A trailing backslash escapes the closing quote in a Windows command line.
    $seedDirectory = $seedDirectory.TrimEnd('\', '/')
    if ($seedDirectory.EndsWith(':')) { $seedDirectory += '\.' }
    Assert-BundledPluginSeeds -Directory $seedDirectory
}
$editionPath = Join-Path $app 'edition.json'
if (Test-Path -LiteralPath $editionPath) {
    $edition = (Get-Content -LiteralPath $editionPath -Raw | ConvertFrom-Json).edition
    if (($edition -eq 'Bundled') -ne [bool]$seedDirectory) {
        throw "Bundled verification requires all four extracted plugin seeds; other editions must not provide seeds."
    }
}
foreach ($relative in @("FastCmd.exe", "fastcmd_ffi.dll", "Qt6Core.dll", "resources\vendor\ffmpeg-runtime.json")) {
    if (-not (Test-Path -LiteralPath (Join-Path $app $relative) -PathType Leaf)) {
        throw "Packaged media dependency missing: $relative in $app"
    }
}

# Run the actual desktop controllers against the distributed DLLs and resources.
# The temporary test executable must never become part of a release archive.
$testCopy = Join-Path $app "fastcmd-media-smoke.exe"
if (Test-Path -LiteralPath $testCopy) { throw "Test executable already exists: $testCopy" }
$runDirectory = Join-Path $repo "build\media-smoke\$([guid]::NewGuid().ToString('N'))"
New-Item -ItemType Directory -Path $runDirectory -Force | Out-Null
foreach ($directory in @("profile", "local", "roaming", "temp", "data")) {
    New-Item -ItemType Directory -Path (Join-Path $runDirectory $directory) -Force | Out-Null
}
$process = $null
try {
    Copy-Item -LiteralPath $testSource -Destination $testCopy
    $start = [Diagnostics.ProcessStartInfo]::new()
    $start.FileName = $testCopy
    $start.Arguments = 'packaged-video "{0}" "{1}"' -f $resources, $archivePath
    if ($seedDirectory) { $start.Arguments += ' "{0}"' -f $seedDirectory }
    $start.WorkingDirectory = $runDirectory
    $start.UseShellExecute = $false
    $start.CreateNoWindow = $true
    $start.RedirectStandardOutput = $true
    $start.RedirectStandardError = $true
    # Keep Windows runtime support only. In particular, exclude Qt SDK, Cargo,
    # Scoop, WinGet and the developer/test FFmpeg from executable discovery.
    $start.EnvironmentVariables["PATH"] = "$app;$env:SystemRoot\System32;$env:SystemRoot"
    $start.EnvironmentVariables["USERPROFILE"] = Join-Path $runDirectory "profile"
    $start.EnvironmentVariables["LOCALAPPDATA"] = Join-Path $runDirectory "local"
    $start.EnvironmentVariables["APPDATA"] = Join-Path $runDirectory "roaming"
    $start.EnvironmentVariables["TEMP"] = Join-Path $runDirectory "temp"
    $start.EnvironmentVariables["TMP"] = Join-Path $runDirectory "temp"
    $start.EnvironmentVariables["FASTCMD_DATA_DIR"] = Join-Path $runDirectory "data"
    $start.EnvironmentVariables["POPTOOLS_DATA_DIR"] = Join-Path $runDirectory "absent-legacy-data"
    # A developer's active project must not supply the packaged terminal's Python.
    foreach ($key in @("VIRTUAL_ENV", "CONDA_PREFIX", "PYTHONHOME", "PYTHONPATH")) {
        $start.EnvironmentVariables.Remove($key)
    }
    # Both the offline seeds and local archive lifecycle must work without a
    # download; a loopback discard proxy makes accidental network use fail.
    $start.EnvironmentVariables["HTTP_PROXY"] = 'http://127.0.0.1:9'
    $start.EnvironmentVariables["HTTPS_PROXY"] = 'http://127.0.0.1:9'
    $start.EnvironmentVariables["ALL_PROXY"] = 'http://127.0.0.1:9'
    $start.EnvironmentVariables["NO_PROXY"] = ''
    # Exercise the Windows platform plugin that is actually shipped. The video
    # controller test creates no visible window and needs no SDK-only plugins.
    $start.EnvironmentVariables["QT_QPA_PLATFORM"] = "windows"
    $start.EnvironmentVariables["QT_PLUGIN_PATH"] = $app
    $start.EnvironmentVariables["QT_QPA_PLATFORM_PLUGIN_PATH"] = Join-Path $app "platforms"
    $start.EnvironmentVariables["QT_FORCE_STDERR_LOGGING"] = "1"
    $start.EnvironmentVariables.Remove("QML_IMPORT_PATH")
    $start.EnvironmentVariables.Remove("QML2_IMPORT_PATH")
    $process = [Diagnostics.Process]::new()
    $process.StartInfo = $start
    if (-not $process.Start()) { throw "Could not start packaged media verification" }
    $stdoutTask = $process.StandardOutput.ReadToEndAsync()
    $stderrTask = $process.StandardError.ReadToEndAsync()
    if (-not $process.WaitForExit(360000)) {
        # /T also stops FFmpeg children on Windows PowerShell/.NET Framework.
        & "$env:SystemRoot\System32\taskkill.exe" /PID $process.Id /T /F | Out-Null
        [void]$process.WaitForExit(5000)
        throw "Packaged media verification timed out: $app"
    }
    $stdout = $stdoutTask.GetAwaiter().GetResult()
    $stderr = $stderrTask.GetAwaiter().GetResult()
    [IO.File]::WriteAllText((Join-Path $runDirectory "stdout.log"), $stdout)
    [IO.File]::WriteAllText((Join-Path $runDirectory "stderr.log"), $stderr)
    if ($process.ExitCode -ne 0 -or $stderr -notmatch 'PASS packaged-video') {
        throw "Packaged media verification failed (exit $($process.ExitCode)): $stderr`nLogs: $runDirectory"
    }
    $result = [ordered]@{
        app_dir = $app
        verified_at_utc = [datetime]::UtcNow.ToString("o")
        isolated_path = $start.EnvironmentVariables["PATH"]
        test_executable_sha256 = (Get-FileHash -LiteralPath $testSource -Algorithm SHA256).Hash.ToLowerInvariant()
        ffi_sha256 = (Get-FileHash -LiteralPath (Join-Path $app "fastcmd_ffi.dll") -Algorithm SHA256).Hash.ToLowerInvariant()
        media_plugin_test_archive = $archivePath
        media_plugin_test_archive_sha256 = $archiveHash
        plugin_seed_directory = $seedDirectory
        result = "passed"
        checks = @($(if ($seedDirectory) { 'all four plugins activated offline from installer seeds; video works immediately' }
            else { 'no plugin seeds; missing plugin error; verified local archive install' }),
            "managed plugin executable paths", "metadata", "first frame", "playback frames",
            "frame stepping", "filmstrip", "scrub proxy", "non-silent PCM audio decode", "plugin uninstall", "plugin repair")
    }
    $result | ConvertTo-Json -Depth 3 | Set-Content -LiteralPath (Join-Path $runDirectory "result.json") -Encoding utf8
    Write-Host "PASS packaged media: $app (isolated PATH and user data; logs: $runDirectory)"
}
finally {
    if ($process) { $process.Dispose() }
    if (Test-Path -LiteralPath $testCopy) { Remove-Item -LiteralPath $testCopy -Force }
}
