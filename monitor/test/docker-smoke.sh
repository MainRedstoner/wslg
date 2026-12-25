#!/usr/bin/env bash
# Re-run the verified CPU-only WSLg monitor smoke path in Docker.
#
# Run this INSIDE the WSL distro as a user that can use Docker.  The host-side
# prerequisites are documented in README.md:
#   * dxgdrm is loaded and the WSL kernel release matches the module;
#   * the WSLg "wslg" virtiofs share is mounted (VRL_SHM_MOUNT below);
#   * VRL_VIEWER points at the extracted v1.9.0 sdl-freerdp.exe (or the
#     workspace's artifacts/viewer-v1.9.0/dist/sdl-freerdp.exe exists).
#
# It does not install anything into the WSL distro.  It creates one
# privileged test container because the test compositor must open the host's
# dxgdrm KMS nodes and /dev/dxg.  The container is removed on exit unless
# VRL_SMOKE_KEEP=1.
set -euo pipefail

HERE="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd -- "$HERE/../.." && pwd)"
IMAGE="${VRL_TEST_IMAGE:-vrl-monitor-test:weston}"
NAME="${VRL_SMOKE_CONTAINER:-vrl-monitor-smoke}"
VIEWER="${VRL_VIEWER:-}"
SHM="${VRL_SHM_MOUNT:-/run/wsl/virtiofs-mounts/vrl-wslg}"
RUN_DIR="${VRL_SMOKE_DIR:-/tmp/vrl-monitor-smoke}"
PORT="${VRL_SMOKE_PORT:-33890}"
POWERSHELL=/mnt/c/Windows/System32/WindowsPowerShell/v1.0/powershell.exe

die() { echo "error: $*" >&2; exit 1; }

if [[ -z "$VIEWER" ]]; then
    for candidate in \
        "$REPO_ROOT/../artifacts/viewer-v1.9.0/dist/sdl-freerdp.exe" \
        "$REPO_ROOT/artifacts/viewer-v1.9.0/dist/sdl-freerdp.exe"; do
        if [[ -x "$candidate" ]]; then
            VIEWER="$candidate"
            break
        fi
    done
fi
[[ -n "$VIEWER" ]] || die "set VRL_VIEWER to the extracted freerdp-amd64-v1.9.0 sdl-freerdp.exe"

grep -q '^dxgdrm ' /proc/modules || die "dxgdrm is not loaded; see monitor/README.md"
[[ -e /dev/dri/by-path/platform-dxgdrm-card ]] || die "no dxgdrm KMS node"
[[ "$(readlink -f /sys/class/drm/$(basename "$(readlink -f /dev/dri/by-path/platform-dxgdrm-card)")/device/driver)" == */dxgdrm ]] \
    || die "the selected DRM node is not driven by dxgdrm"
DRM_CARD="$(basename "$(readlink -f /dev/dri/by-path/platform-dxgdrm-card)")"
mountpoint -q "$SHM" || die "$SHM is not a mount point (mount the WSLg virtiofs share first)"
[[ -x "$VIEWER" ]] || die "viewer not found: $VIEWER"
[[ -x "$POWERSHELL" ]] || die "Windows PowerShell not found"
command -v docker >/dev/null || die "docker is required"
[[ -S /var/run/docker.sock ]] || die "Docker daemon is not reachable"

if ! docker image inspect "$IMAGE" >/dev/null 2>&1; then
    echo "building $IMAGE from $HERE/Dockerfile ..."
    docker build -f "$HERE/Dockerfile" -t "$IMAGE" "$HERE/.."
fi

rm -rf "$RUN_DIR"
mkdir -p "$RUN_DIR"

cleanup() {
    if [[ "${VRL_SMOKE_KEEP:-0}" = 1 ]]; then
        echo "kept container $NAME and logs in $RUN_DIR"
        return
    fi
    if [[ -f "$RUN_DIR/viewer.pid" ]]; then
        "$POWERSHELL" -NoProfile -ExecutionPolicy Bypass -File \
            "$(wslpath -w "$HERE/stop-viewer.ps1")" \
            -PidFile "$(wslpath -w "$RUN_DIR/viewer.pid")" >/dev/null 2>&1 || true
    fi
    docker rm -f "$NAME" >/dev/null 2>&1 || true
}
trap cleanup EXIT

docker rm -f "$NAME" >/dev/null 2>&1 || true

# --network host: the test uses weaselwayd's loopback TCP debug listener so
# the Windows-side viewer can reach it through WSL localhost forwarding.
# A production session uses the upstream vsock listener instead.
docker run -d --name "$NAME" --network host --privileged \
    -v /dev/dri:/dev/dri -v /dev/dxg:/dev/dxg \
    -v /usr/lib/wsl/lib:/usr/lib/wsl/lib:ro \
    -v "$SHM:/shm" \
    -e XDG_RUNTIME_DIR=/run/user/0 \
    "$IMAGE" sleep infinity >/dev/null

docker exec "$NAME" sh -c 'mkdir -p /run/user/0 && chmod 700 /run/user/0'

# Weston 14's KMS backend on dxgdrm, CPU renderer.  No seat/logind is needed
# inside this privileged test container; it uses libseat's builtin seatd.
docker exec -d -e XDG_RUNTIME_DIR=/run/user/0 -e XDG_SEAT=seat0 "$NAME" \
    weston --backend=drm-backend.so --drm-device="$DRM_CARD" --renderer=pixman \
           --socket=wayland-vrl --no-config --continue-without-input \
           --log=/tmp/weston.log
for _ in $(seq 1 40); do
    docker exec "$NAME" test -S /run/user/0/wayland-vrl && break
    sleep 0.25
done
docker exec "$NAME" test -S /run/user/0/wayland-vrl \
    || { docker exec "$NAME" tail -n 30 /tmp/weston.log >&2 || true; die "weston did not start"; }

# The presenter speaks to dxgdrm's render node.  kms_swrast/llvmpipe lets the
# upstream Ubuntu Mesa read dumb KMS buffers in this CPU-only test.
docker exec -d "$NAME" sh -c \
    'exec env LD_LIBRARY_PATH=/usr/lib/wsl/lib MESA_LOADER_DRIVER_OVERRIDE=kms_swrast GALLIUM_DRIVER=llvmpipe /src/weaselwayd/weaselwayd --tcp 33890 --shm /shm --no-input --no-clipboard > /tmp/weasel.log 2>&1'
for _ in $(seq 1 80); do
    docker exec "$NAME" grep -q 'a compositor took over the display' /tmp/weasel.log 2>/dev/null && break
    sleep 0.25
done
docker exec "$NAME" grep -q 'a compositor took over the display' /tmp/weasel.log \
    || { docker exec "$NAME" tail -n 30 /tmp/weasel.log >&2 || true; die "weaselwayd did not attach to dxgdrm"; }

VM_ID="$(wslinfo --vm-id -n 2>/dev/null || exec -a wslinfo /init --vm-id -n)"
VM_ID="${VM_ID//[[:space:]]/}"
[[ -n "$VM_ID" ]] || die "could not read the WSL VM id"

# Launch the Windows-side helper detached: wsl.exe otherwise waits for the
# Windows process tree (and the long-lived viewer) before returning.
setsid "$POWERSHELL" -NoProfile -ExecutionPolicy Bypass -File \
    "$(wslpath -w "$HERE/start-viewer.ps1")" \
    -ViewerPath "$(wslpath -w "$VIEWER")" -VmId "$VM_ID" \
    -LogDir "$(wslpath -w "$RUN_DIR")" -Port "$PORT" \
    > "$RUN_DIR/viewer-launch.log" 2>&1 < /dev/null &
disown
for _ in $(seq 1 80); do
    [[ -s "$RUN_DIR/viewer.pid" ]] && break
    sleep 0.25
done
[[ -s "$RUN_DIR/viewer.pid" ]] \
    || { cat "$RUN_DIR/viewer-launch.log" >&2 || true; die "the viewer launcher did not publish a PID"; }

for _ in $(seq 1 80); do
    docker exec "$NAME" grep -q 'rdp: gfxredir activated' /tmp/weasel.log 2>/dev/null && break
    sleep 0.25
done
docker exec "$NAME" grep -q 'rdp: gfxredir activated' /tmp/weasel.log \
    || { docker exec "$NAME" tail -n 40 /tmp/weasel.log >&2 || true; die "the viewer did not negotiate gfxredir"; }

# Let the viewer receive a full frame, then exercise damage reporting with a
# Wayland client inside the container.
sleep 2
docker exec -e XDG_RUNTIME_DIR=/run/user/0 -e WAYLAND_DISPLAY=wayland-vrl -d \
    "$NAME" weston-flower >/dev/null
for _ in $(seq 1 80); do
    docker exec "$NAME" grep -Eq 'output 0: [1-9][0-9]* frame\(s\) for [1-9][0-9]* commit\(s\)' /tmp/weasel.log 2>/dev/null && break
    sleep 0.25
done
docker exec "$NAME" grep -Eq 'output 0: [1-9][0-9]* frame\(s\) for [1-9][0-9]* commit\(s\)' /tmp/weasel.log \
    || { docker exec "$NAME" tail -n 40 /tmp/weasel.log >&2 || true; die "no dxgdrm commits reached the viewer"; }
docker exec "$NAME" pgrep -x weston-flower >/dev/null || die "weston-flower exited"

echo "PASS: dxgdrm -> weston (pixman, KMS) -> weaselwayd -> sdl-freerdp (CPU readback)"
docker exec "$NAME" tail -n 12 /tmp/weasel.log
if [[ "${VRL_SMOKE_KEEP:-0}" = 1 ]]; then
    echo "Viewer PID file: $RUN_DIR/viewer.pid"
fi
