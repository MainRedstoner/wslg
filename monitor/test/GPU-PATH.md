# GPU d3d12 path in the Docker harness

This note records how the GPU path was reproduced on 2026-12-26 without
installing Mesa or a desktop in the WSL distro. It is a test recipe, not a
packaging solution.

Tested: WSL kernel `6.18.58.1-microsoft-standard-WSL2`, NVIDIA RTX 3080,
weaselway Mesa branch `mesa-26.2.8-wsl` at
`e707f5950798d1f3afe460f76bb91e5234446c45`.

## Build patched Mesa

Source: `https://github.com/weaselway/mesa`, branch `mesa-26.2.8-wsl`
(493 MiB checkout; was kept outside the WSLg repository under
`artifacts/upstream/mesa-src` in the VRL workspace).

An Ubuntu 26.04 builder container had, in addition to the packages in
`Dockerfile`, the development packages needed for a minimal d3d12 build:

```text
build-essential pkg-config meson ninja-build cmake
libegl-dev libgles-dev libgbm-dev libdrm-dev libglvnd-dev
directx-headers-dev
libglib2.0-dev libpng-dev libwayland-dev wayland-protocols
libwayland-egl-backend-dev
python3-mako python3-yaml python3-packaging
bison flex libexpat1-dev libudev-dev libelf-dev
spirv-tools spirv-tools-dev
libx11-dev libxext-dev libxrandr-dev libxfixes-dev libx11-xcb-dev
libxcb-dri2-0-dev libxcb-dri3-dev libxcb-glx0-dev libxcb-present-dev
libxcb-randr0-dev libxcb-shm0-dev libxcb-sync-dev libxcb-xfixes0-dev
libxcb-keysyms1-dev libxshmfence-dev libxkbcommon-dev libxkbcommon-x11-dev
```

(The list is what that container ended up with; it is not claimed minimal.)

The Meson configuration used:

```sh
meson setup /tmp/mesa-build /src-mesa \
  -Dbuildtype=release -Dplatforms=wayland,x11 \
  -Dgallium-drivers=d3d12 -Dgallium-d3d12-graphics=enabled \
  -Dgallium-d3d12-video=disabled -Dgallium-va=disabled \
  -Dvulkan-drivers= -Dllvm=disabled -Dglx=disabled \
  -Dgles1=disabled -Dgles2=enabled -Dtools= \
  -Dgallium-rusticl=false -Dteflon=false -Dintel-rt=disabled \
  -Dbuild-tests=false
ninja -C /tmp/mesa-build -j16
DESTDIR=/tmp/mesa-stage ninja -C /tmp/mesa-build install
```

`platforms=wayland,x11` matters here: it makes Mesa build its `dril` target
and install `dri/d3d12_dri.so -> libdril_dri.so`. The first build with only
`platforms=wayland` installed no loadable driver symlink.

The test container also had this extra alias, added while debugging:

```sh
ln -sf libdril_dri.so /usr/local/lib/x86_64-linux-gnu/dri/dxgdrm_dri.so
```

It was present when the GPU path succeeded, but necessity was not isolated.
The build uses `/usr/local`, so the test container also set
`LD_LIBRARY_PATH=/usr/local/lib/x86_64-linux-gnu:/usr/lib/wsl/lib`.
Do not install this over Mesa in the host distro without a package plan.

## Run the GPU container

The container was privileged and mounted **all** of `/usr/lib/wsl`, not just
`/usr/lib/wsl/lib`. `/usr/lib/wsl/drivers` is the Windows driver store that
DXCore/d3d12 needs. In our first attempt with only `/usr/lib/wsl/lib`, d3d12
screen creation failed. The host had `MESA_D3D12_DEFAULT_ADAPTER_NAME=NVIDIA`;
that variable was passed to the container too.

```sh
docker run -d --name vrl-gpu-test2 --network host --privileged \
  -v /dev/dri:/dev/dri -v /dev/dxg:/dev/dxg \
  -v /usr/lib/wsl:/usr/lib/wsl:ro \
  -v /run/wsl/virtiofs-mounts/vrl-wslg:/shm \
  -e XDG_RUNTIME_DIR=/run/user/0 \
  -e LD_LIBRARY_PATH=/usr/local/lib/x86_64-linux-gnu:/usr/lib/wsl/lib \
  -e GALLIUM_DRIVER=d3d12 -e MESA_D3D12_DEFAULT_ADAPTER_NAME=NVIDIA \
  vrl-test:mesa sleep infinity
```

Inside the container:

```sh
mkdir -p /run/user/0 && chmod 700 /run/user/0
weston --backend=drm-backend.so --drm-device=card1 --renderer=gl \
       --socket=wayland-vrl --no-config --continue-without-input \
       --log=/tmp/weston.log &

/src-weaselwayd/weaselwayd --tcp 33890 --shm /shm \
       --no-input --no-clipboard > /tmp/weasel.log 2>&1 &
```

Then from Windows PowerShell, use `test/start-viewer.ps1` with the same
`-LogDir`, port 33890 and WSL VM ID. It starts the viewer with `-sdl-vail`, so
the final transport is still the gfxredir shared-memory fallback.

Success indicators:

```text
# weston.log
GL renderer: D3D12 (NVIDIA GeForce RTX 3080)
Using GL renderer

# weasel.log
weaselwayd: GPU priority is high
weaselwayd: EGL 1.5, renderer: D3D12 (NVIDIA GeForce RTX 3080), OpenGL ES 3.1 Mesa 26.2.8
weaselwayd: the readback is a compute shader store
weaselwayd: output 0: 1 frame(s) for 1 commit(s) in 5 s, ... compute
```

The resulting viewer window is captured in
[`vrl-display-gpu-weston.png`](screenshots/vrl-display-gpu-weston.png).
