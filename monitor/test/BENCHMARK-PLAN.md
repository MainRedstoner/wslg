# Comparison benchmark plan (not run yet)

Initial measurements are in `BENCHMARK-RESULTS-2026-12-26.md` (noisy, single
samples; repeats still needed).

The user was using the foreground desktop during this round, and a stock-WSLg
run needs `wsl --shutdown` + config changes. Nothing below was run or claimed
as a result yet. Start it only after the foreground is free.

## Three configurations

1. **weaselway, monitor mode (current)** — VRL-WSLg-GNOME, GNOME 50, dxgdrm
   KMS, weaselwayd, VAIL over the Windows viewer (`wslg-monitor start`/`view`).
2. **upstream-style weaselway** — the same distro after install.py with stock
   WSLg rail (no custom `systemDistro`, no monitor-mode env); start through
   `ww-start-session` / `ww-start-viewer`. This isolates the monitor-mode
   system-distro change from Weaselway itself.
3. **stock WSLg** — normal WSLg rail, the same graphical workload as a
   normal application window (not a full desktop). This is the baseline WSLg
   itself offers; note in the result that it is not a like-for-like window
   manager/compositor comparison.

Record `wsl --version`, kernel, WSLg system VHD identity, GPU,
`/mnt/wslg/display-mode`, viewer version, and all configs with each run.

## Controlled setup

- One 1920x1080 @ 120 Hz Windows monitor, 1280x768 window, 100% scale,
  HDR off, AC power; close other GPU/video apps.
- Same viewer (`sdl-freerdp.exe` v1.9.0) and same rendering app for each run,
  e.g. a small continuous EGL/GLES animation (weston-simple-egl or an
  equivalent), started only after a 10 s warmup.
- 60 s sampling after warmup; do not move, resize, or interact during the
  sample. Repeat each run three times and report median and range.
- Do not switch WSLg modes in the middle of a run; `wsl --shutdown` changes
  the configurations and must wait for permission.

## Metrics

- `weaselwayd` 5 s stats line: frames per interval, average readback ms,
  percentage of screen, and path (VAIL/compute/readback); strip a stable
  substring per run.
- Guest CPU: read `/proc/<pid>/stat` utime+stime (USER_HZ) for weaselwayd,
  gnome-shell/mutter (or Sway), and the render app; sample every 5 s; report
  CPU seconds per 60 s and percentage of one core (also note CPU time for
  the whole WSL VM if available).
- Windows CPU: `sdl-freerdp` `TotalProcessorTime` before/after (and
  `Get-Counter '\Process(sdl-freerdp)\% Processor Time'` if available).
- Memory: resident set of the same processes; optional stutter indicator
  from missing frames (weaselwayd reports the commits vs frames).
- For stock WSLg, record the same app's window CPU/present stats; if no
  clean FPS source exists, report CPU only and say so.

## Decision use

The output is a table per configuration and workload:

| config | fps (median) | weaselwayd CPU s | compositor CPU s | viewer CPU s | notes |
|---|---:|---:|---:|---:|---|

This is what can support or refute claims about CPU cost and latency. The
WebGPU/4K claims in the Weaselway article are the upstream author's
self-measurements and should not be used as our own results.

## Preliminary idle sample (not a comparison)

While the user was using the foreground (no interaction with the session), a
read-only 10 s `/proc` sample of the current monitor-mode GNOME desktop gave:
gnome-shell 0.03 CPU-seconds (0.3% of one core) and weaselwayd 0.06 CPU-seconds
(0.6% of one core) on a static screen. This is a sanity number only; it was
not compared with stock WSLg, has no workload, and is not a benchmark result.
