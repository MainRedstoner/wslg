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

## uinput input path (same day, partial)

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
uinput → libinput → Weston key path. Screenshot:
[`vrl-display-input-terminal.png`](screenshots/vrl-display-input-terminal.png).
The automated viewer → RDP → weaselwayd → uinput part was not completed:
the CUA keyboard action was refused with `USER_ACTIVE` because the Windows
desktop was in use. That direction needs a quiet retry or manual verification;
do not count it as fully verified yet.
