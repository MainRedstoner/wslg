param([Parameter(Mandatory = $true)][string]$PidFile)

# Stops only the viewer recorded by start-viewer.ps1.
if (Test-Path -LiteralPath $PidFile) {
    $viewerPid = [int](Get-Content -LiteralPath $PidFile)
    Stop-Process -Id $viewerPid -Force -ErrorAction SilentlyContinue
    Remove-Item -LiteralPath $PidFile -Force -ErrorAction SilentlyContinue
}
