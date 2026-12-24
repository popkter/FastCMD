[CmdletBinding()]
param(
    [ValidateSet("All", "Portable", "Clean", "Bundled")][string[]]$Edition = @("All"),
    [switch]$SkipTests,
    [switch]$SkipBuild,
    [switch]$SkipInstaller,
    [string]$VersionOverride = "",
    [string]$QtDir = ""
)

$ErrorActionPreference = "Stop"
. "$PSScriptRoot\runtime-download.ps1"
. "$PSScriptRoot\media-runtime.ps1"
. "$PSScriptRoot\media-package-policy.ps1"
Add-Type -AssemblyName System.IO.Compression.FileSystem

$root = (Resolve-Path (Join-Path $PSScriptRoot "..")).Path
$dist = Join-Path $root "dist"
$build = Join-Path $root "build"
$qtBuild = Join-Path $root "qt-shell\build"
$stage = Join-Path $dist "FastCmd-Stage"
$seeds = Join-Path $build "plugin-seeds"
$mediaRuntime = Join-Path $build "media-runtime"
$utf8 = New-Object System.Text.UTF8Encoding($false)
$editions = if ($Edition -contains "All") { @("Portable", "Clean", "Bundled") } else { @($Edition | Select-Object -Unique) }

function Invoke-Checked {
    param([string]$Command, [string[]]$Arguments)
    & $Command @Arguments
    if ($LASTEXITCODE -ne 0) { throw "$Command failed (exit $LASTEXITCODE)" }
}

function Reset-Directory([string]$Path) {
    $absolute = [IO.Path]::GetFullPath($Path)
    if (-not $absolute.StartsWith("$root\", [StringComparison]::OrdinalIgnoreCase)) {
        throw "Refusing to reset a directory outside the project: $absolute"
    }
    if (Test-Path -LiteralPath $absolute) {
        $item = Get-Item -LiteralPath $absolute -Force
        if ($item.Attributes -band [IO.FileAttributes]::ReparsePoint) {
            throw "Refusing to reset a redirected directory: $absolute"
        }
        Remove-Item -LiteralPath $absolute -Recurse -Force
    }
    New-Item -ItemType Directory -Path $absolute -Force | Out-Null
}

function Write-Json([string]$Path, $Value) {
    [IO.File]::WriteAllText($Path, ($Value | ConvertTo-Json -Depth 5 -Compress), $utf8)
}

function Write-Checksum([string]$Path) {
    $hash = (Get-FileHash -LiteralPath $Path -Algorithm SHA256).Hash.ToLowerInvariant()
    $filename = Split-Path -Leaf $Path
    [IO.File]::WriteAllText("$Path.sha256", "$hash  $filename`n", $utf8)
    Write-Host "Created $Path and checksum"
}

function Resolve-QtSdk {
    $candidates = @($QtDir, $env:QTDIR, $env:Qt6_DIR, $env:QT_ROOT_DIR)
    $cache = Join-Path $qtBuild "CMakeCache.txt"
    if (Test-Path -LiteralPath $cache) {
        foreach ($line in Get-Content -LiteralPath $cache) {
            if ($line -match '^(Qt6_DIR|CMAKE_PREFIX_PATH):[^=]+=(.*)$') {
                $candidates += $Matches[2] -split ';'
            }
        }
    }
    foreach ($candidate in $candidates) {
        if (-not $candidate) { continue }
        $prefix = $candidate -replace '[\\/]lib[\\/]cmake[\\/]Qt6[\\/]?$', ''
        if (Test-Path -LiteralPath (Join-Path $prefix "bin\windeployqt.exe") -PathType Leaf) {
            return (Resolve-Path -LiteralPath $prefix).Path
        }
    }
    throw "Qt 6 SDK not found. Set -QtDir, QTDIR, or QT_ROOT_DIR to its installation prefix."
}

function Find-InnoCompiler {
    $command = Get-Command ISCC.exe -ErrorAction SilentlyContinue
    if ($command) { return $command.Source }
    foreach ($directory in @("$env:LOCALAPPDATA\Programs", ${env:ProgramFiles(x86)}, $env:ProgramFiles)) {
        if (-not $directory) { continue }
        $candidate = Join-Path $directory "Inno Setup 6\ISCC.exe"
        if (Test-Path -LiteralPath $candidate -PathType Leaf) { return $candidate }
    }
    throw "Inno Setup 6 (ISCC.exe) was not found."
}

function Deploy-CompilerRuntime {
    # windeployqt may deploy the VC redistributable installer instead of the
    # DLLs. App-local CRT files also let the portable edition run without setup.
    $redist = $env:VCToolsRedistDir
    if (-not $redist) {
        $vswhere = Join-Path ${env:ProgramFiles(x86)} "Microsoft Visual Studio\Installer\vswhere.exe"
        if (Test-Path -LiteralPath $vswhere) {
            $vs = & $vswhere -latest -prerelease -products '*' -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath
            if ($vs) {
                $redist = Get-ChildItem -LiteralPath (Join-Path $vs "VC\Redist\MSVC") -Directory |
                    Where-Object { $_.Name -match '^\d+\.\d+\.\d+$' } |
                    Sort-Object { [version]$_.Name } -Descending |
                    Select-Object -First 1 -ExpandProperty FullName
            }
        }
    }
    if ($redist) {
        $crt = Get-ChildItem -LiteralPath (Join-Path $redist "x64") -Directory -Filter "Microsoft.VC*.CRT" |
            Select-Object -First 1
        if ($crt) {
            Get-ChildItem -LiteralPath $crt.FullName -File -Filter "*.dll" |
                Copy-Item -Destination $stage -Force
        }
    }
    foreach ($file in @("msvcp140.dll", "vcruntime140.dll", "vcruntime140_1.dll")) {
        if (-not (Test-Path -LiteralPath (Join-Path $stage $file) -PathType Leaf)) {
            throw "Missing app-local MSVC runtime $file. Use an x64 Visual Studio developer shell."
        }
    }
}

function Copy-Tree([string]$Source, [string]$Destination, [string[]]$Exclude = @()) {
    # Robocopy uses exit codes 0-7 for successful copies, including differences.
    & robocopy.exe $Source $Destination /E /R:2 /W:1 /NFL /NDL /NJH /NJS /NP @Exclude
    if ($LASTEXITCODE -ge 8) { throw "Copy failed: $Source (exit $LASTEXITCODE)" }
}

function Expand-PluginSeed {
    param(
        [string]$Kind, [string]$Folder, [string]$Archive, [string]$Inner,
        [string]$Version, [string]$Url, [string]$Digest, [string]$Manifest,
        [string[]]$RequiredFiles, [string]$License = "", [string]$LicenseFile = "LICENSE.txt"
    )
    Get-VerifiedRuntime -Uri $Url -Destination $Archive -Sha256 $Digest
    $unpacked = Join-Path $seeds "unpacked"
    Reset-Directory $unpacked
    [IO.Compression.ZipFile]::ExtractToDirectory($Archive, $unpacked)
    $source = if ($Inner) { Join-Path $unpacked $Inner } else { $unpacked }
    $destination = Join-Path $seeds $Folder
    foreach ($file in $RequiredFiles) {
        if (-not (Test-Path -LiteralPath (Join-Path $source $file) -PathType Leaf)) {
            throw "Missing required $Kind runtime file: $file"
        }
    }
    Move-Item -LiteralPath $source -Destination $destination
    Copy-Item -LiteralPath $Manifest -Destination (Join-Path $destination "manifest.json") -Force
    if ($License) {
        Copy-Item -LiteralPath $License -Destination (Join-Path $destination $LicenseFile) -Force
    } elseif (-not (Test-Path -LiteralPath (Join-Path $destination $LicenseFile) -PathType Leaf)) {
        throw "Missing $Kind runtime $LicenseFile"
    }
    # Seed flattens PluginPackage and accepts replace_managed alongside it.
    Write-Json (Join-Path $seeds "$Kind-package.json") @{
        version = $Version; url = $Url; digest = $Digest.ToLowerInvariant()
        algorithm = "sha256"; inner = $Inner; replace_managed = $true
    }
    if (Test-Path -LiteralPath $unpacked) { Remove-Item -LiteralPath $unpacked -Recurse -Force }
}

function Prepare-PluginSeeds {
    Reset-Directory $seeds
    $vendor = Join-Path $root "resources\vendor"
    $pythonPath = Join-Path $vendor "python\python-runtime.json"
    $androidPath = Join-Path $vendor "scrcpy-manifest.json"
    $powershellPath = Join-Path $vendor "powershell-plugin.json"
    $ffmpegPath = Join-Path $vendor "ffmpeg-runtime.json"
    $python = Get-Content -LiteralPath $pythonPath -Raw | ConvertFrom-Json
    $android = Get-Content -LiteralPath $androidPath -Raw | ConvertFrom-Json
    $powershell = Get-Content -LiteralPath $powershellPath -Raw | ConvertFrom-Json
    $ffmpeg = Get-Content -LiteralPath $ffmpegPath -Raw | ConvertFrom-Json
    $psPackage = $powershell.packages.x64

    Expand-PluginSeed -Kind python -Folder python -Archive (Join-Path $vendor "python\$($python.file)") `
        -Inner "tools" -Version $python.version -Url $python.url -Digest $python.sha256 `
        -Manifest $pythonPath -RequiredFiles @("python.exe") -License (Join-Path $vendor "python\PYTHON-LICENSE.txt")
    Expand-PluginSeed -Kind android -Folder scrcpy -Archive (Join-Path $vendor $android.archive) `
        -Inner "scrcpy-win64-v$($android.version)" -Version $android.version -Url $android.url -Digest $android.sha256 `
        -Manifest $androidPath -RequiredFiles @("adb.exe", "scrcpy.exe", "scrcpy-server", "SDL3.dll") `
        -License (Join-Path $vendor "scrcpy-LICENSE.txt")
    Expand-PluginSeed -Kind powershell -Folder powershell -Archive (Join-Path $vendor "PowerShell-$($powershell.version)-win-x64.zip") `
        -Inner "" -Version $powershell.version -Url $psPackage.url -Digest $psPackage.sha256 `
        -Manifest $powershellPath -RequiredFiles @("pwsh.exe")
    Expand-PluginSeed -Kind ffmpeg -Folder ffmpeg -Archive (Join-Path $vendor $ffmpeg.archive) `
        -Inner $ffmpeg.inner -Version $ffmpeg.version -Url $ffmpeg.url -Digest $ffmpeg.sha256 `
        -Manifest $ffmpegPath -RequiredFiles @("bin\ffmpeg.exe", "bin\ffprobe.exe", "LICENSE", "README.txt") `
        -LicenseFile "LICENSE"
}

Push-Location $root
try {
    $workspace = [regex]::Match((Get-Content Cargo.toml -Raw), '(?ms)^\[workspace\.package\]\s*\r?\n(.*?)(?=^\[|\z)')
    $baseVersion = [regex]::Match($workspace.Groups[1].Value, '(?m)^version\s*=\s*"([^"]+)"').Groups[1].Value
    $version = if ($VersionOverride) { $VersionOverride } else { $baseVersion }
    $semver = '(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)\.(0|[1-9][0-9]*)(?:-(?:0|[1-9][0-9]*|[0-9]*[A-Za-z-][0-9A-Za-z-]*)(?:\.(?:0|[1-9][0-9]*|[0-9]*[A-Za-z-][0-9A-Za-z-]*))*)?(?:\+[0-9A-Za-z-]+(?:\.[0-9A-Za-z-]+)*)?'
    if ($version -notmatch "^(?:(?<date>[0-9]{4}-[0-9]{2}-[0-9]{2})_)?(?<semver>$semver)$") {
        throw "Invalid build version: $version"
    }
    if ($Matches.semver -cne $baseVersion) {
        throw "Installer version must match Cargo.toml ($baseVersion). Only a date prefix is allowed."
    }
    $versionCore = $Matches.semver -split '[-+]', 2
    if ($Matches.date) {
        [void][datetime]::ParseExact($Matches.date, 'yyyy-MM-dd', [Globalization.CultureInfo]::InvariantCulture)
    }
    $parts = $versionCore[0] -split '\.'
    foreach ($part in $parts) {
        if ([decimal]$part -gt 65535) { throw "Inno version component exceeds 65535: $part" }
    }
    $versionInfoVersion = ($parts + "0") -join "."
    $resolvedQtDir = Resolve-QtSdk
    $env:PATH = "$(Join-Path $resolvedQtDir 'bin');$env:PATH"
    Write-Host "Building $version ($versionInfoVersion), Qt SDK $resolvedQtDir"

    if (-not $SkipTests) {
        # This flattened runtime is only a test fixture. Bundled prepares a
        # separate complete managed plugin seed from the verified archive.
        Install-MediaRuntime -Destination $mediaRuntime
        $env:PATH = "$mediaRuntime;$env:PATH"
        Invoke-Checked cargo @("fmt", "--all", "--", "--check")
        Invoke-Checked cargo @("clippy", "--workspace", "--all-targets", "--", "-D", "warnings")
        Invoke-Checked cargo @("test", "--workspace")
    }
    if (-not $SkipBuild) {
        Invoke-Checked cargo @("build", "--release", "--locked", "-p", "fastcmd-ffi")
        if (-not (Test-Path -LiteralPath (Join-Path $qtBuild "CMakeCache.txt"))) {
            Invoke-Checked cmake @("-S", "qt-shell", "-B", "qt-shell/build", "-G", "Ninja", "-DCMAKE_BUILD_TYPE=Release", "-DCMAKE_PREFIX_PATH=$resolvedQtDir")
        }
        Invoke-Checked cmake @("--build", "qt-shell/build", "--target", "fastcmd")
        if (-not $SkipTests -and (Test-Path -LiteralPath (Join-Path $qtBuild "CTestTestfile.cmake"))) {
            Invoke-Checked cmake @("--build", "qt-shell/build")
        }
    }
    if (-not $SkipTests -and (Test-Path -LiteralPath (Join-Path $qtBuild "CTestTestfile.cmake"))) {
        Invoke-Checked ctest @("--test-dir", "qt-shell/build", "--output-on-failure")
    }

    Reset-Directory $stage
    $exe = Join-Path $stage "FastCmd.exe"
    Copy-Item -LiteralPath (Join-Path $qtBuild "fastcmd.exe") -Destination $exe
    Copy-Item -LiteralPath (Join-Path $root "target\release\fastcmd_ffi.dll") -Destination $stage
    Copy-Item -LiteralPath (Join-Path $root "LICENSE"), (Join-Path $root "THIRD_PARTY_NOTICES.md") -Destination $stage
    Invoke-Checked (Join-Path $resolvedQtDir "bin\windeployqt.exe") @(
        "--release", "--qmldir", (Join-Path $root "qt-shell\qml"), "--no-translations", "--compiler-runtime", $exe
    )
    Deploy-CompilerRuntime
    Copy-Tree (Join-Path $root "qt-shell\qml") (Join-Path $stage "qt-shell\qml")
    Copy-Tree (Join-Path $root "resources") (Join-Path $stage "resources") @(
        "/XD", "ffmpeg", "ffmpeg-*",
        "/XF", "*.zip", "*.7z", "*.nupkg", "*.tgz", "*.tar", "*.tar.*", "ffmpeg*.exe", "ffprobe*.exe", "ffplay*.exe"
    )
    Assert-NoBundledMedia -Directory $stage
    if (-not $SkipTests) {
        & "$PSScriptRoot\test-media.ps1" -AppDir $stage -TestExecutable (Join-Path $qtBuild "controller_parity_test.exe")
    }

    if ($editions -contains "Portable") {
        $portable = Join-Path $dist "FastCmd-Portable\FastCmd"
        Reset-Directory $portable
        Copy-Tree $stage $portable
        Write-Json (Join-Path $portable "edition.json") @{ edition = "Portable" }
        Assert-NoBundledMedia -Directory $portable
        if (-not $SkipTests) {
            & "$PSScriptRoot\test-media.ps1" -AppDir $portable -TestExecutable (Join-Path $qtBuild "controller_parity_test.exe")
        }
        $zip = Join-Path $dist "FastCmd-windows-x64-Portable.zip"
        foreach ($file in @($zip, "$zip.sha256")) {
            if (Test-Path -LiteralPath $file) { Remove-Item -LiteralPath $file -Force }
        }
        [IO.Compression.ZipFile]::CreateFromDirectory($portable, $zip, [IO.Compression.CompressionLevel]::Optimal, $true)
        Write-Checksum $zip
    }
    if ($editions -contains "Bundled") {
        Prepare-PluginSeeds
        Assert-BundledPluginBuildSeeds -Directory $seeds
        if (-not $SkipTests) {
            $bundledSmoke = Join-Path $build "bundled-seed-smoke"
            Reset-Directory $bundledSmoke
            try {
                $bundledApp = Join-Path $bundledSmoke "app"
                $seedRoot = Join-Path $bundledSmoke "seed-root"
                Copy-Tree $stage $bundledApp
                Write-Json (Join-Path $bundledApp "edition.json") @{ edition = "Bundled" }
                foreach ($kind in @("python", "android", "powershell", "ffmpeg")) {
                    $folder = if ($kind -eq "android") { "scrcpy" } else { $kind }
                    $seed = Join-Path $seedRoot "$kind\seed"
                    Copy-Tree (Join-Path $seeds $folder) (Join-Path $seed "runtime")
                    Copy-Item -LiteralPath (Join-Path $seeds "$kind-package.json") -Destination (Join-Path $seed "package.json")
                }
                & "$PSScriptRoot\test-media.ps1" -AppDir $bundledApp `
                    -TestExecutable (Join-Path $qtBuild "controller_parity_test.exe") -PluginSeedDirectory $seedRoot
            }
            finally {
                # Reset validates the workspace boundary and rejects redirected paths.
                Reset-Directory $bundledSmoke
                Remove-Item -LiteralPath $bundledSmoke -Force
            }
        }
    }
    if (-not $SkipInstaller) {
        New-Item -ItemType Directory -Path $build -Force | Out-Null
        foreach ($selected in $editions) {
            if ($selected -eq "Portable") { continue }
            $compiler = Find-InnoCompiler
            $output = if ($selected -eq "Clean") { "FastCmd-windows-x64-Clean-Setup" } else { "FastCmd-windows-x64-Setup" }
            Write-Json (Join-Path $build "edition-$selected.json") @{ edition = $selected }
            Invoke-Checked $compiler @("/DEdition=$selected", "/DOutputName=$output", "/DMyAppVersion=$version",
                "/DMyAppVersionInfoVersion=$versionInfoVersion", (Join-Path $PSScriptRoot "fastcmd.iss"))
            Write-Checksum (Join-Path $dist "$output.exe")
        }
    }
}
finally {
    Pop-Location
}
