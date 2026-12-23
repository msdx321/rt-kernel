#!/usr/bin/env bash
set -euo pipefail
cd /workspace
source scripts/source.sh
source scripts/thor.sh
action=$1
jobs=${JOBS:-$(nproc)}
[[ $jobs =~ ^[1-9][0-9]*$ ]] || { echo "Invalid JOBS=$jobs" >&2; exit 2; }

# Rebuild the sources recorded in a package's build-info instead of the latest.
REVISION=${REVISION:-} PATCHES=${PATCHES:-}
case $2:${REVISION:+revision}:${PATCHES:+patches} in
  *::|pi5:revision:|thor:revision:patches) ;;
  *) echo "Set REVISION for pi5, or REVISION and PATCHES for thor" >&2; exit 2 ;;
esac
[[ $REVISION$PATCHES =~ ^([0-9a-f]{40}){0,2}$ ]] || { echo "Use full commit IDs" >&2; exit 2; }

kmake() {
  make -s -C "$src" O="$build" -j"$jobs" LOCALVERSION= "${tools[@]}" "$@"
}

# Print the settings that the resolved configuration does not have. Later
# fragments override earlier ones, as in merge_config.sh.
unmet_settings() {
  awk '
    /^CONFIG_[A-Za-z0-9_]+=/ {
      name = substr($0, 1, index($0, "=") - 1)
      value = substr($0, index($0, "=") + 1)
    }
    /^# CONFIG_[A-Za-z0-9_]+ is not set$/ { name = $2; value = "n" }
    name == "" { next }
    FILENAME == ARGV[1] { actual[name] = value }
    FILENAME != ARGV[1] { wanted[name] = value }
    { name = "" }
    END {
      for (name in wanted) {
        got = name in actual ? actual[name] : "n"
        if (got != wanted[name]) print name ": wanted " wanted[name] ", got " got
      }
    }' "$@" | sort
}

build_board() (
  local board=$1 src=/workspace/source/$1 build=/workspace/build/$1/linux
  local repo=https://github.com/raspberrypi/linux.git flavor=raspi-realtime dist=resolute
  local tools=(CC="ccache clang" HOSTCC="ccache clang" HOSTCXX="ccache clang++")
  local series branch revision dtb defconfig version release pkgversion rt='' abi patches vendor=()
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
    thor)
      defconfig=defconfig
      # NVIDIA's boot scripts look for -rt in the release, for example to select
      # the performance governor.
      flavor=tegra-rt
      dist=noble
      prepare_thor ;;
    *) exit 2 ;;
  esac

  version=$(kmake kernelversion)
  [[ -n $REVISION || $version == "$series" || ${version%.*} == "$series" ]] || { echo "Unexpected $branch version $version" >&2; exit 1; }
  # Give every build a new ABI so it installs next to the running kernel.
  mkdir -p "/workspace/out/$board"
  abi=$(find "/workspace/out/$board" -name "linux-image-$version-*-${flavor}_*.deb" |
    sed -E 's|.*/linux-image-[0-9.]+-([0-9]+)-.*|\1|' | sort -n | tail -n 1)
  abi=$((${abi:-1000} + 1))
  release=$version-$abi-$flavor
  pkgversion=$version$rt+git${revision:0:12}-$abi
  echo "Building $board $release from $branch ($revision)"
  cd "$build"
  local required=(/workspace/config/lime.config "/workspace/config/$board.config")
  local extra=/workspace/config/$board.local.config
  [[ ! -f $extra ]] || required+=("$extra")
  "$src/scripts/kconfig/merge_config.sh" -m "$src/arch/arm64/configs/$defconfig" "${vendor[@]}" "${required[@]}"
  "$src/scripts/config" --set-str LOCALVERSION "-$abi-$flavor"
  kmake olddefconfig
  if [[ $action == nconfig ]]; then
    # The next build merges the fragments again, so save the changes as one.
    local changes=out/$board/nconfig.config
    cp .config nconfig.base
    kmake nconfig
    "$src/scripts/diffconfig" -m nconfig.base .config > "/workspace/$changes"
    if [[ -s /workspace/$changes ]]; then
      cat "/workspace/$changes"
      echo "Saved to $changes. Add the settings to keep to config/$board.local.config."
    else
      echo "No changes"
    fi
    exit 0
  fi
  # kernelrelease reads auto.conf, which still has the previous build's ABI.
  kmake syncconfig
  local unmet
  unmet=$(unmet_settings .config "${required[@]}")
  if [[ -n $unmet ]]; then
    printf 'Kconfig did not accept these settings for %s:\n%s\n' "$board" "$unmet" >&2
    exit 1
  fi
  [[ $(kmake kernelrelease) == "$release" ]] || { echo "Invalid kernel release" >&2; exit 1; }
  cp .config "/workspace/out/$board/config-$release"
  [[ $action == build ]] || exit 0

  export KDEB_PKGVERSION="$pkgversion" KDEB_CHANGELOG_DIST="$dist" KDEB_COMPRESS=zstd
  if [[ $board == thor ]]; then
    # Skip the check for an arm64 libssl-dev, which this configuration never links.
    kmake DPKG_FLAGS=-d bindeb-pkg
    build_thor_modules
    /workspace/scripts/package-thor.sh "$release" "$pkgversion" "$branch" "$revision" "$patches"
  else
    kmake bindeb-pkg
    /workspace/scripts/package.sh "$board" "$release" "$pkgversion" "$dtb" "$branch" "$revision"
  fi
  # The finished packages are in out/. Drop kbuild's intermediate ones.
  rm -f ../linux-*_arm64.{deb,buildinfo,changes}
)

if [[ $2 == all ]]; then
  build_board pi4
  build_board pi5
else
  build_board "$2"
fi
