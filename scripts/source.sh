#!/usr/bin/env bash
# Sourced by build.sh. Source checkouts live in the per-board Docker cache.
# src, build, dtb, repo and series are local to build_board in build.sh.
# shellcheck disable=SC2154

# Download a pinned file into the source cache.
download() {
  local url=$1 sha256=$2 file=/workspace/source/${3:-${1##*/}}
  if ! sha256sum --status -c - <<<"$sha256  $file" 2>/dev/null; then
    curl -fsSL --retry 3 "$url" -o "$file.tmp"
    sha256sum -c - <<<"$sha256  $file.tmp"
    mv "$file.tmp" "$file"
  fi
}

checkout() {
  local revision=$1
  if [[ ! -d $src/.git ]]; then
    git init -q "$src"
    git -C "$src" remote add origin "$repo"
  fi
  if [[ $(git -C "$src" remote get-url origin) != "$repo" ]]; then
    echo "Unexpected source remote in $src" >&2
    exit 1
  fi
  if ! git -C "$src" cat-file -e "$revision^{commit}" 2>/dev/null; then
    git -C "$src" fetch --no-tags --depth=1 origin "$revision"
  fi
  git -C "$src" checkout --quiet --detach "$revision"
}

prepare_pi4() {
  series=5.15 branch=rpi-5.15.y
  revision=14b35093ca68bf2c81bbc90aace5007142b40b40
  local patch=patch-5.15.92-rt57.patch.xz
  local sha256=abced24190e8ecc8289aa68bf002e52aecef1f5ef500e870961c71d518592da0
  download "https://cdn.kernel.org/pub/linux/kernel/projects/rt/5.15/older/$patch" "$sha256"
  xzcat "/workspace/source/$patch" > "$build/rt.patch"
  local patches=("$build/rt.patch" /workspace/scripts/5.15-{firmware-zstd,vfat-exchange}.patch) applied
  applied="$revision $(cat "${patches[@]}" | sha256sum | cut -d' ' -f1)"
  if [[ $(cat "$src/.git/rt-patches" 2>/dev/null) != "$applied" ]]; then
    if [[ -d $src/.git ]]; then
      rm -f "$src/.git/rt-patches"
      git -C "$src" reset -q --hard
      git -C "$src" clean -fdxq
    fi
    checkout "$revision"
    # Keep the RT patch identifier in the package version, outside the Ubuntu flavor.
    git -C "$src" apply --exclude=localversion-rt "${patches[@]}"
    echo "$applied" > "$src/.git/rt-patches"
  fi
}

supports_pi5() {
  local arch=$src/arch/arm64 dts=$src/arch/arm64/boot/dts/broadcom
  grep -qx 'CONFIG_ARCH_BCM2835=y' "$arch/configs/bcm2712_defconfig" &&
    grep -qx 'CONFIG_MFD_RP1=y' "$arch/configs/bcm2712_defconfig" &&
    grep -Fq '"raspberrypi,5-model-b"' "$dts/$dtb.dts" &&
    grep -Fq "$dtb.dtb" "$dts/Makefile" &&
    grep -q 'select ARCH_SUPPORTS_RT' "$arch/Kconfig"
}

prepare_pi5() {
  local branches lts
  if [[ -n $REVISION ]]; then
    revision=$REVISION
    checkout "$revision"
    branch=rpi-$(kmake kernelversion | cut -d. -f1,2).y
    supports_pi5 || { echo "$revision has no Pi 5 ARM64 RT target" >&2; exit 1; }
    return
  fi
  lts=$(curl -fsSL --retry 3 https://www.kernel.org/releases.json |
    jq -r '.releases[] | select(.moniker == "longterm" and .iseol == false) | .version' |
    cut -d. -f1,2 | sort -Vru)
  branches=$(git ls-remote --heads "$repo" 'rpi-*.y')
  for series in $lts; do
    branch=rpi-$series.y
    revision=$(awk -v ref="refs/heads/$branch" '$2 == ref { print $1 }' <<<"$branches")
    [[ -n $revision ]] || continue
    checkout "$revision"
    if supports_pi5; then
      return
    fi
    echo "Skipping $branch (no Pi 5 ARM64 RT target)" >&2
  done
  echo "No active LTS with explicit Pi 5 support found in $repo" >&2
  exit 1
}
