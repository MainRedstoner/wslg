# WSLg KMS monitor mode (experimental)

This is the VRL fork's opt-in replacement for WSLg's application-window
presentation. It gives the Linux side a real DRM/KMS virtual monitor instead
of a tty or a Windows-composited surface:

Paths in this file are relative to the `wslg` fork root (the `wslg/` directory
inside the VRL workspace).

```text
GNOME / Weston (KMS)
        │ CRTC, connector, planes, damage, page flips
        ▼
dxgdrm virtual DRM device
        │ GET_FRAME / ACK_FRAME / SET_MODE
        ▼
weaselwayd presenter ── RDP (gfxredir frames + input) ──► sdl-freerdp.exe
                                                           (one Windows window)
```

The compositor owns a normal KMS card. The Windows viewer sees one complete,
already-composited Linux display. This is still a Windows window (DWM draws
the viewer); it does not take over a physical monitor or GPU. See the design
notes at the bottom of this file for the boundary.

## What is implemented now

This is a work in progress. The following parts are implemented and were
exercised in a Docker-isolated smoke test on 2026-12-26:

- **WSLGd monitor branch** in [`WSLGd/main.cpp`](../WSLGd/main.cpp):
  `WSLG_DISPLAY_MODE=monitor` skips Weston, the WSLg RDP client, D-Bus and
  PulseAudio, writes `/mnt/wslg/display-mode`, and keeps the system distro
  alive without launching a second display path. Unset, `rail` and unknown
  values keep the stock behavior. The modified daemon compiled in the
  Ubuntu 26.04 container.
- **dxgdrm v1.7.0**, vendored in `vendor/dxgdrm` (GPL-2.0), loaded against the
  running `6.18.58.1-microsoft-standard-WSL2` kernel. It exposes
  `/dev/dri/card1` and `/dev/dri/renderD129` through the stable by-path names
  `platform-dxgdrm-card` and `platform-dxgdrm-render`. `modetest` reports
  `Virtual-1` connected with 1920x1080@60. Note that `card0` is WSL's `vgem`.
- **Presenter** from weaselway v1.14.1, vendored unmodified (except its build
  default for the header path) in `vendor/weaselwayd` (MIT). In the smoke test
  it attached to dxgdrm, served the gfxredir channel, resized for the viewer,
  and reported frames/damage commits.
- **Viewer** `sdl-freerdp.exe` v1.9.0 (weaselway/freerdp, Apache-2.0). It
  connected to the presenter, negotiated gfxredir, and displayed the full
  Weston desktop plus a `weston-flower` client in one window.
- **vsock RDP transport** was exercised in the GPU container: weaselwayd
  listened on AF_VSOCK 33890 without a TCP listener and the viewer's
  `vsock://<VM-ID>:33890` endpoint negotiated gfxredir and created the frame
  pool. The smoke script's TCP listener remains a test-only shortcut.
- **VAIL shared GPU textures** were exercised on the GPU + vsock path by
  launching the viewer with `start-viewer.ps1 -EnableVail` (no `-sdl-vail`).
  weaselwayd reported `VAIL: the client takes the compositor's buffers`,
  `frames go to the client's textures`, frame stats `VAIL`, and the viewer
  reported `GPU sharing: zero copy over VAIL`. Screenshot:
  [vrl-display-vail-vsock.png](test/screenshots/vrl-display-vail-vsock.png).
  This uses dxgdrm's version-specific kernel hook, so it remains tied to the
  tested kernel/module pair. The CPU smoke script still passes `-sdl-vail`
  to exercise the shared-memory fallback separately.
- **`test/docker-smoke.sh`**, a reproducible CPU-only smoke test. Weston's
  DRM backend runs on dxgdrm with its pixman renderer inside the container;
  weaselwayd uses Ubuntu Mesa's `kms_swrast`/llvmpipe fallback to read the
  dumb buffers. This avoids installing or modifying a desktop in the host WSL
  distro. The window in the verified run is captured in
  [vrl-display-weston-flower.png](test/screenshots/vrl-display-weston-flower.png).
- **GPU d3d12 path**: a container-only build of the weaselway Mesa branch
  `mesa-26.2.8-wsl` was installed over Ubuntu's Mesa in a test container.
  Weston 14 then reported `Using GL renderer` with
  `GL renderer: D3D12 (NVIDIA GeForce RTX 3080)`, and weaselwayd reported
  `GPU priority is high`, `EGL 1.5, renderer: D3D12 (NVIDIA GeForce RTX 3080)`
  and `a readback is waited for on its fence`. Frame stats said `compute`
  rather than `dumb`. It still sends frames through the gfxredir shared-memory
  fallback (viewer option `-sdl-vail`), not VAIL shared textures. Screenshot:
  [vrl-display-gpu-weston.png](test/screenshots/vrl-display-gpu-weston.png).
  Build details and caveats are in [test/GPU-PATH.md](test/GPU-PATH.md).

### Not implemented or not verified yet

- [`wslg-monitor`](wslg-monitor) has `status`, `start`, `view` and `stop`.
  The latter three are thin wrappers around weaselway's prepared-user-distro
  helpers (`ww-start-session`, `ww-start-viewer`); they refuse to run unless
  WSLg published monitor mode and the dxgdrm/shared-memory checks pass.
  These wrappers were exercised end to end in a **disposable GNOME user
  distro** on 2026-12-26 (see below). The main Ubuntu-26.04 distro still has
  no desktop installed.
- The Docker desktop lab has now built and tested the matching weaselway
  compositor patches for aquamarine/Hyprland, mutter and KWin (see
  [test/RESULTS.md](test/RESULTS.md)); GNOME, KDE, Sway and Hyprland all ran
  with GPU d3d12 and VAIL. That is still a container lab, not a prepared
  WSL user distro.
- Input is partly verified: weaselwayd created the uinput pointer, keyboard,
  touchpad and relative pointer devices; weston-terminal received injected
  key events through libinput/Weston; and in an interactive viewer test,
  typing `ls` + Enter reached weston-terminal through RDP → weaselwayd →
  uinput. That keyboard step was manual, not automated. Pointer/scroll,
  clipboard, audio, hotplug/resize through the viewer,
  suspend/reconnect, and a full upstream system-distro rebuild from source are
  not yet verified.
- **Updated 2026-12-26:** the modified WSLGd has been built inside a writable
  copy of the installed Azure Linux system-distro rootfs and put into a
  private `system-monitor.vhd`. WSL has booted with that VHD as its
  `systemDistro`; `/mnt/wslg/display-mode` is `monitor`. See "Private
  monitor-mode system distro" below. The full upstream system image was not
  built from source.

## Trying the verified smoke test

Prerequisites in the WSL distro:

1. WSLg is enabled and the `wslg` shared-memory share exists. A private mount
   used by the test is:

   ```sh
   sudo mkdir -p /run/wsl/virtiofs-mounts/vrl-wslg
   sudo mount -t virtiofs -o dax wslg /run/wsl/virtiofs-mounts/vrl-wslg
   sudo chmod 0777 /run/wsl/virtiofs-mounts/vrl-wslg
   ```

2. dxgdrm is loaded for the exact kernel release. Download the asset matching
   `uname -r` from https://github.com/weaselway/dxgdrm/releases/tag/v1.7.0
   (for the verified setup:
   `dxgdrm-amd64-6.18.58.1-microsoft-standard-WSL2.tar.gz`). Never force a
   module built for another release:

   ```sh
   sudo mkdir -p /opt/vrl-dxgdrm
   sudo tar -C /opt/vrl-dxgdrm -xzf /path/to/dxgdrm-amd64-$(uname -r).tar.gz
   sudo modprobe -d /opt/vrl-dxgdrm dxgdrm
   ```

3. Download and extract `freerdp-amd64-v1.9.0.zip` from
   https://github.com/weaselway/freerdp/releases/tag/v1.9.0 (SHA-256 in
   `vendor/UPSTREAM.md`) and point `VRL_VIEWER` at its `sdl-freerdp.exe`.

4. Docker is reachable from the WSL user (the daemon is at
   `/var/run/docker.sock`).

Build/run the test from the WSL distro:

```sh
VRL_VIEWER=/path/to/viewer/sdl-freerdp.exe \
VRL_SMOKE_DIR=/tmp/vrl-monitor-smoke \
bash monitor/test/docker-smoke.sh
```

The script uses the `vrl-monitor-test:weston` image; if it does not exist, it
builds it from `test/Dockerfile` (Ubuntu 26.04 only). Set
`VRL_SMOKE_KEEP=1` to leave the container and viewer running after the
assertions, which is useful for taking a screenshot. The smoke test uses a
privileged container because the KMS ioctls and `/dev/dxg` belong to the WSL
kernel; this is a test harness, not a shipping design.

`wslg-monitor status` checks the same prerequisites from the user distro and
expects WSLg to have published `/mnt/wslg/display-mode=monitor`.

## How monitor mode is selected

The only WSLg-facing switch is an environment key in `%USERPROFILE%\.wslgconfig`,
read by WSLGd's existing `[system-distro-env]` mechanism:

```ini
[system-distro-env]
WSLG_DISPLAY_MODE=monitor
```

Then run `wsl --shutdown` and start the distro again. WSLg must stay enabled
(`guiApplications=true`): its virtiofs `wslg` share is where the CPU fallback
puts gfxredir frames, and it is what makes the shared-memory device exist.
`WSLG_DISPLAY_MODE` is read only when WSLGd starts. Remove it and shut WSL
down to return to stock RAIL mode. `rail` is the default; an unknown value is
logged and treated as `rail`.

Once that is booted and the user distro has weaselway's session helpers:

```sh
wslg-monitor status
wslg-monitor start --session gnome   # or omit --session for weaselway's default
wslg-monitor view
wslg-monitor stop
```

`start` needs sudo for the transient systemd/PAM session just like
`ww-start-session`; `stop` ends the guest session, while the viewer window
can be closed separately. `view` accepts viewer arguments after `--`.

### Preparing the guest desktop environment

`wslg-monitor` deliberately stops at the WSLg boundary: it does not build or
install a desktop into a distro.  The authenticated session plumbing expected
by `start` and `view` is upstream weaselway's user-distro setup:
[distro/README.md](https://github.com/weaselway/weaselway/blob/main/distro/README.md),
whose `install.py --desktop gnome` builds/installs the patched Mesa and mutter,
weaselwayd as a user service, the ww-start-session/ww-start-viewer scripts,
and the logind/PAM session configuration. The initial verification imported
a disposable GNOME distro from the already-tested, patched container image
and installed the same files from the weaselway git clone (see below). The
full installer was run later in the same disposable distro; see "Full
distro/install.py run in monitor mode".

### End-to-end user-distro flow (2026-12-26)

- `docker export vrl-desk-gnome` was imported with `wsl --import` as
  `VRL-WSLg-GNOME` (systemd enabled, default user `vrl`).
- Installed the upstream `ww-start-session`/`ww-start-viewer` helpers,
  `/etc/environment.d/10-weaselway.conf`, `WEASELWAY_DEFAULT_SESSION=gnome`,
  the viewer at `/opt/weaselway/viewer`, `/etc/systemd/user/weaselwayd.service`
  (globally enabled, `ConditionUser=vrl`), the dxgdrm/uinput udev rules, the
  `vrl` groups, and mounted the wslg virtiofs share with a
  `/mnt/wslg-shared-memory` symlink.
- After a distro restart (so the systemd user manager read the environment.d
  files), `wslg-monitor status` passed.
- `wslg-monitor start --session gnome` started `gnome-shell --mode=user` in
  the logind/PAM session and the `weaselwayd` user service. `wslg-monitor
  view` connected the viewer; the weaselwayd journal logged `rdp: client
  connected`, `VAIL: the client takes the compositor's buffers` and
  `frames go to the client's textures (1280x768)`.
- `wslg-monitor stop` ended the session (`gnome-shell` gone, session unit
  inactive); a second `start` / `view` cycle reconnected successfully.

The setup script is `artifacts/user-distro/setup-weaselway-user-distro.sh` in
the VRL workspace. This is a hand-configured disposable test distro, not the
upstream installer's full installed-user-distro path yet.

### Full distro/install.py run in monitor mode (2026-12-26)

After the manual path above, we ran the real upstream installer in
`VRL-WSLg-GNOME`:

```sh
python3 distro/install.py --desktop gnome --no-flatpak --no-bluetooth --quick-build
```

The modified fork printed `WSLg monitor mode is active: ...`, rebuilt mutter
50.1 and Mesa 26.2.4 with the `+weaselway1` versions installed, built and
installed weaselwayd, installed dxgdrm and the viewer, installed the
ww-* helpers/environment/units, and reached `Done. Restart WSL...`.
After `wsl --shutdown` and starting only `VRL-WSLg-GNOME`, the prep unit was
active, `/mnt/wslg/display-mode` was `monitor`, `wslg-monitor status` passed,
`wslg-monitor start --session gnome` and `view` connected, and the journal
showed 1280x768 frames over VAIL.

This run needed local test-harness workarounds, not upstream changes:

- GitHub TCP is blocked from this WSL network. The test used a reachable
  mirror (`ghproxy.net`) via a test-only `sitecustomize.py` URL rewrite and
  git `insteadOf`, and an archive of the exact Mesa `a172baf...` commit
  because the mirror's git fetch stalled; a local wrapper supplied that
  archive as a temporary commit in `MESA_REVS`. The archive-derived repo
  needed `git add -f` to include `.gitignore`d `subprojects/packagefiles`.
- The imported container had a hand-built Mesa overlay in `/usr/local`
  outside dpkg. It was moved to `/root/vrl-local-mesa-overlay.bak` because
  dpkg-shlibdeps correctly refused a library with no owning package.

So the installer logic is now exercised in monitor mode with the patched
packages it itself built, but not yet on a completely pristine Ubuntu image
with direct GitHub access.

### Repeatable boot: weaselway-prep.service (2026-12-26)

The setup script now also installs upstream `libexec/prep-session.sh` as
`/opt/weaselway/libexec/prep-session.sh` and enables a
`weaselway-prep.service` with `DXGDRM_ROOT=/opt/weaselway/dxgdrm` (the dxgdrm
v1.7.0 tar for the running kernel is unpacked there). The unit runs the
upstream prep once per boot: load dxgdrm with `modprobe -d` if needed, trigger
DRM udev, load evdev/uinput/vhci_hcd, take `/tmp/.X11-unix`, mount the `wslg`
virtiofs share at `/run/wsl/virtiofs-mounts/weaselway-wslg`, and point
`/mnt/wslg-shared-memory` at it. `kmod` is installed in the distro for
`modprobe`; the earlier manual `vrl-wslg` mount path is superseded.

Cold-boot test: `wsl --shutdown`, then `wsl -d VRL-WSLg-GNOME -- echo booted`.
Only `VRL-WSLg-GNOME` was started (`Ubuntu-26.04` remained `Stopped`). After the
boot, `systemctl is-active weaselway-prep.service` was `active` with
`ExecMainStatus=0`, `/mnt/wslg/display-mode` was `monitor`, `wslg-monitor
status` reported all prerequisites present, and `weaselwayd` was already
running. `wslg-monitor start --session gnome` / `view` connected a viewer
again (VAIL frames in the journal). No manual modprobe, mount, or setup was
used. `weaselway-session` and the viewer still need the explicit `start` /
`view` commands; this unit covers the boot prerequisites only.

### Different resolutions and refresh rates (2026-12-26)

In the same disposable GNOME distro, `wslg-monitor view -- /sdl-windows:2`
opened two viewer windows. One window was put on the 1920x1080 @ 120 Hz
Windows monitor and resized to 1280x720; the other is on the 1280x1024 @ 75 Hz
monitor and was resized to 1024x768. The client areas are 16x39 pixels smaller
than the outer window, so weaselwayd received:

```text
client wants monitor 0 at 1008x729+0+0
client wants monitor 1 at 1264x681+1008+0
the client's monitor 0 runs at 75.025 Hz
the client's monitor 1 runs at 120.001 Hz
```

Checks:

- `modetest -M dxgdrm -p`: CRTC 42 `1008x729 75.02`, CRTC 50 `1264x681 120.00`.
- GNOME Mutter `DisplayConfig.GetCurrentState`: `Virtual-1 1008x729@75.025`,
  `Virtual-2 1264x681@120.001`.
- The same weaselwayd journal shows both outputs in the compositor layout at
  `0,0` and `1008,0`, with their separate sizes.

So two simultaneous dxgdrm outputs with different resolutions and different
refresh rates reached the patched GNOME/mutter session and the VAIL viewer.

### Manifest-driven Docker desktop lab

The earlier container lab is now driven by one parameterized launcher,
[desktop-lab.ps1](desktop-lab.ps1), instead of per-desktop code in the switch
script. Each desktop has one manifest in `desktops/`:

- `container`, `kind` (`script` or `systemd-user`), `viewer_log_dir`, and the
  container environment;
- for the script desktops, the complete start script lines (moved from the old
  `vrl-start-*` files) plus their extra `docker exec -e` environment;
- for GNOME, the session user, session/weaselwayd environment and the
  weaselwayd command.

```powershell
powershell -NoProfile -ExecutionPolicy Bypass -File wslg\monitor\desktop-lab.ps1 -List
powershell -NoProfile -ExecutionPolicy Bypass -File wslg\monitor\desktop-lab.ps1 sway -NoViewer
powershell -NoProfile -ExecutionPolicy Bypass -File wslg\monitor\desktop-lab.ps1 gnome
```

The launcher reads the manifests, stops all lab containers and any previous
viewer, starts the chosen container, launches its session, waits for
weaselwayd's `a compositor took over the display` log line, and launches the
viewer over vsock + VAIL. Tested after stopping the WSL user-distro flow:
`sway -NoViewer` started Sway through the manifest, then `gnome` started the
Docker GNOME session and the viewer (title
`FreeRDP: vsock://<VM-ID>:33890`) connected. `artifacts/desktops/switch.ps1`
is now a compatibility wrapper for the same launcher.

### Desktop acceptance in the WSL user distro (2026-12-26)

The following checks were run inside `VRL-WSLg-GNOME` with the real
`wslg-monitor start/view` session:

- **Chinese text:** installed `fonts-noto-cjk`; `fc-list :lang=zh` lists 30
  faces. A headless `pango-view --language=zh-cn` sample rendered the Chinese
  sentence to `artifacts/user-distro/font-zh.png` (981x83) instead of tofu.
- **Audio:** installed weaselway's
  `/etc/pipewire/pipewire.conf.d/10-weaselway-rdp-audio.conf` and restarted
  PipeWire/WirePlumber. weaselwayd logged `audio: playback connected to
  127.0.0.1:4711` and `audio: capture connected to 127.0.0.1:4712`. Played a
  3-second 440 Hz stereo tone into `weaselway_rdp_sink` with `pw-play`, while
  a second simple-protocol client recorded port 4711. The captured 44.1 kHz
  S16LE stereo stream had a 3.000-second active span, peak 9830 and about
  440.7 Hz — the guest PipeWire → weaselwayd audio path carries the tone.
  A Windows-side WASAPI loopback recorder on the default speaker then
  captured the same test: its dominant FFT frequency was 440.0 Hz (top lines
  440.0/440.2), the 440±5 Hz band peak was 903.7 against 167.0 in the
  500–600 Hz band, and a no-tone baseline on the same device was all zeros.
  This confirms the tone reaches the Windows default audio output endpoint.
- **Clipboard (both directions):** after enabling the clipboard debug category
  on weaselwayd, a 43-byte `wl-copy` text from the GNOME session appeared in
  the Windows clipboard (`... go to the client`). With the viewer window not
  foreground, Windows → guest did not announce (the foreground window was the
  DSH chat); SDL3's Windows clipboard events are known to require a focused
  window ([SDL#12430](https://github.com/libsdl-org/SDL/issues/12430)). After
  permission was granted, the viewer window was focused with
  `SetForegroundWindow`, the Windows clipboard was set, and `wl-paste` returned
  that text unchanged. The DSH window was then restored as foreground and the
  original clipboard text was put back. Both directions are therefore verified
  **while the viewer window is focused**; unfocused Windows → guest is a known
  SDL limitation. The debug drop-in was removed afterwards.
- **Resize and reconnect:** the two-monitor test already proved live window
  size changes reach GNOME; `wslg-monitor view` reconnect after stop/start
  and after weaselwayd restarts was exercised several times.
- **Wheel:** with the viewer focused, the Windows cursor was put at the window
  center and one wheel tick down and up was injected with `mouse_event`.
  `evtest` on the "Weaselway pointer" device logged `REL_WHEEL_HI_RES` +120
  then -120 and `REL_WHEEL` +1 then -1. Cursor and the DSH foreground window
  were restored afterward.
- **Touch/touchpad path:** with the viewer focused, the Windows synthetic
  touch API `CreateSyntheticPointerDevice`/`InjectSyntheticPointerInput`
  injected one down→move→up contact. `evtest /dev/input/event2` on
  "Weaselway touchpad" logged tracking ID 2, ABS_MT_POSITION_X 3002→3021,
  ABS_MT_POSITION_Y 1940→1961, BTN_TOUCH 1→0, BTN_TOOL_FINGER 1→0. This
  confirms Windows touch → viewer → FreeRDP MS-RDPEI → weaselwayd → uinput
  touchpad. (The older `InjectTouchInput` API returned 87 on this Windows
  build.) A fullscreen Gtk3 observer did not receive a GDK touch event; it
  saw one button click, consistent with SDL's touch-to-mouse emulation. So
  the contact path is verified, but touchscreen gestures/tap semantics were
  not fully validated. Log: `artifacts/user-distro/touch-evtest.log`.

## Design notes and safety rails

- **Do not use `/dev/tty1` as the display.** WSL has VT nodes but no visible
  seat output. A full display needs a KMS device with connector/CRTC/planes;
  that is dxgdrm. The unrelated `/dev/dri/card0` (`vgem`) is not the display.
- **Match the kernel.** dxgdrm is an out-of-tree module tied to the exact
  WSL kernel release and compiler. Load it from the distro's own disk
  (`modprobe -d <root>`), never through WSL's `/lib/modules` overlay, and
  never `--force-modversion`. After a WSL kernel update, use a matching
  build or return to rail mode.
- **Keep RAIL as the default.** The WSLg RAIL/VAIL path and
  `WSL2_WESTON_SHELL_DESKTOP` are untouched. Monitor mode wins only when
  explicitly selected and starts no Weston or WSLg RDP client.
- **No hidden VAIL dependency in the first path.** The CPU smoke test passes
  the viewer option that disables GPU texture sharing. dxgdrm's normal KMS
  and namespace/fence interface is enough for this path. Do not make
  kernel-kprobe-based host resource sharing a prerequisite for boot.

## Licensing

WSLg itself remains MIT. `vendor/weaselwayd` is MIT, `vendor/dxgdrm` is
GPL-2.0, and the Windows viewer is Apache-2.0. See `vendor/UPSTREAM.md` and
the license files in each directory.

## Private monitor-mode system distro (2026-12-26)

The installed WSLg system image (`C:\Program Files\WSL\system.vhd`) was copied
to the workspace, a writable ext4 loop copy was made, and the patched WSLGd
was rebuilt from `WSLGd/` inside that Azure Linux rootfs (clang/meson via
tdnf; WinPR 2.4 headers and libs from the image). The image had zero free
blocks, so in the private copy only the unneeded `/usr/share/doc` and locale
files were removed to fit the stripped 142,776-byte `/usr/bin/WSLGd`. The
original image is kept at `artifacts/wslg-system/system-orig.vhd`.

Two config files select it:

```ini
# %USERPROFILE%\.wslconfig
[wsl2]
swap=4GB
systemDistro=D:/Projects/VRL-VirtualRealityLinux/artifacts/wslg-system/system-monitor.vhd

# %USERPROFILE%\.wslgconfig
[system-distro-env]
WSLG_DISPLAY_MODE=monitor
```

(In WSL 3.0.5.0 the forward-slash `systemDistro` path was required; a
backslash path or a double-backslash path failed.) After `wsl --shutdown` and
restart, `/mnt/wslg/display-mode` reads `monitor`. After reloading dxgdrm,
installing `/etc/udev/rules.d/99-dxgdrm.rules` from the module archive and
mounting `-t virtiofs -o dax wslg /run/wsl/virtiofs-mounts/vrl-wslg`, the
in-user-distro command `wslg-monitor status` reported all prerequisites ok.
The main Ubuntu-26.04 distro has no weaselway helpers, so the start flow there
stops with `ww-start-session` not on PATH; the real flow was then run in the
disposable prepared user distro described above.

To return to stock RAIL WSLg, restore the saved `wslconfig.before` (and remove
`WSLG_DISPLAY_MODE` from `.wslgconfig`), then `wsl --shutdown`. The copies
of both pre-change config files are in `artifacts/wslg-system/`.

## Fresh rebuild from upstream `wslg/Dockerfile` (2026-12-26)

The monitor-mode system image was also rebuilt end-to-end from the current
upstream Dockerfile rather than only patching the downloaded image:

- Context: `git archive HEAD` of the wslg branch at `9fe19fc` (LF checkout),
  plus the five vendor source trees. The exact vendor commits put into
  `/etc/versions.txt` were DirectX-Headers `cf123266…`, FreeRDP
  `f31f15e7…`, Mesa `be4f7fb6…`, PulseAudio `c33051f2…`, weston
  `7fbf6931…`.
- Build args: `WSLG_VERSION=1.0.80-Beta23` (upstream
  `devops/get-nuget-version.sh -Beta`), `WSLG_COMMIT=9fe19fc6…`,
  `WSLG_ARCH=x86_64` and the five vendor commits.
- `docker build -f Dockerfile` completed all 88 steps (Mesa, PulseAudio,
  FreeRDP, rdpapplist, weston 9.0/wslgd, WSLGd with the monitor change,
  runtime image). Image: `wslg-official-monitor:20261226`, ID
  `sha256:f66e46f69e61…`, 696,886,535 bytes.
- Exported with `docker export` and converted with upstream's pinned
  `tar2ext4@v0.13.0 -vhd` to
  `artifacts/wslg-official-build/system-official-monitor.vhd`
  (774,550,016 bytes, SHA-256
  `05A1F972AF18B9A6369FAA7A5DF9A0ACC36C9FFB6AC7D2EEF17FCD6A8F67C8C1`).
- `.wslconfig` `systemDistro` now points at that VHD (the previous
  hand-adapted `system-monitor.vhd` is still there for rollback). After
  `wsl --shutdown` and booting only `VRL-WSLg-GNOME`:
  `/mnt/wslg/display-mode=monitor`, `weaselway-prep` active,
  `wslg-monitor status` passed, `start --session gnome` / `view` brought up
  GNOME and VAIL at 1280x768.

Archive-only adaptations (not upstream code changes): the GitLab Mesa tag
archive returned an Anubis bot challenge, so the official
`mesa-23.1.0.tar.xz` from archive.mesa3d.org was used (SHA-256
`a9dde3c7…` matches the release note); GitHub archives have no `.git`, so
PulseAudio's `git-version-gen` needed a `.tarball-version` file (`17.0`,
matching NEWS). Build helpers are under `artifacts/wslg-official-build/`.

## Final host state and recovery (2026-12-26)

- WSLg is booted from the fresh **`system-official-monitor.vhd`** in
  **monitor mode**; the earlier hand-adapted `system-monitor.vhd` remains a
  rollback. The active configuration is saved as
  `artifacts/wslg-system/wslconfig.monitor` and `wslgconfig.monitor`; the
  untouched pre-change copies are `*.before`.
- The active user distro is **`VRL-WSLg-GNOME`**, imported from the patched
  GNOME container. It runs `gnome-shell` in the logind/PAM session and the
  `weaselwayd` user service; the Windows viewer is connected over vsock + VAIL.
- The main Ubuntu-26.04 distro still has no desktop. The Docker desktop-lab
  containers are stopped and preserved for the manifest launcher.
- The disposable distro has `weaselway-prep.service` enabled: after a
  `wsl --shutdown`, starting `VRL-WSLg-GNOME` loads dxgdrm, triggers udev,
  mounts the wslg share and sets the shared-memory link automatically (cold
  boot verified with `Ubuntu-26.04` stopped). `wslg-monitor start` / `view`
  remain explicit; if the unit is missing, rerun
  `artifacts/user-distro/setup-weaselway-user-distro.sh` once.
- To return to stock RAIL WSLg: restore `wslconfig.before`, clear
  `WSLG_DISPLAY_MODE` from `.wslgconfig`, then `wsl --shutdown`.
- To remove the disposable user distro after finishing:
  `wsl --terminate VRL-WSLg-GNOME` then `wsl --unregister VRL-WSLg-GNOME`.
  Its import directory is under `artifacts/user-distro/`. The 3.6 GB export
  tar was removed after the successful import; rebuild it from the preserved
  Docker rootfs with `docker export -o vrl-gnome-rootfs.tar vrl-desk-gnome`
  if a re-import is ever needed.

## Validation still outstanding (2026-12-26)

- **HDR:** cannot be exercised on this host. Windows `dxdiag` reports
  `HDR Support: Not Supported` and `Monitor Capabilities: HDR Not Supported`
  for both connected monitors. The dxgdrm connector does expose an
  `HDR_OUTPUT_METADATA` DRM property, but the Windows display capability is
  missing, so no HDR runtime path was tested. Evidence:
  `artifacts/user-distro/dxdiag-hdr-evidence.txt`.
- **niri:** Ubuntu 26.04 has no niri package (`apt-cache show niri` returns
  `E: No packages found`), and niri is not installed in the disposable
  distro. No niri run was made; see `distro/README.md` in weaselway for the
  distributions that provide it.
