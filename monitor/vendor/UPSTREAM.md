# Vendored upstream sources

These directories are unmodified snapshots of the upstream projects that the
experimental monitor mode builds on. They are kept under `monitor/vendor` so
they are separate from WSLg's own MIT-licensed code.

| Directory | Upstream | Version / commit | License |
| --- | --- | --- | --- |
| `weaselwayd/` | https://github.com/weaselway/weaselway/tree/main/weaselwayd | v1.14.1, commit `da2b138f31781beff7953de7b68fefc98948a300` | MIT (`LICENSE.weaselway`) |
| `dxgdrm/` | https://github.com/weaselway/dxgdrm | v1.7.0, commit `067fdbb634389f020eef94cf06557d80e9b53096` | GPL-2.0 (`dxgdrm/LICENSE`) |

The dxgdrm kernel module is GPL-2.0 and is a separate program from the MIT
presenter. Do not copy code between the two directories without preserving
their license boundaries.

`weaselwayd/Makefile` has one local change: its default `DXGDRM_INCLUDE`
points at `../dxgdrm`, the location used by this vendor tree. Builds pass
`DXGDRM_INCLUDE` explicitly anyway.

The Windows viewer (`sdl-freerdp.exe`) is not committed here. It is a build of
https://github.com/weaselway/freerdp (Apache-2.0); the smoke test used the
`freerdp-amd64-v1.9.0.zip` release asset (SHA-256
`b727bb7a14a9aea1dfd200706494ed63f42d0e97b4d75ec0b05c291667a28562`).
