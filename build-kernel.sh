#!/usr/bin/env bash

set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
COMPOSE=(docker compose -f "$ROOT_DIR/compose.yaml")
SERVICE="pi5-kernel"

usage() {
  cat <<'EOF'
Usage:
  ./build-kernel.sh shell
  ./build-kernel.sh nconfig <base-config> <generated-config>
  ./build-kernel.sh build <config>
EOF
}

run_in_container() {
  "${COMPOSE[@]}" run --rm "$SERVICE" bash -lc "$1"
}

require_config() {
  local config_name="$1"
  if [[ ! -f "$ROOT_DIR/config/$config_name" ]]; then
    printf 'Missing config file: %s\n' "$ROOT_DIR/config/$config_name" >&2
    exit 1
  fi
}

container_prelude() {
  cat <<EOF
set -euo pipefail
SOURCE_DIR="/workspace/source/linux"
BUILD_DIR="\${KBUILD_OUTPUT:-/workspace/build}"
if [[ ! -f "\$SOURCE_DIR/Makefile" ]]; then
  printf "Kernel source is missing under %s\n" "\$SOURCE_DIR" >&2
  printf "Populate that directory inside the kernel source volume before running this command.\n" >&2
  exit 1
fi
mkdir -p "\$BUILD_DIR" /workspace/config /workspace/out "\$CCACHE_DIR"
export MAKEFLAGS="-j\$(nproc)"
kmake() {
  make -C "\$SOURCE_DIR" O="\$BUILD_DIR" \\
    LLVM="\${LLVM:-1}" \\
    LLVM_IAS="\${LLVM_IAS:-1}" \\
    CC="ccache clang" \\
    HOSTCC="ccache clang" \\
    HOSTCXX="ccache clang++" \\
    "\$@"
}
EOF
}

nconfig_cmd() {
  local base_config="$1"
  local generated_config="$2"
  cat <<EOF
$(container_prelude)
cp "/workspace/config/$base_config" "\$BUILD_DIR/.config"
kmake olddefconfig
kmake nconfig
cp "\$BUILD_DIR/.config" "/workspace/config/$generated_config"
EOF
}

build_cmd() {
  local config_name="$1"
  cat <<EOF
$(container_prelude)
cp "/workspace/config/$config_name" "\$BUILD_DIR/.config"
kmake olddefconfig
kmake bindeb-pkg
cp "\$BUILD_DIR/.config" "/workspace/config/$config_name"
find /workspace -maxdepth 1 -type f \\
  \\( -name \"*.deb\" -o -name \"*.buildinfo\" -o -name \"*.changes\" \\) \\
  -exec mv -f {} /workspace/out/ \\;
EOF
}

case "${1:-}" in
  shell)
    exec "${COMPOSE[@]}" run --rm "$SERVICE"
    ;;
  nconfig)
    [[ $# -eq 3 ]] || {
      usage >&2
      exit 1
    }
    require_config "$2"
    run_in_container "$(nconfig_cmd "$2" "$3")"
    ;;
  build)
    [[ $# -eq 2 ]] || {
      usage >&2
      exit 1
    }
    require_config "$2"
    run_in_container "$(build_cmd "$2")"
    ;;
  *)
    usage >&2
    exit 1
    ;;
esac
