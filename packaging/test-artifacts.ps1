[CmdletBinding()]
param(
    [Parameter(Mandatory = $true)][string]$Unpacker,
    [Parameter(Mandatory = $true)][string]$TestExecutable,
    [string]$DistDir = '',
    [string]$MediaArchive = ''
)

$ErrorActionPreference = 'Stop'
$repo = (Resolve-Path -LiteralPath (Join-Path $PSScriptRoot '..')).Path
if (-not $DistDir) { $DistDir = Join-Path $repo 'dist' }
$dist = (Resolve-Path -LiteralPath $DistDir).Path
$unpackerPath = (Resolve-Path -LiteralPath $Unpacker).Path
$testPath = (Resolve-Path -LiteralPath $TestExecutable).Path
foreach ($file in @($unpackerPath, $testPath)) {
    if (-not (Test-Path -LiteralPath $file -PathType Leaf)) { throw "Expected an executable file: $file" }
}
if (-not (Test-Path -LiteralPath $dist -PathType Container)) { throw "Expected an artifact directory: $dist" }
. "$PSScriptRoot\media-runtime.ps1"
. "$PSScriptRoot\media-package-policy.ps1"
$mediaManifest = Get-MediaRuntimeManifest
if (-not $MediaArchive) { $MediaArchive = Join-Path $repo "resources\vendor\$($mediaManifest.archive)" }
$mediaArchivePath = (Resolve-Path -LiteralPath $MediaArchive).Path
$mediaArchiveHash = (Get-FileHash -LiteralPath $mediaArchivePath -Algorithm SHA256).Hash.ToLowerInvariant()
if ($mediaArchiveHash -ne $mediaManifest.sha256) { throw "Media plugin test archive checksum mismatch: $mediaArchivePath" }

function Invoke-ArtifactUnpacker {
    param([string]$Arguments, [string]$WorkingDirectory, [string]$LogPath)
    $process = [Diagnostics.Process]::new()
    try {
        $start = [Diagnostics.ProcessStartInfo]::new()
        $start.FileName = $unpackerPath
        $start.Arguments = $Arguments
        $start.WorkingDirectory = $WorkingDirectory
        $start.UseShellExecute = $false
        $start.CreateNoWindow = $true
        $start.RedirectStandardOutput = $true
        $start.RedirectStandardError = $true
        $process.StartInfo = $start
        if (-not $process.Start()) { throw "Could not start installer unpacker: $unpackerPath" }
        $stdoutTask = $process.StandardOutput.ReadToEndAsync()
        $stderrTask = $process.StandardError.ReadToEndAsync()
        $timedOut = -not $process.WaitForExit(300000)
        if ($timedOut) {
            $process.Kill()
            $process.WaitForExit()
        }
        $stdout = $stdoutTask.GetAwaiter().GetResult()
        $stderr = $stderrTask.GetAwaiter().GetResult()
        [IO.File]::WriteAllText($LogPath, "$stdout`n$stderr")
        if ($timedOut) { throw "Installer inspection/extraction timed out: $LogPath" }
        if ($process.ExitCode -ne 0) { throw "Installer unpacker failed (exit $($process.ExitCode)): $LogPath" }
        return $stdout
    }
    finally {
        $process.Dispose()
    }
}

$outputRoot = [IO.Path]::GetFullPath((Join-Path $repo 'build\artifact-media-verification'))
if (-not $outputRoot.StartsWith("$repo\", [StringComparison]::OrdinalIgnoreCase)) {
    throw "Artifact verification output must stay inside the workspace: $outputRoot"
}
# Reject redirected ancestors before creating any output. Each run only adds
# a fresh directory; it never deletes or reuses a prior extraction.
for ($ancestor = $outputRoot; $ancestor.Length -gt $repo.Length; $ancestor = Split-Path -Parent $ancestor) {
    if ((Test-Path -LiteralPath $ancestor) -and
        ((Get-Item -LiteralPath $ancestor -Force).Attributes -band [IO.FileAttributes]::ReparsePoint)) {
        throw "Refusing redirected artifact verification directory: $ancestor"
    }
}
New-Item -ItemType Directory -Path $outputRoot -Force | Out-Null
$runDirectory = Join-Path $outputRoot ([guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $runDirectory | Out-Null
$resultPath = Join-Path $runDirectory 'result.json'
$results = @(
    [ordered]@{ edition = 'Portable'; filename = 'FastCmd-windows-x64-Portable.zip' },
    [ordered]@{ edition = 'Clean'; filename = 'FastCmd-windows-x64-Clean-Setup.exe' },
    [ordered]@{ edition = 'Bundled'; filename = 'FastCmd-windows-x64-Setup.exe' }
)
$report = [ordered]@{
    result = 'running'
    started_at_utc = [datetime]::UtcNow.ToString('o')
    dist_dir = $dist
    verification_dir = $runDirectory
    unpacker = $unpackerPath
    unpacker_sha256 = (Get-FileHash -LiteralPath $unpackerPath -Algorithm SHA256).Hash.ToLowerInvariant()
    test_executable = $testPath
    test_executable_sha256 = (Get-FileHash -LiteralPath $testPath -Algorithm SHA256).Hash.ToLowerInvariant()
    media_plugin_test_archive = $mediaArchivePath
    media_plugin_test_archive_sha256 = $mediaArchiveHash
    artifacts = $results
}
$failure = $null
try {
    # Validate every final asset before extracting or executing anything from
    # the archives. Require the sidecar to name exactly the corresponding file.
    foreach ($item in $results) {
        $item.artifact = Join-Path $dist $item.filename
        $item.checksum_file = "$($item.artifact).sha256"
        $item.result = 'pending'
        try {
            $checksum = (Get-Content -LiteralPath $item.checksum_file -Raw).Trim()
            $pattern = '^([a-fA-F0-9]{64})  ' + [regex]::Escape($item.filename) + '$'
            if ($checksum -notmatch $pattern) { throw "Invalid artifact checksum sidecar: $($item.checksum_file)" }
            $expected = $Matches[1].ToLowerInvariant()
            $item.sha256 = (Get-FileHash -LiteralPath $item.artifact -Algorithm SHA256).Hash.ToLowerInvariant()
            if ($item.sha256 -ne $expected) { throw "Artifact checksum mismatch: $($item.artifact)" }
            $item.result = 'checksum_verified'
        }
        catch {
            $item.result = 'failed'
            $item.error = $_.Exception.Message
        }
    }
    if (@($results | Where-Object { $_.result -ne 'checksum_verified' }).Count -gt 0) {
        throw "Artifact checksum verification failed; nothing was extracted. Report: $resultPath"
    }

    foreach ($item in $results) {
        $seedDirectory = ''
        $item.extraction_dir = Join-Path $runDirectory $item.edition
        $item.unpack_log = Join-Path $runDirectory "$($item.edition)-unpack.log"
        $item.validation_log = Join-Path $runDirectory "$($item.edition)-media.log"
        New-Item -ItemType Directory -Path $item.extraction_dir | Out-Null
        try {
            Write-Host "Verifying final $($item.edition) artifact: $($item.artifact)"
            if ($item.edition -eq 'Portable') {
                $archive = [IO.Compression.ZipFile]::OpenRead($item.artifact)
                try {
                    Assert-NoBundledMediaEntries -Entries @($archive.Entries.FullName) -Context $item.artifact
                    $prefix = "$($item.extraction_dir)\"
                    foreach ($entry in $archive.Entries) {
                        if ([IO.Path]::IsPathRooted($entry.FullName) -or $entry.FullName.Contains(':')) {
                            throw "Invalid absolute or stream path in ZIP entry: $($entry.FullName)"
                        }
                        $target = [IO.Path]::GetFullPath((Join-Path $item.extraction_dir $entry.FullName))
                        if (-not $target.StartsWith($prefix, [StringComparison]::OrdinalIgnoreCase)) {
                            throw "ZIP entry escapes the extraction directory: $($entry.FullName)"
                        }
                    }
                    $entryCount = $archive.Entries.Count
                }
                finally {
                    $archive.Dispose()
                }
                [IO.Compression.ZipFile]::ExtractToDirectory($item.artifact, $item.extraction_dir)
                "Extracted $entryCount ZIP entries from $($item.artifact)" |
                    Set-Content -LiteralPath $item.unpack_log -Encoding utf8
                $item.app_dir = Join-Path $item.extraction_dir 'FastCmd'
            }
            else {
                # innounp reads the installer as data without running Setup or
                # writing the registry. Bundled seeds stay in this isolated run.
                $item.inventory_log = Join-Path $runDirectory "$($item.edition)-inventory.log"
                $listing = Invoke-ArtifactUnpacker -Arguments ('-s -b -a -h "{0}"' -f $item.artifact) `
                    -WorkingDirectory $item.extraction_dir -LogPath $item.inventory_log
                # Validate the complete inventory, including the per-user seeds.
                $listedEntries = @($listing -split "`r?`n" | Where-Object { $_.Trim().Length -gt 0 })
                if (-not ($listedEntries | Where-Object { $_.Trim() -ieq '{app}\FastCmd.exe' })) {
                    throw "Installer inventory did not contain the application executable: $($item.inventory_log)"
                }
                if ($item.edition -eq 'Bundled') {
                    Assert-BundledPluginSeedEntries -Entries $listedEntries -Context $item.artifact
                } else {
                    Assert-NoBundledMediaEntries -Entries $listedEntries -Context $item.artifact
                }
                $arguments = '-x -b -q -a "-c{{app}}" "-d{0}" "{1}" "{{app}}\*"' -f $item.extraction_dir, $item.artifact
                [void](Invoke-ArtifactUnpacker -Arguments $arguments -WorkingDirectory $item.extraction_dir -LogPath $item.unpack_log)
                $item.app_dir = $item.extraction_dir
                if ($item.edition -eq 'Bundled') {
                    $seedDirectory = Join-Path $runDirectory 'Bundled-seeds'
                    New-Item -ItemType Directory -Path $seedDirectory | Out-Null
                    $item.seed_unpack_log = Join-Path $runDirectory 'Bundled-seeds-unpack.log'
                    $arguments = '-x -b -q -a "-c{{code_PluginDataDirectory}}\plugins" "-d{0}" "{1}" "{{code_PluginDataDirectory}}\plugins\*"' -f $seedDirectory, $item.artifact
                    [void](Invoke-ArtifactUnpacker -Arguments $arguments -WorkingDirectory $seedDirectory -LogPath $item.seed_unpack_log)
                    Assert-BundledPluginSeeds -Directory $seedDirectory
                    $item.plugin_seed_directory = $seedDirectory
                }
            }

            foreach ($relative in @('FastCmd.exe', 'fastcmd_ffi.dll', 'Qt6Core.dll', 'edition.json')) {
                if (-not (Test-Path -LiteralPath (Join-Path $item.app_dir $relative) -PathType Leaf)) {
                    throw "Extracted $($item.edition) artifact is missing $relative"
                }
            }
            $edition = Get-Content -LiteralPath (Join-Path $item.app_dir 'edition.json') -Raw | ConvertFrom-Json
            if ($edition.edition -cne $item.edition) { throw "Expected edition $($item.edition), found $($edition.edition)" }
            & {
                Assert-NoBundledMedia -Directory $item.app_dir
                & "$PSScriptRoot\test-media.ps1" -AppDir $item.app_dir -TestExecutable $testPath -MediaArchive $mediaArchivePath -PluginSeedDirectory $seedDirectory
            } *> $item.validation_log
            $item.result = 'passed'
        }
        catch {
            $item.result = 'failed'
            $item.error = $_.Exception.Message
            $_ | Out-String | Add-Content -LiteralPath $item.validation_log -Encoding utf8
        }
    }
    if (@($results | Where-Object { $_.result -ne 'passed' }).Count -gt 0) {
        throw "One or more final artifacts failed media verification. Report: $resultPath"
    }
    $report.result = 'passed'
}
catch {
    $failure = $_
    $report.result = 'failed'
    $report.error = $_.Exception.Message
}
finally {
    $report.completed_at_utc = [datetime]::UtcNow.ToString('o')
    $json = $report | ConvertTo-Json -Depth 6
    [IO.File]::WriteAllText($resultPath, $json, [Text.UTF8Encoding]::new($false))
    Write-Output $json
}
if ($failure) { throw $failure }
