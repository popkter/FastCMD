$OutputEncoding = [System.Text.UTF8Encoding]::new($false)
[Console]::OutputEncoding = [System.Text.Encoding]::UTF8
& "$env:SystemRoot\System32\chcp.com" 65001 > $null

$global:FastCmdOriginalPrompt = ${function:prompt}
$global:FastCmdReportedDirectory = $null
function global:prompt {
    $promptText = & $global:FastCmdOriginalPrompt
    $directory = $ExecutionContext.SessionState.Path.CurrentFileSystemLocation.ProviderPath
    if ($directory -and $directory -cne $global:FastCmdReportedDirectory) {
        $path = [Uri]::EscapeDataString($directory.Replace('\', '/')).Replace('%2F', '/').Replace('%3A', ':')
        $prefix = if ($path.StartsWith('//')) { 'file:' } else { 'file:///' }
        [Console]::Write("`e]7;${prefix}$path`a")
        $global:FastCmdReportedDirectory = $directory
    }
    $promptText
}

function Get-FastCmdEnvironment {
    param([string]$Name)
    $value = [Environment]::GetEnvironmentVariable("FASTCMD_$Name")
    if (-not $value) { $value = [Environment]::GetEnvironmentVariable("POPTOOLS_$Name") }
    return $value
}

function global:python {
    $executable = Get-FastCmdEnvironment 'PYTHON'
    if (-not $executable) { Write-Error '请在设置的插件管理中安装 Python。'; return }
    & $executable @args
}

function global:pip {
    $executable = Get-FastCmdEnvironment 'PIP'
    if (-not $executable) { Write-Error '请在设置的插件管理中安装 Python。'; return }
    & $executable -m pip @args
}

function global:adb {
    $executable = Get-FastCmdEnvironment 'ADB'
    if (-not $executable -or -not (Test-Path -LiteralPath $executable)) {
        Write-Error '请在设置的插件管理中安装 Android 工具（ADB + scrcpy）。'; return
    }
    & $executable @args
}

Import-Module PSReadLine

function ConvertTo-FastCmdAnsiColor {
    param([string]$Color)

    if ($Color -notmatch '^#(?<Red>[0-9A-Fa-f]{2})(?<Green>[0-9A-Fa-f]{2})(?<Blue>[0-9A-Fa-f]{2})$') {
        return $null
    }

    $red = [Convert]::ToInt32($Matches.Red, 16)
    $green = [Convert]::ToInt32($Matches.Green, 16)
    $blue = [Convert]::ToInt32($Matches.Blue, 16)
    return "$([char]27)[38;2;$red;$green;$blue`m"
}

$fastCmdColorSources = @{
    Default          = 'PS_COLOR_DEFAULT'
    Command          = 'PS_COLOR_COMMAND'
    Parameter        = 'PS_COLOR_WARNING'
    Keyword          = 'PS_COLOR_WARNING'
    String           = 'PS_COLOR_STRING'
    Variable         = 'PS_COLOR_SEMANTIC'
    Type             = 'PS_COLOR_SEMANTIC'
    Member           = 'PS_COLOR_SEMANTIC'
    Operator         = 'PS_COLOR_OPERATOR'
    Number           = 'PS_COLOR_OPERATOR'
    Error            = 'PS_COLOR_ERROR'
    Comment          = 'PS_COLOR_MUTED'
    InlinePrediction = 'PS_COLOR_MUTED'
    ListPrediction   = 'PS_COLOR_COMMAND'
    Emphasis         = 'PS_COLOR_COMMAND'
}
$fastCmdColors = @{
    # The native terminal maps this background marker to the current theme
    # when painting, including rows already displayed by a running shell.
    ListPredictionSelected = "$([char]27)[48;2;48;68;95m"
}
foreach ($entry in $fastCmdColorSources.GetEnumerator()) {
    $ansiColor = ConvertTo-FastCmdAnsiColor (Get-FastCmdEnvironment $entry.Value)
    if ($null -ne $ansiColor) {
        $fastCmdColors[$entry.Key] = $ansiColor
    }
}
Set-PSReadLineOption -Colors $fastCmdColors
# New and restarted sessions apply the saved preference during initialization,
# before PSReadLine begins accepting input.
if ((Get-FastCmdEnvironment 'PS_HISTORY_LIST_VIEW') -eq '1') {
    Set-PSReadLineOption -PredictionSource History
    Set-PSReadLineOption -PredictionViewStyle ListView
} else {
    Set-PSReadLineOption -PredictionSource None
}

# FastCmd sends these otherwise-unused key chords to change prediction mode
# without typing commands into the editable line or adding them to history.
Set-PSReadLineKeyHandler -Chord Ctrl+F11 -ScriptBlock {
    Set-PSReadLineOption -PredictionSource History
    Set-PSReadLineOption -PredictionViewStyle ListView
    [Microsoft.PowerShell.PSConsoleReadLine]::InvokePrompt()
}
Set-PSReadLineKeyHandler -Chord Ctrl+F12 -ScriptBlock {
    Set-PSReadLineOption -PredictionSource None
    [Microsoft.PowerShell.PSConsoleReadLine]::InvokePrompt()
}
