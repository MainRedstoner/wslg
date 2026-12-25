param(
    [Parameter(Mandatory = $true)][string]$ViewerPath,
    [Parameter(Mandatory = $true)][string]$VmId,
    [Parameter(Mandatory = $true)][string]$LogDir,
    [int]$Port = 33890,
    [int]$Width = 1280
)

$ErrorActionPreference = 'Stop'
$ViewerPath = (Resolve-Path -LiteralPath $ViewerPath).Path
New-Item -ItemType Directory -Force -Path $LogDir | Out-Null
$LogDir = (Resolve-Path -LiteralPath $LogDir).Path

# The CPU smoke path drives weaselwayd's gfxredir shared-memory transport,
# not the optional VAIL shared-texture path.  The RDP listener is the test's
# loopback debug listener, so no port is exposed outside the WSL VM.
$viewerArgs = @(
    '/u:dummy', '/d:dummy', '/p:dummy',
    "/v:127.0.0.1:$Port",
    "/wslgsharedmemorypath:WSL\$VmId\wslg",
    '/sec:rdp', '/dynamic-resolution', "/w:$Width",
    '/log-level:debug', '-sdl-vail'
)
$p = Start-Process -FilePath $ViewerPath -ArgumentList $viewerArgs `
    -WorkingDirectory (Split-Path -Parent $ViewerPath) -PassThru `
    -RedirectStandardOutput (Join-Path $LogDir 'viewer.out.log') `
    -RedirectStandardError (Join-Path $LogDir 'viewer.err.log')
Set-Content -LiteralPath (Join-Path $LogDir 'viewer.pid') -Value $p.Id
Write-Output $p.Id
