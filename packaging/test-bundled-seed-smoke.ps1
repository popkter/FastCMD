[CmdletBinding()]
param()

# Exercise the actual build block without rebuilding, downloading or invoking
# media binaries. The stub validates the isolated payload while it still exists.
$ErrorActionPreference = "Stop"
$projectRoot = (Resolve-Path (Join-Path $PSScriptRoot "..")).Path
$buildScript = Join-Path $PSScriptRoot "build.ps1"
$tokens = $null
$parseErrors = $null
$ast = [System.Management.Automation.Language.Parser]::ParseFile($buildScript, [ref]$tokens, [ref]$parseErrors)
if ($parseErrors.Count -gt 0) { throw "build.ps1 has syntax errors: $parseErrors" }
$blocks = @($ast.FindAll({
    param($node)
    $node -is [System.Management.Automation.Language.IfStatementAst] -and
        $node.Clauses[0].Item1.Extent.Text -eq '$editions -contains "Bundled"'
}, $true))
if ($blocks.Count -ne 1) { throw "Expected exactly one Bundled build block" }
$definitions = foreach ($name in @("Reset-Directory", "Write-Json", "Copy-Tree")) {
    $function = $ast.Find({
        param($node)
        $node -is [System.Management.Automation.Language.FunctionDefinitionAst] -and $node.Name -eq $name
    }, $true)
    if (-not $function) { throw "Missing build helper $name" }
    $function.Extent.Text
}
$fixtureRoot = Join-Path $projectRoot ("build\bundled-seed-smoke-test-" + [guid]::NewGuid().ToString("N"))
$utf8 = New-Object System.Text.UTF8Encoding($false)

function Assert-True([bool]$Condition, [string]$Message) {
    if (-not $Condition) { throw $Message }
}

try {
    New-Item -ItemType Directory -Path $fixtureRoot -Force | Out-Null
    $runner = Join-Path $fixtureRoot "runner.ps1"
    $stub = Join-Path $fixtureRoot "test-media.ps1"
    $header = @'
param([string]$Fixture, [switch]$SkipTests)
$ErrorActionPreference = "Stop"
$root = $Fixture
$build = Join-Path $root "build"
$stage = Join-Path $root "stage"
$seeds = Join-Path $root "seeds"
$qtBuild = Join-Path $root "qt-build"
$editions = @("Bundled")
$utf8 = New-Object System.Text.UTF8Encoding($false)
function Prepare-PluginSeeds {
    [IO.File]::WriteAllText((Join-Path $root "prepared"), "yes")
}
function Assert-BundledPluginBuildSeeds([string]$Directory) {
    if ($Directory -ne $seeds) { throw "Seed validation used the wrong directory" }
    if (-not (Test-Path -LiteralPath (Join-Path $root "prepared"))) { throw "Seed validation ran before preparation" }
    [IO.File]::WriteAllText((Join-Path $root "validated"), "yes")
}
'@
    [IO.File]::WriteAllText($runner, ($header, ($definitions -join "`n"), $blocks[0].Extent.Text -join "`n"), $utf8)
    [IO.File]::WriteAllText($stub, @'
param([string]$AppDir, [string]$TestExecutable, [string]$PluginSeedDirectory)
$fixture = Split-Path -Parent (Split-Path -Parent (Split-Path -Parent $AppDir))
if ((Split-Path -Leaf $AppDir) -ne "app") { throw "Wrong isolated app directory" }
if ((Split-Path -Leaf $PluginSeedDirectory) -ne "seed-root") { throw "Wrong isolated seed directory" }
if ($TestExecutable -ne (Join-Path $fixture "qt-build\controller_parity_test.exe")) { throw "Wrong controller test executable" }
if (-not (Test-Path -LiteralPath (Join-Path $fixture "validated"))) { throw "Media test ran before seed validation" }
if ((Get-Content -LiteralPath (Join-Path $AppDir "edition.json") -Raw | ConvertFrom-Json).edition -ne "Bundled") {
    throw "Temporary application must be Bundled"
}
if ((Get-Content -LiteralPath (Join-Path $AppDir "resources\app-marker.txt") -Raw) -ne "application") {
    throw "Stage was not copied into the temporary application"
}
$kinds = @(Get-ChildItem -LiteralPath $PluginSeedDirectory -Directory | Select-Object -ExpandProperty Name)
if (($kinds | Sort-Object) -join "," -ne "android,ffmpeg,powershell,python") { throw "Expected exactly four plugin seeds" }
foreach ($kind in @("python", "android", "powershell", "ffmpeg")) {
    $folder = if ($kind -eq "android") { "scrcpy" } else { $kind }
    $seed = Join-Path $PluginSeedDirectory "$kind\seed"
    if ((Get-Content -LiteralPath (Join-Path $seed "runtime\nested\marker.txt") -Raw) -ne $folder) {
        throw "Incorrect runtime mapping for $kind"
    }
    if ((Get-Content -LiteralPath (Join-Path $seed "package.json") -Raw | ConvertFrom-Json).version -ne "$kind-fixture") {
        throw "Incorrect package mapping for $kind"
    }
}
[IO.File]::WriteAllText((Join-Path $fixture "invoked"), "yes")
if (Test-Path -LiteralPath (Join-Path $fixture "fail-media")) { throw "expected media smoke failure" }
'@, $utf8)

    foreach ($scenario in @("success", "media-failure", "copy-failure", "skip-tests")) {
        $fixture = Join-Path $fixtureRoot $scenario
        $stage = Join-Path $fixture "stage"
        $seeds = Join-Path $fixture "seeds"
        New-Item -ItemType Directory -Path (Join-Path $stage "resources") -Force | Out-Null
        [IO.File]::WriteAllText((Join-Path $stage "resources\app-marker.txt"), "application", $utf8)
        [IO.File]::WriteAllText((Join-Path $stage "edition.json"), '{"edition":"Clean"}', $utf8)
        foreach ($kind in @("python", "android", "powershell", "ffmpeg")) {
            $folder = if ($kind -eq "android") { "scrcpy" } else { $kind }
            $runtime = Join-Path $seeds "$folder\nested"
            New-Item -ItemType Directory -Path $runtime -Force | Out-Null
            [IO.File]::WriteAllText((Join-Path $runtime "marker.txt"), $folder, $utf8)
            if ($scenario -ne "copy-failure" -or $kind -ne "ffmpeg") {
                [IO.File]::WriteAllText((Join-Path $seeds "$kind-package.json"), ('{"version":"' + $kind + '-fixture"}'), $utf8)
            }
        }
        if ($scenario -eq "media-failure") {
            [IO.File]::WriteAllText((Join-Path $fixture "fail-media"), "yes", $utf8)
        }
        $sourceFiles = @(Get-ChildItem -LiteralPath $stage, $seeds -File -Recurse | Sort-Object FullName)
        $before = @($sourceFiles | ForEach-Object { (Get-FileHash -LiteralPath $_.FullName).Hash }) -join ","
        $failure = $null
        try {
            & $runner -Fixture $fixture -SkipTests:($scenario -eq "skip-tests")
        }
        catch { $failure = $_ }
        Assert-True (-not (Test-Path -LiteralPath (Join-Path $fixture "build\bundled-seed-smoke"))) "$scenario left temporary payloads behind"
        Assert-True (Test-Path -LiteralPath (Join-Path $fixture "validated")) "$scenario did not prepare and validate seeds"
        $after = @($sourceFiles | ForEach-Object { (Get-FileHash -LiteralPath $_.FullName).Hash }) -join ","
        Assert-True ($before -eq $after) "$scenario changed the stage or original seed files"
        if ($scenario -in @("success", "skip-tests")) {
            Assert-True ($null -eq $failure) "$scenario failed: $failure"
        } else {
            Assert-True ($null -ne $failure) "$scenario did not propagate its failure"
        }
        if ($scenario -eq "media-failure") {
            Assert-True ($failure.Exception.Message -eq "expected media smoke failure") "Unexpected media failure: $failure"
        }
        $expectedInvocation = $scenario -in @("success", "media-failure")
        Assert-True ((Test-Path -LiteralPath (Join-Path $fixture "invoked")) -eq $expectedInvocation) "$scenario invoked the media test incorrectly"
        Write-Host "Bundled seed smoke harness passed: $scenario"
    }
}
finally {
    $absolute = [IO.Path]::GetFullPath($fixtureRoot)
    $expectedParent = [IO.Path]::GetFullPath((Join-Path $projectRoot "build"))
    if ((Split-Path -Parent $absolute) -ne $expectedParent -or
        (Split-Path -Leaf $absolute) -notlike "bundled-seed-smoke-test-*") {
        throw "Refusing to clean an unexpected harness directory: $absolute"
    }
    if (Test-Path -LiteralPath $absolute) {
        if ((Get-Item -LiteralPath $absolute -Force).Attributes -band [IO.FileAttributes]::ReparsePoint) {
            throw "Refusing to clean a redirected harness directory: $absolute"
        }
        Remove-Item -LiteralPath $absolute -Recurse -Force
    }
}
