function Assert-NoBundledMediaEntries {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][AllowEmptyCollection()][string[]]$Entries,
        [Parameter(Mandatory = $true)][string]$Context,
        [switch]$AllowFfmpegSeed
    )

    foreach ($entry in $Entries) {
        $path = $entry.Replace('\', '/').Trim()
        if (-not $AllowFfmpegSeed -and $path -match '(?i)(?:^|/)(?:plugins/[^/]+/seed|plugin-seeds)(?:/|$)') {
            throw "Managed plugin seeds are only allowed in Bundled: $entry in $Context"
        }
        $binary = $path -match '(?i)(?:^|/)ff(?:mpeg|probe|play)[^/]*\.exe$'
        $archive = $path -match '(?i)(?:^|/)[^/]*ff(?:mpeg|probe)[^/]*\.(?:zip|7z|nupkg|tgz|tar(?:\.(?:gz|xz|bz2|zst))?)$'
        $privateRuntime = $path -match '(?i)(?:^|/)(?:resources|runtime)/ffmpeg(?:/|$)'
        $seed = $path -match '(?i)(?:^|/)(?:plugins|plugin-seeds)/ffmpeg(?:/|$|-package\.json$)'
        $allowedSeed = $AllowFfmpegSeed -and (
            $path -match '(?i)(?:^|/)plugins/ffmpeg/seed/(?:runtime(?:/|$)|package\.json$)' -or
            $path -match '(?i)(?:^|/)plugins/ffmpeg(?:/seed)?/?$' -or
            $path -match '(?i)(?:^|/)plugin-seeds/ffmpeg(?:/|$|-package\.json$)'
        )
        if ($archive -or $privateRuntime -or (($binary -or $seed) -and -not $allowedSeed)) {
            throw "Forbidden FFmpeg payload outside an allowed managed seed in ${Context}: $entry"
        }
    }
}

function Get-BundledPluginRequiredFiles {
    [ordered]@{
        python = @('python.exe', 'LICENSE.txt')
        android = @('adb.exe', 'scrcpy.exe', 'scrcpy-server', 'SDL3.dll', 'LICENSE.txt')
        powershell = @('pwsh.exe', 'LICENSE.txt')
        ffmpeg = @('bin/ffmpeg.exe', 'bin/ffprobe.exe', 'bin/ffplay.exe', 'LICENSE', 'README.txt',
            'doc/ffmpeg.html', 'doc/ffprobe.html', 'presets/libvpx-720p.ffpreset', 'manifest.json')
    }
}

function Assert-BundledPluginSeedEntries {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string[]]$Entries,
        [Parameter(Mandatory = $true)][string]$Context
    )

    $normalized = @($Entries | ForEach-Object { $_.Replace('\', '/').Trim() } | Where-Object { $_ })
    if ($normalized.Count -eq 0) { throw "Empty Bundled installer inventory: $Context" }
    Assert-NoBundledMediaEntries -Entries $normalized -Context $Context -AllowFfmpegSeed
    $required = Get-BundledPluginRequiredFiles
    foreach ($kind in $required.Keys) {
        $files = @('package.json') + @($required[$kind] | ForEach-Object { "runtime/$_" })
        foreach ($file in $files) {
            $pattern = '(?i)(?:^|/)plugins/' + [regex]::Escape($kind) + '/seed/' + [regex]::Escape($file) + '$'
            if (-not ($normalized -match $pattern)) { throw "Missing $kind seed file in ${Context}: $file" }
        }
    }
}

function Assert-PluginSeedFiles {
    param([string]$Kind, [string]$RuntimeDirectory, [string]$PackagePath)

    $required = Get-BundledPluginRequiredFiles
    foreach ($file in $required[$Kind]) {
        if (-not (Test-Path -LiteralPath (Join-Path $RuntimeDirectory $file) -PathType Leaf)) {
            throw "Incomplete $Kind plugin seed: $file is missing from $RuntimeDirectory"
        }
    }
    $package = Get-Content -LiteralPath $PackagePath -Raw | ConvertFrom-Json
    foreach ($field in @('version', 'url', 'digest', 'algorithm', 'inner', 'replace_managed')) {
        if ($null -eq $package.PSObject.Properties[$field]) { throw "Missing $field in plugin seed package: $PackagePath" }
    }
    if (-not $package.version -or $package.url -notmatch '^https://' -or
        $package.digest -notmatch '^[a-fA-F0-9]{64}$' -or $package.algorithm -ne 'sha256' -or
        $package.replace_managed -ne $true) { throw "Invalid plugin seed package: $PackagePath" }
    if ($Kind -eq 'ffmpeg') {
        $manifestPath = Join-Path $PSScriptRoot '..\resources\vendor\ffmpeg-runtime.json'
        $manifest = Get-Content -LiteralPath $manifestPath -Raw | ConvertFrom-Json
        if ($package.version -ne $manifest.version -or $package.url -ne $manifest.url -or
            $package.digest -ne $manifest.sha256 -or $package.inner -ne $manifest.inner) {
            throw "FFmpeg seed package does not match the pinned runtime: $PackagePath"
        }
        foreach ($file in $manifest.files) {
            $path = Join-Path $RuntimeDirectory $file.source
            if ((Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash -ne $file.sha256) {
                throw "FFmpeg seed component checksum mismatch: $path"
            }
        }
        if ((Get-FileHash -LiteralPath (Join-Path $RuntimeDirectory 'manifest.json')).Hash -ne
            (Get-FileHash -LiteralPath $manifestPath).Hash) {
            throw "FFmpeg seed manifest mismatch: $RuntimeDirectory"
        }
    }
}

function Assert-BundledPluginSeeds {
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][string]$Directory)

    $plugins = (Resolve-Path -LiteralPath $Directory).Path.TrimEnd('\', '/')
    $entries = @(Get-ChildItem -LiteralPath $plugins -Recurse -Force |
        ForEach-Object { 'plugins/' + $_.FullName.Substring($plugins.Length + 1).Replace('\', '/') })
    Assert-BundledPluginSeedEntries -Entries $entries -Context $plugins
    foreach ($kind in (Get-BundledPluginRequiredFiles).Keys) {
        $seed = Join-Path $plugins "$kind\seed"
        Assert-PluginSeedFiles -Kind $kind -RuntimeDirectory (Join-Path $seed 'runtime') -PackagePath (Join-Path $seed 'package.json')
    }
    Write-Host "Verified all four Bundled plugin seeds: $plugins"
}

function Assert-BundledPluginBuildSeeds {
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][string]$Directory)

    $seeds = (Resolve-Path -LiteralPath $Directory).Path.TrimEnd('\', '/')
    $entries = @(Get-ChildItem -LiteralPath $seeds -Recurse -Force |
        ForEach-Object { 'plugin-seeds/' + $_.FullName.Substring($seeds.Length + 1).Replace('\', '/') })
    Assert-NoBundledMediaEntries -Entries $entries -Context $seeds -AllowFfmpegSeed
    foreach ($kind in (Get-BundledPluginRequiredFiles).Keys) {
        $folder = if ($kind -eq 'android') { 'scrcpy' } else { $kind }
        Assert-PluginSeedFiles -Kind $kind -RuntimeDirectory (Join-Path $seeds $folder) -PackagePath (Join-Path $seeds "$kind-package.json")
    }
    Write-Host "Verified all four Bundled build seeds: $seeds"
}

function Assert-NoBundledMedia {
    [CmdletBinding()]
    param([Parameter(Mandatory = $true)][string]$Directory)

    $directoryPath = (Resolve-Path -LiteralPath $Directory).Path.TrimEnd('\', '/')
    $containerName = Split-Path -Leaf $directoryPath
    $entries = @(Get-ChildItem -LiteralPath $directoryPath -Recurse -Force |
        ForEach-Object { "$containerName/$($_.FullName.Substring($directoryPath.Length + 1))" })
    Assert-NoBundledMediaEntries -Entries $entries -Context $directoryPath
    Write-Host "Verified release contains no FFmpeg binaries, archives, or seeds: $directoryPath"
}
