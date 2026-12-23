FROM ubuntu:24.04

ARG DEBIAN_FRONTEND=noninteractive

RUN apt-get update && apt-get install -y --no-install-recommends \
    build-essential git ca-certificates curl jq \
    bc bison flex rsync device-tree-compiler \
    libssl-dev libelf-dev libncurses-dev libdw-dev \
    libcap-dev libbfd-dev \
    libtraceevent-dev \
    dwarves pahole \
    fakeroot dpkg-dev debhelper \
    python3 \
    gcc-aarch64-linux-gnu binutils-aarch64-linux-gnu \
    ccache \
    zstd xz-utils tar \
    cpio kmod util-linux \
    clang lld llvm llvm-dev \
  # Cross-compiled header packages rebuild their tools for the target.
  && if [ "$(dpkg --print-architecture)" != arm64 ]; then \
    apt-get install -y --no-install-recommends libc6-dev-arm64-cross; \
  fi \
  && rm -rf /var/lib/apt/lists/*

WORKDIR /workspace

COPY scripts/ scripts/

ENV ARCH=arm64 \
    CROSS_COMPILE=aarch64-linux-gnu- \
    LLVM=1 \
    LLVM_IAS=1

CMD ["/bin/bash"]
