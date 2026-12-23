#!/usr/bin/env bash
set -euo pipefail
cd /workspace
source scripts/source.sh
action=$1
jobs=${JOBS:-$(nproc)}
[[ $jobs =~ ^[1-9][0-9]*$ ]] || { echo "Invalid JOBS=$jobs" >&2; exit 2; }

kmake() {
  make -s -C "$src" O="$build" -j"$jobs" LOCALVERSION= "${tools[@]}" "$@"
}

build_board() (
  local board=$1 src=/workspace/source/$1 build=/workspace/build/$1/linux
  local repo=https://github.com/raspberrypi/linux.git flavor=raspi-realtime dist=resolute
  local tools=(CC="ccache clang" HOSTCC="ccache clang" HOSTCXX="ccache clang++")
  local series branch revision dtb defconfig version release pkgversion rt='' abi
  mkdir -p "$build"
  exec 9>"$build/.lock"
  flock -n 9 || { echo "$board is already building" >&2; exit 1; }
  case $board in
    pi4)
      defconfig=bcm2711_defconfig
      dtb=bcm2711-rpi-4-b
      rt=+rt57
      prepare_pi4 ;;
    pi5)
      defconfig=bcm2712_defconfig
      dtb=bcm2712-rpi-5-b
      prepare_pi5 ;;
    *) exit 2 ;;
  esac

  version=$(kmake kernelversion)
  [[ ${version%.*} == "$series" ]] || { echo "Unexpected $branch version $version" >&2; exit 1; }
  # Give every build a new ABI so it installs next to the running kernel.
  mkdir -p "/workspace/out/$board"
  abi=$(find "/workspace/out/$board" -name "linux-image-$version-*-${flavor}_*.deb" |
    sed -E 's|.*/linux-image-[0-9.]+-([0-9]+)-.*|\1|' | sort -n | tail -n 1)
  abi=$((${abi:-1000} + 1))
  release=$version-$abi-$flavor
  pkgversion=$version$rt+git${revision:0:12}-$abi
  echo "Building $board $release from $branch ($revision)"
  cd "$build"
  local fragments=(/workspace/config/lime.config "/workspace/config/$board.config")
  local extra=/workspace/config/$board.local.config
  [[ ! -f $extra ]] || fragments+=("$extra")
  "$src/scripts/kconfig/merge_config.sh" -m "$src/arch/arm64/configs/$defconfig" "${fragments[@]}"
  "$src/scripts/config" --set-str LOCALVERSION "-$abi-$flavor"
  kmake olddefconfig
  if [[ $action == nconfig ]]; then
    kmake nconfig
  fi
  # kernelrelease reads auto.conf, which still has the previous build's ABI.
  kmake syncconfig
  local missing
  missing=$(grep -hE '^(CONFIG_|# CONFIG_.* is not set$)' "${fragments[@]:0:2}" | grep -Fxv -f .config || :)
  if [[ -n $missing ]]; then
    printf 'Missing required settings for %s:\n%s\n' "$board" "$missing" >&2
    exit 1
  fi
  [[ $(kmake kernelrelease) == "$release" ]] || { echo "Invalid kernel release" >&2; exit 1; }
  cp .config "/workspace/out/$board/config-$release"
  [[ $action == build ]] || exit 0

  export KDEB_PKGVERSION="$pkgversion" KDEB_CHANGELOG_DIST="$dist" KDEB_COMPRESS=zstd
  kmake bindeb-pkg
  /workspace/scripts/package.sh "$board" "$release" "$pkgversion" "$dtb" "$branch" "$revision"
)

if [[ $2 == all ]]; then
  build_board pi4
  build_board pi5
else
  build_board "$2"
fi
