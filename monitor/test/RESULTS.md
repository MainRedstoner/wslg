# CPU-only smoke-test record (2026-12-26)

Environment: Windows 11 build 26300; WSL 3.0.5.0; WSLg 1.0.79; WSL kernel
`6.18.58.1-microsoft-standard-WSL2`; Ubuntu 26.04; Docker 29.1.3 inside WSL.

The full desktop was not installed into the host distro. A privileged Ubuntu
26.04 container received `/dev/dri`, `/dev/dxg`, `/usr/lib/wsl/lib` and the
WSLg virtiofs `wslg` share. Inside it, Weston 14.0.2 used its DRM backend on
dxgdrm with the pixman renderer.

Observed:

```text
dxgdrm: loading out-of-tree module taints kernel.
[drm] Initialized dxgdrm 1.5.0 for dxgdrm on minor 1
/dev/dri/by-path/platform-dxgdrm-card   -> ../card1
/dev/dri/by-path/platform-dxgdrm-render -> ../renderD129
modetest: Virtual-1 connected, 1920x1080 60.00 Hz
weston: using /dev/dri/card1
weston: Using Pixman renderer
weston: Output 'Virtual-1' enabled
weaselwayd: using /dev/dri/renderD129
weaselwayd: EGL 1.5, renderer: llvmpipe (LLVM 22.1.2, 256 bits)
rdp: client connected
rdp: gfxredir activated (caps v0x2000)
rdp: resizing the client's desktop to 1920x1080
rdp: gfxredir pool 0 created: 3 buffers of 1920x1080
weaselwayd: output 0: 1 frame(s) for 1 commit(s) in 5 s, 3.26 ms and 3% of the screen each on average, dumb
```

The presenter was built from fresh source in the container against Ubuntu's
FreeRDP 3.33.1 and GLib etc. The CPU path used:
`MESA_LOADER_DRIVER_OVERRIDE=kms_swrast GALLIUM_DRIVER=llvmpipe`, with
weaselwayd `--tcp 33890 --shm /shm --no-input --no-clipboard`, and the viewer
option `-sdl-vail`.

The viewer process stayed responsive with window title
`FreeRDP: 127.0.0.1:33890`. A screenshot after starting `weston-flower` inside
the container is saved at
[`vrl-display-weston-flower.png`](screenshots/vrl-display-weston-flower.png).
It shows the Weston patterned background and the flower client in the single
viewer window. A pre-client screenshot is also kept at
[`vrl-display-smoke.png`](screenshots/vrl-display-smoke.png).

This proves the virtual KMS monitor → Linux compositor → presenter → RDP
viewer path with a CPU renderer.

## GPU d3d12 path (same day)

After that run, the weaselway Mesa branch `mesa-26.2.8-wsl`
(`e707f5950798d1f3afe460f76bb91e5234446c45`) was built in the container from
the source clone kept outside this repository (at `artifacts/upstream/mesa-src`
in the VRL workspace) and installed under `/usr/local`. A new privileged
container received
`/usr/lib/wsl:/usr/lib/wsl:ro` in addition to `/dev/dri`, `/dev/dxg` and the
WSLg share, and used:

```text
LD_LIBRARY_PATH=/usr/local/lib/x86_64-linux-gnu:/usr/lib/wsl/lib
GALLIUM_DRIVER=d3d12
MESA_D3D12_DEFAULT_ADAPTER_NAME=NVIDIA
```

Observed in Weston's log:

```text
GL vendor: Microsoft Corporation
GL renderer: D3D12 (NVIDIA GeForce RTX 3080)
Using GL renderer
Output 'Virtual-1' enabled with head(s) Virtual-1
```

Observed in weaselwayd's log:

```text
weaselwayd: GPU priority is high
weaselwayd: a readback is waited for on its fence
weaselwayd: EGL 1.5, renderer: D3D12 (NVIDIA GeForce RTX 3080), OpenGL ES 3.1 Mesa 26.2.8
weaselwayd: the readback is a compute shader store
rdp: gfxredir pool 0 created: 3 buffers of 1280x768
weaselwayd: output 0: 1 frame(s) for 1 commit(s) in 5 s, 1.05 ms and 4% of the screen each on average, compute
```

The screenshot is
[`vrl-display-gpu-weston.png`](screenshots/vrl-display-gpu-weston.png).
The viewer still used `-sdl-vail`, so the frame transfer to Windows is the
shared-memory path; the d3d12 driver and compute readback are GPU-accelerated.
The full build and test setup is recorded in [GPU-PATH.md](GPU-PATH.md).

Still not proven: GNOME/KDE and their patches, VAIL shared textures, systemd/
logind session integration, input/audio/clipboard, vsock, or the modified WSLg
system image.

## uinput input path (same day)

The GPU container was re-run without `--no-input`, with `/dev/uinput`,
`/dev/input` and `/run/udev` (read-only) visible. weaselwayd logged:

```text
input: uinput pointer, keyboard, touchpad, relative pointer created
```

Weston's log then showed the four devices being configured and associated:

```text
libinput: configuring device "Weaselway pointer".
libinput: configuring device "Weaselway keyboard".
libinput: configuring device "Weaselway touchpad".
libinput: configuring device "Weaselway relative pointer".
```

Writing `h` and `i` key events to the generated keyboard evdev node made the
characters appear in a `weston-terminal` window, proving the
uinput → libinput → Weston key path. During an interactive test in the viewer
window, typing `ls` + Enter also ran in `weston-terminal` and listed the
container filesystem, exercising viewer → RDP input → weaselwayd → uinput →
libinput → Weston. That interaction was manual, not an automated assertion.
The latest screenshot (after `ls`) is
[`vrl-display-input-terminal.png`](screenshots/vrl-display-input-terminal.png).
The CUA keyboard action itself was refused with `USER_ACTIVE` because the
Windows desktop was in use, so pointer/scroll input, automated input
regression, clipboard and audio remain unverified.

## vsock transport (same day)

The GPU container was restarted without a TCP listener: weaselwayd ran with
`--port 33890` (no `--tcp`) and logged:

```text
rdp: listening on vsock port 33890 (FreeRDP 3.33.1), frames go to /shm
```

The viewer was launched with `start-viewer.ps1 ... -Transport vsock`, which
passes `/v:vsock://<VM-ID>:33890` and the same
`/wslgsharedmemorypath:WSL\<VM-ID>\wslg`. Its window title became
`FreeRDP: vsock://3F6031B1-18BA-4E47-BDFA-9E5BE0636C95:33890`; weaselwayd
logged `rdp: client connected`, `rdp: gfxredir activated (caps v0x2000)` and
created the gfxredir pool. So the production-style AF_VSOCK path works in the
container, including WSLg shared-memory frame delivery. The default CPU smoke
script still uses the TCP debug listener (port-forwarded through the helper)
for simplicity.

## VAIL shared GPU textures (same day)

With the GPU container and vsock path above, the viewer was relaunched through
`start-viewer.ps1 -Transport vsock -EnableVail` (that is, without the
`-sdl-vail` switch that disables texture sharing). Both sides agreed to the
zero-copy path:

```text
# weaselwayd
rdp: VAIL: the client takes the compositor's buffers
weaselwayd: output 0: frames go to the client's textures (1280x768)
weaselwayd: output 0: 1 frame(s) for 0 commit(s) in 5 s, 12.01 ms and 100% of the screen each on average, VAIL

# viewer
[wwdisplay.client] monitor 0: VAIL target 1, 1280x768 on 00000000:0000dec8
[sdl_freerdp] notifyUploadPath: frames: GPU sharing: zero copy over VAIL
```

Screenshot:
[`vrl-display-vail-vsock.png`](screenshots/vrl-display-vail-vsock.png).
This exercises dxgdrm's host-resource token handling, the D3D12 shared
textures, and the GPU-to-GPU present path in this container. It is still
limited to this machine/kernel and uses dxgdrm's version-specific kernel
hooks. The CPU smoke script deliberately keeps `-sdl-vail` so its fallback
path can be tested separately.

## Multi-desktop container lab: frame-pacing anomaly (2026-12-26)

Four privileged Ubuntu 26.04 containers were prepared with GNOME 50, KDE Plasma
6.6, Sway 1.11 and Hyprland 0.53. All used the dxgdrm virtual display, GPU
d3d12 rendering, the vsock presenter and VAIL; screenshots are in the VRL
workspace's `artifacts/desktops` directory.

With weaselwayd v1.14.1's default vblank phase feedback (`apply_present_timing`)
the Hyprland session fell from an initial 160 frames/5 s to 10 and then
5 frames/5 s. Its verbose log showed the first shift:

```text
frames ready 666 us before the client's vblank (62 frames), shifting ours by -1000 us, period 0 ns
```

Waiting longer did not recover. As an isolation step,
`WEASELWAY_DISABLE_PACING=1` temporarily made `apply_present_timing()` return
early; with it, the desktops ran at 600 frames/5 s on 120 Hz windows. That
confirmed the slowdown was in the pacing path, but not where.

The actual cause was that these containers were missing weaselway's
**compositor** patches. In the failing session the viewer had just moved to a
75 Hz monitor: `modetest -M dxgdrm -c` listed `1280x768 75.03`, and weaselwayd
had set its output refresh to 75.025 Hz for pacing, but `modetest -M dxgdrm -p`
showed the active CRTC still on the old `1280x768 120.00` mode. Aquamarine
0.10 ignores a mode-list change on a connector that stays connected
(`drm: pick up mode changes of connected connectors`), so the compositor kept
drawing at 120 Hz while weaselwayd paced for 75 Hz. The mismatched feedback
drove the frame rate down to single digits.

After applying the matching series and rebuilding the Ubuntu source packages:

- aquamarine 0.10: `drm-pick-up-mode-changes`, `drm-pick-up-EDID-changes`
- Hyprland 0.53: large-mode buffer, empty-damage cursor-commit fixes
- mutter 50.1: stage relayout and KMS fd-0 fixes (the third patch starts at 50.4)
- KWin 6.6: three damage-reporting fixes

the active CRTC did switch to `1280x768 75.03` when the viewer moved to the
75 Hz monitor, and **unmodified default pacing** stayed there: 374 and 375
frames/5 s, with 38-frame present-timing samples and the slack driven to the
3 ms target. GNOME and KDE likewise held 600 frames/5 s at 120 Hz (and
374-375 at 75 Hz); patched Hyprland stayed smooth through a 120→75 Hz move.
Sway at that point still did not apply a live refresh change (its CRTC stayed
at 120 Hz when moved to the 75 Hz monitor); this was fixed separately below.
Its 120 Hz session held 600 frames/5 s.

`WEASELWAY_DISABLE_PACING` and the instrumentation for its shift/period
isolation were therefore removed. All four containers went back to the clean
weaselwayd v1.14.1 source/binary; the launchers no longer set the variable.
The full weaselway git repository (branch main at `da2b138`, including history)
is at `weaselway/` in the VRL workspace root; it now has the `fork` remote for
`MainRedstoner/weaselway`.

The viewer helper's default log level was also changed from `debug` to `warn`
(`-LogLevel debug` still enables it); per-frame FreeRDP logging dominates the
viewer log and is not useful during performance measurements.

## Sway live refresh follow-up (2026-12-26)

The gap was in **wlroots 0.19.2**, not in Sway's config or weaselwayd.
`scan_drm_connectors()` reads a connector's mode list only when it goes from
disconnected to connected. A connector that stays connected while its modes
change (dxgdrm when the viewer switches monitors) kept wlroots's old
`wlr_output.modes`, so Sway kept picking the old mode.

A local wlroots patch (`artifacts/wlroots-sway-live-refresh/`) compares the
connector mode list with the output's mode list for a still-connected
connector. If they differ it disconnects and reconnects that
`wlr_drm_connector` through the existing paths and adds it to `new_outputs`,
so the backend emits `new_output` and Sway reconfigures the changed output.
This reuses the reconnect path because wlroots 0.19 has no "mode list
changed" event; it may briefly flicker.

Verified in `VRL-WSLg-GNOME` with Ubuntu Sway 1.11 + wlroots 0.19.2:

- Stock wlroots: after the viewer was moved to the 120 Hz monitor, weaselwayd
  reported `the client's monitor 0 runs at 120.001 Hz`, but `modetest -M
  dxgdrm -p` kept showing `1280x768 75.03`; the CRTC did not switch.
- Patched wlroots after restarting Sway: `1280x768 120.00` → move to 75 Hz
  monitor → `1280x768 75.03` → move back → `1280x768 120.00`.

The patched wlroots is a local test build (Ubuntu's 0.19.2 source needed
`-Dwerror=false` for unrelated libinput/libxcursor warnings); it is not yet
part of the Weaselway patch set or upstreamed.
