param(
    [Parameter(Mandatory = $true)][string]$ViewerPath,
    [Parameter(Mandatory = $true)][string]$VmId,
    [Parameter(Mandatory = $true)][string]$LogDir,
    [int]$Port = 33890,
    [int]$Width = 1280,
    [ValidateSet('tcp', 'vsock')][string]$Transport = 'tcp',
    [switch]$EnableVail,
    [ValidateSet('warn', 'debug')][string]$LogLevel = 'warn'
)

$ErrorActionPreference = 'Stop'
$ViewerPath = (Resolve-Path -LiteralPath $ViewerPath).Path
New-Item -ItemType Directory -Force -Path $LogDir | Out-Null
$LogDir = (Resolve-Path -LiteralPath $LogDir).Path

# By default this drives weaselwayd's gfxredir shared-memory transport, not
# the optional VAIL shared-texture path.  tcp is the test container's
# loopback listener; vsock is the transport the production session uses.
if ($Transport -eq 'vsock') {
    $endpoint = "/v:vsock://${VmId}:$Port"
} else {
    $endpoint = "/v:127.0.0.1:$Port"
}
$viewerArgs = @(
    '/u:dummy', '/d:dummy', '/p:dummy',
    $endpoint,
    "/wslgsharedmemorypath:WSL\$VmId\wslg",
    '/sec:rdp', '/dynamic-resolution', "/w:$Width",
    "/log-level:$LogLevel"
)
if (-not $EnableVail) {
    $viewerArgs += '-sdl-vail'
}
$p = Start-Process -FilePath $ViewerPath -ArgumentList $viewerArgs `
    -WorkingDirectory (Split-Path -Parent $ViewerPath) -PassThru `
    -RedirectStandardOutput (Join-Path $LogDir 'viewer.out.log') `
    -RedirectStandardError (Join-Path $LogDir 'viewer.err.log')
Set-Content -LiteralPath (Join-Path $LogDir 'viewer.pid') -Value $p.Id
Write-Output $p.Id
