. "$PSScriptRoot\runtime-download.ps1"
Add-Type -AssemblyName System.IO.Compression.FileSystem

function Get-MediaRuntimeManifest {
    Get-Content -LiteralPath (Join-Path $PSScriptRoot '..\resources\vendor\ffmpeg-runtime.json') -Raw |
        ConvertFrom-Json
}

function Test-MediaRuntime {
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][string]$Directory)

    $manifest = Get-MediaRuntimeManifest
    foreach ($file in $manifest.files) {
        $path = Join-Path $Directory $file.target
        if (-not (Test-Path -LiteralPath $path -PathType Leaf)) {
            throw "Missing required media runtime file: $path"
        }
        if ((Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash -ne $file.sha256) {
            throw "Media runtime file checksum mismatch: $path"
        }
    }
    $installedManifest = Join-Path $Directory 'manifest.json'
    $sourceManifest = Join-Path $PSScriptRoot '..\resources\vendor\ffmpeg-runtime.json'
    if (-not (Test-Path -LiteralPath $installedManifest -PathType Leaf) -or
        (Get-FileHash -LiteralPath $installedManifest).Hash -ne (Get-FileHash -LiteralPath $sourceManifest).Hash) {
        throw "Media runtime manifest is missing or does not match the pinned build: $Directory"
    }

    # The pinned essentials build statically links its codec libraries. Verify it
    # starts with only Windows on PATH, without development-machine FFmpeg DLLs.
    $previousPath = $env:PATH
    try {
        $env:PATH = "$env:SystemRoot\System32;$env:SystemRoot"
        foreach ($name in @('ffmpeg', 'ffprobe')) {
            $executable = Join-Path $Directory "$name.exe"
            $version = (& $executable -version 2>&1) -join "`n"
            if ($LASTEXITCODE -ne 0 -or -not $version.StartsWith("$name version $($manifest.build) ")) {
                throw "Unexpected $name runtime version or missing runtime dependency: $version"
            }
            if ($version -notmatch '--enable-static' -or $version -notmatch '--enable-libx264') {
                throw "$name must use the pinned static build with libx264 support"
            }
        }
        $ffmpeg = Join-Path $Directory 'ffmpeg.exe'
        $encoders = (& $ffmpeg -hide_banner -encoders 2>&1) -join "`n"
        if ($LASTEXITCODE -ne 0) { throw 'Unable to inspect FFmpeg encoders' }
        foreach ($codec in @('libx264', 'aac', 'rawvideo', 'mjpeg', 'png', 'pcm_s16le')) {
            if ($encoders -notmatch "(?m)^\s*[A-Z.]{6}\s+$codec\s") {
                throw "Required FFmpeg encoder is missing: $codec"
            }
        }
        $decoders = (& $ffmpeg -hide_banner -decoders 2>&1) -join "`n"
        if ($LASTEXITCODE -ne 0) { throw 'Unable to inspect FFmpeg decoders' }
        foreach ($codec in @('h264', 'hevc', 'vp9', 'aac', 'mp3float', 'pcm_s16le')) {
            if ($decoders -notmatch "(?m)^\s*[A-Z.]{6}\s+$codec\s") {
                throw "Required FFmpeg decoder is missing: $codec"
            }
        }
    }
    finally {
        $env:PATH = $previousPath
    }
    Write-Host "Verified pinned FFmpeg $($manifest.version) runtime: $Directory"
}

function Install-MediaRuntime {
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][string]$Destination)

    $projectRoot = [IO.Path]::GetFullPath((Join-Path $PSScriptRoot '..'))
    $destinationPath = [IO.Path]::GetFullPath($Destination)
    if (-not $destinationPath.StartsWith("$projectRoot\", [StringComparison]::OrdinalIgnoreCase)) {
        throw "Media runtime preparation must stay inside the project: $destinationPath"
    }
    $manifestPath = Join-Path $projectRoot 'resources\vendor\ffmpeg-runtime.json'
    $manifest = Get-MediaRuntimeManifest
    $archivePath = Join-Path $projectRoot "resources\vendor\$($manifest.archive)"
    Get-VerifiedRuntime -Uri $manifest.url -Destination $archivePath -Sha256 $manifest.sha256

    New-Item -ItemType Directory -Path $destinationPath -Force | Out-Null
    $archive = [IO.Compression.ZipFile]::OpenRead($archivePath)
    try {
        # Extract only explicit manifest entries. No archive path can choose an
        # output path or introduce DLLs beside the pinned static executables.
        foreach ($file in $manifest.files) {
            if ($file.target -notmatch '^[A-Za-z0-9._-]+$') { throw "Invalid media filename: $($file.target)" }
            $entry = $archive.GetEntry("$($manifest.inner)/$($file.source)")
            if (-not $entry -or $entry.Length -eq 0) { throw "Missing media archive entry: $($file.source)" }
            $target = Join-Path $destinationPath $file.target
            if ((Test-Path -LiteralPath $target -PathType Leaf) -and
                (Get-FileHash -LiteralPath $target -Algorithm SHA256).Hash -eq $file.sha256) { continue }
            [IO.Compression.ZipFileExtensions]::ExtractToFile($entry, $target, $true)
        }
        Copy-Item -LiteralPath $manifestPath -Destination (Join-Path $destinationPath 'manifest.json') -Force
    }
    finally {
        $archive.Dispose()
    }
    Test-MediaRuntime -Directory $destinationPath
}
