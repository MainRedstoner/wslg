# CPU-only smoke-test image for the WSLg monitor-mode transport.
#
# It deliberately does NOT contain GNOME, a display manager, or the patched
# Mesa.  Weston runs with its pixman (CPU) renderer on dxgdrm, and
# weaselwayd reads the frames back with Mesa's kms_swrast/llvmpipe driver.
# This proves the KMS -> presenter -> RDP -> Windows viewer path without
# installing a desktop into the WSL distro.
FROM ubuntu:26.04

ENV DEBIAN_FRONTEND=noninteractive

RUN apt-get update && apt-get install -y --no-install-recommends \
        build-essential ca-certificates pkg-config \
        libegl-dev libgles-dev libgbm-dev libdrm-dev libegl-mesa0 \
        libgl1-mesa-dri libgbm1 libgles2 \
        freerdp3-dev libfreerdp-server3-3 libwinpr3-dev \
        libglib2.0-dev libpng-dev libwayland-dev wayland-protocols \
        weston \
    && rm -rf /var/lib/apt/lists/*

# Build context is wslg/monitor (the directory holding vendor/).
COPY vendor/weaselwayd /src/weaselwayd
COPY vendor/dxgdrm /src/dxgdrm
RUN make -C /src/weaselwayd -j"$(nproc)" DXGDRM_INCLUDE=/src/dxgdrm weaselwayd

# weston's DRM backend, pixman renderer, and the software Mesa drivers.
CMD ["sleep", "infinity"]
