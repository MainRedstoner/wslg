# Initial comparison benchmark (2026-12-26)

This is a first, noisy sample set, not a statistically controlled benchmark.
Read the caveats before using the numbers. The method and the planned repeats
are in `BENCHMARK-PLAN.md`.

## Host and workload

- AMD Ryzen 7 5700X (8C/16T), 64 GB RAM, NVIDIA RTX 3080 10 GB (driver 617.42)
- WSL 3.0.5.0, kernel `6.18.58.1-microsoft-standard-WSL2`, WSLg 1.0.79
- Workload: `weston-simple-egl -f -o` (opaque fullscreen spinning triangle),
  started in the Wayland session, left running 30 s, with no input.
- CPU: 20 s `/proc` sample while the workload was in steady state; VM CPU from
  `/proc/stat` (sum of all CPUs), per-process utime+stime, USER_HZ = 100.
- Weaselway stats: the 5 s `weaselwayd: output 0: N frame(s)...` journal line.

## Results

| Configuration | App FPS | weaselwayd 5 s line | VM busy CPU (20 s) | gnome-shell CPU | weaselwayd CPU | app CPU |
|---|---:|---|---:|---:|---:|---:|
| Monitor mode, GNOME + weaselwayd, 1280x768 | 119.0–120.2 | 600 frames/5 s, 0.81–0.85 ms, 75% | 7.10, 7.30 s | 3.19, 2.19 s | 1.19, 1.70 s | 0.82, 0.94 s |
| Upstream-style weaselway, stock WSLg rail, GNOME 1280x768 | not captured line-buffered; weaselwayd says 120 | 600 frames/5 s, 0.76–0.97 ms, 100% | 7.88 s | 2.20 s | 1.69 s | 0.92 s |
| Stock WSLg rail, default Ubuntu, same EGL client | 60.6–61.6 | n/a | 4.51, 7.21 s | n/a | n/a | 3.28, 4.84 s |

The monitor runs came from two valid 20 s samples (`bench-monitor-cpu.txt`,
`bench-monitor-cpu-run3.txt`). The upstream-style weaselway rail came from one
sample (`bench-rail-weaselway-cpu.txt`). The stock-WSLg values came from two
samples after the VRL distro was fully stopped (`bench-stock-wslg-cpu-clean*.txt`).
An earlier stock run with an idle VRL GNOME still running and a monitor
sample taken after the workload ended were excluded.

In both weaselway configurations, `weston-simple-egl` reported 119–120 fps and
weaselwayd's steady-state line was 600 frames per 5 s over VAIL. Thus the
120 Hz result is not unique to monitor mode. The stock-WSLg run reached about
61 fps with the same client; WSLg's Weston fullscreen output likely covered a
different number of pixels, which was not captured.

VM CPU was not cleanly separated:

- monitor: 7.10 and 7.30 busy CPU-seconds per 20 s (2.2–2.3% of all 16 CPUs)
- upstream-style weaselway under stock WSLg: 7.88 s (2.5%)
- stock WSLg: 7.21 s on the first post-boot sample, 4.51 s on the repeat.
  The first sample may include cold-start/WSLg activity; do not quote one as
  representative without repeats.

At ~120 fps over 20 s, monitor mode's 7.1–7.3 busy CPU-seconds is roughly
3.0 ms of VM CPU per presented frame; stock WSLg's 4.5–7.2 s at ~61 fps is
roughly 3.7–5.9 ms per frame. This is an arithmetic observation from noisy
samples, not a proven efficiency difference.

## Missing / next

- Repeat each configuration at least 3x; this run had 2 monitor samples,
  1 upstream-style rail sample and 2 stock samples, with visible variance.
- Capture Windows viewer CPU and window bounds for stock WSLg.
- Use a matched 1280x768 stock-WSLg window, and report frame pacing/latency
  rather than only average FPS.
