function Get-VerifiedRuntime {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory = $true)][string]$Uri,
        [Parameter(Mandatory = $true)][string]$Destination,
        [Parameter(Mandatory = $true)]
        [ValidatePattern('^[a-fA-F0-9]{64}$')][string]$Sha256
    )

    if (([uri]$Uri).Scheme -ne 'https') { throw "Runtime download requires HTTPS: $Uri" }
    if (Test-Path -LiteralPath $Destination -PathType Leaf) {
        if ((Get-FileHash -LiteralPath $Destination -Algorithm SHA256).Hash -eq $Sha256) { return }
        Write-Warning "Cached runtime checksum mismatch: $Destination"
    }

    New-Item -ItemType Directory -Path (Split-Path -Parent $Destination) -Force | Out-Null
    $download = "$Destination.download-$([guid]::NewGuid().ToString('N'))"
    try {
        for ($attempt = 1; $attempt -le 4; $attempt++) {
            try {
                Write-Host "Downloading runtime ($attempt/4): $Uri"
                Invoke-WebRequest -Uri $Uri -OutFile $download -UseBasicParsing -ErrorAction Stop
                if ((Get-FileHash -LiteralPath $download -Algorithm SHA256).Hash -ne $Sha256) {
                    throw "Runtime checksum mismatch: $Destination"
                }
                Move-Item -LiteralPath $download -Destination $Destination -Force -ErrorAction Stop
                return
            }
            catch {
                if ($attempt -eq 4) { throw }
                Write-Warning $_
                Start-Sleep -Seconds 3
            }
        }
    }
    finally {
        if (Test-Path -LiteralPath $download) {
            Remove-Item -LiteralPath $download -Force
        }
    }
}
