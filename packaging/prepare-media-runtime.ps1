[CmdletBinding()]
param([string]$Destination = '')

$ErrorActionPreference = 'Stop'
# Prepare a verified developer/test fixture. Release packaging never copies it.
. "$PSScriptRoot\media-runtime.ps1"
if (-not $Destination) { $Destination = Join-Path $PSScriptRoot '..\build\media-runtime' }
Install-MediaRuntime -Destination $Destination
