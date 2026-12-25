<#
.SYNOPSIS
Switch the WSL Docker desktop lab to one of the manifests in monitor\desktops\.

.DESCRIPTION
Reads the per-desktop JSON manifest (container, launch commands, environment)
and runs the one shared switch flow: stop the previous containers/viewer,
start the target container, launch its session, wait for weaselwayd to attach
to dxgdrm, and (unless -NoViewer) launch the Windows viewer over vsock + VAIL.

.EXAMPLE
powershell -NoProfile -ExecutionPolicy Bypass -File wslg\monitor\desktop-lab.ps1 gnome
powershell -NoProfile -ExecutionPolicy Bypass -File wslg\monitor\desktop-lab.ps1 sway -NoViewer
powershell -NoProfile -ExecutionPolicy Bypass -File wslg\monitor\desktop-lab.ps1 -List
#>
[CmdletBinding()]
param(
    [Parameter(Position = 0)]
    [string]$Desktop,
    [switch]$NoViewer,
    [switch]$List
)

$ErrorActionPreference = 'Stop'
$env:WSL_UTF8 = '1'
$Distro = 'Ubuntu-26.04'
$Workspace = Split-Path -Parent (Split-Path -Parent $PSScriptRoot)
$ManifestDir = Join-Path $PSScriptRoot 'desktops'
$TestDir = Join-Path $PSScriptRoot 'test'
$ViewerExe = Join-Path $Workspace 'artifacts\viewer-v1.9.0\dist\sdl-freerdp.exe'
$StartViewer = Join-Path $TestDir 'start-viewer.ps1'
$StopViewer = Join-Path $TestDir 'stop-viewer.ps1'
$ViewerPort = 33890

$Manifests = @()
foreach ($file in Get-ChildItem -LiteralPath $ManifestDir -Filter '*.json' | Sort-Object Name) {
    $m = Get-Content -LiteralPath $file.FullName -Raw -Encoding utf8 | ConvertFrom-Json
    if ($m.name -ne [IO.Path]::GetFileNameWithoutExtension($file.Name)) {
        throw "manifest $($file.Name) has mismatched name '$($m.name)'"
    }
    if ($m.kind -notin @('script', 'systemd-user')) {
        throw "manifest $($file.Name) has unknown kind '$($m.kind)'"
    }
    $Manifests += $m
}

if ($List -or -not $Desktop) {
    Write-Host 'desktops declared by manifests:'
    foreach ($m in $Manifests) {
        Write-Host ("  {0,-10} container={1} kind={2}" -f $m.name, $m.container, $m.kind)
    }
    if ($List) { return }
    $Desktop = 'gnome'
}

$cfg = $Manifests | Where-Object name -eq $Desktop | Select-Object -First 1
if (-not $cfg) {
    throw "unknown desktop '$Desktop'. Valid names: $(($Manifests.name) -join ', ')"
}
$Container = $cfg.container
$LogDir = Join-Path $Workspace $cfg.viewer_log_dir

function Invoke-Wsl {
    $old = $ErrorActionPreference
    $ErrorActionPreference = 'Continue'
    try {
        $out = & wsl.exe -d $Distro -- @args 2>&1
        $code = $LASTEXITCODE
    } finally {
        $ErrorActionPreference = $old
    }
    return [pscustomobject]@{ ExitCode = $code; Output = ($out | Out-String).Trim() }
}

function Invoke-Docker {
    $dockerArgs = $args
    $r = Invoke-Wsl docker @dockerArgs
    if ($r.ExitCode -ne 0) {
        throw "docker $($dockerArgs -join ' ') failed ($($r.ExitCode)): $($r.Output)"
    }
    return $r.Output
}

function Add-EnvArgs {
    param([string[]]$Target, $EnvObject)
    if ($null -eq $EnvObject) { return $Target }
    foreach ($p in $EnvObject.PSObject.Properties) {
        $Target += '-e'
        $Target += "$($p.Name)=$($p.Value)"
    }
    return $Target
}

Write-Host "Stopping the previous viewer and desktop containers..."
foreach ($m in $Manifests) {
    $pidFile = Join-Path (Join-Path $Workspace $m.viewer_log_dir) 'viewer.pid'
    if (Test-Path -LiteralPath $pidFile) {
        & $StopViewer -PidFile $pidFile | Out-Null
    }
}
# wslg-monitor view creates its own viewer pidfile under the distro, so also
# stop any viewer this lab left behind (the only sdl-freerdp on the host).
Get-Process -Name sdl-freerdp -ErrorAction SilentlyContinue | Stop-Process -Force
$stopArgs = @('docker', 'stop', '-t', '2') + @($Manifests | ForEach-Object container)
$null = Invoke-Wsl @stopArgs

Write-Host "Starting the $Desktop container..."
$null = Invoke-Docker start $Container
Start-Sleep -Seconds 2

switch ($cfg.kind) {
    'script' {
        $dockerArgs = @('exec', '-d')
        $dockerArgs = Add-EnvArgs $dockerArgs $cfg.env
        $dockerArgs += @($Container, 'bash', '-lc', (@($cfg.start) -join "`n"))
        $null = Invoke-Docker @dockerArgs
    }
    'systemd-user' {
        $ready = $false
        for ($i = 0; $i -lt 60; $i++) {
            $r = Invoke-Wsl docker exec $Container systemctl is-active systemd-logind
            if ($r.ExitCode -eq 0 -and $r.Output -eq 'active') { $ready = $true; break }
            Start-Sleep -Milliseconds 500
        }
        if (-not $ready) { throw 'systemd-logind did not become active in the systemd-user container' }

        $null = Invoke-Docker exec $Container bash -c 'chmod 666 /dev/uinput /dev/dri/card1 /dev/dri/renderD129 /dev/dxg /dev/input/mice 2>/dev/null || true'

        $dockerArgs = @('exec', '-u', $cfg.session_user)
        $dockerArgs = Add-EnvArgs $dockerArgs $cfg.session_env
        $dockerArgs += @($Container, '/usr/local/bin/ww-start-session', $cfg.session)
        $r = Invoke-Wsl docker @dockerArgs
        if ($r.ExitCode -ne 0) { throw "ww-start-session failed: $($r.Output)" }
        Write-Host $r.Output

        $shell = $false
        for ($i = 0; $i -lt 60; $i++) {
            $r = Invoke-Wsl docker exec $Container pgrep -x gnome-shell
            if ($r.ExitCode -eq 0) { $shell = $true; break }
            Start-Sleep -Milliseconds 500
        }
        if (-not $shell) { throw 'GNOME Shell did not start in the prepared session' }

        $dockerArgs = @('exec', '-d', '-u', $cfg.session_user)
        $dockerArgs = Add-EnvArgs $dockerArgs $cfg.weasel_env
        $dockerArgs += @($Container, 'sh', '-c', $cfg.weasel_shell)
        $null = Invoke-Docker @dockerArgs
        Start-Sleep -Seconds 2
        $null = Invoke-Docker exec $Container bash -c 'chmod 666 /dev/input/event* 2>/dev/null || true'
    }
}

$compositor = $false
for ($i = 0; $i -lt 80; $i++) {
    $r = Invoke-Wsl docker exec $Container grep -q 'a compositor took over the display' $cfg.weasel_log
    if ($r.ExitCode -eq 0) { $compositor = $true; break }
    Start-Sleep -Milliseconds 500
}
if (-not $compositor) {
    $r = Invoke-Wsl docker exec $Container sh -c "tail -n 35 $($cfg.weasel_log) 2>/dev/null"
    throw "the $Desktop session did not attach to dxgdrm. weaselwayd log:`n$($r.Output)"
}

if (-not $NoViewer) {
    $vm = [string](& wsl.exe -d $Distro -- wslinfo --vm-id -n 2>$null)
    $vm = $vm.Trim([char]0, [char]13, [char]10, ' ')
    if (-not $vm) { throw 'could not read the WSL VM ID' }
    New-Item -ItemType Directory -Force -Path $LogDir | Out-Null
    & $StartViewer -ViewerPath $ViewerExe -VmId $vm -LogDir $LogDir -Port $ViewerPort -Transport vsock -EnableVail | Out-Null
    Write-Host "Viewer launched for $Desktop (vsock + VAIL)."
}

Write-Host ''
Write-Host "Switched to $Desktop."
Write-Host "Switch with: powershell -NoProfile -ExecutionPolicy Bypass -File `"$PSCommandPath`" [$($Manifests.name -join '|')]"
