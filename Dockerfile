FROM ubuntu:24.04

ARG DEBIAN_FRONTEND=noninteractive

# Core build deps for Raspberry Pi kernel .deb builds
RUN apt-get update && apt-get install -y --no-install-recommends \
    build-essential git ca-certificates curl wget \
    bc bison flex rsync \
    libssl-dev libelf-dev libncurses-dev libdw-dev \
    libcap-dev libbfd-dev \
    libtraceevent-dev \
    dwarves pahole \
    fakeroot dpkg-dev \
    python3 \
    gcc-aarch64-linux-gnu binutils-aarch64-linux-gnu \
    ccache \
    zstd xz-utils tar \
    debhelper-compat cpio kmod \
    clang lld llvm llvm-dev \
  && rm -rf /var/lib/apt/lists/*

# A comfy place to work
WORKDIR /workspace

# Defaults you can override in your shell
ENV ARCH=arm64 \
    CROSS_COMPILE=aarch64-linux-gnu- \
    LLVM=1 \
    LLVM_IAS=1

# Start an interactive shell
CMD ["/bin/bash"]
