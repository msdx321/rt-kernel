#!/usr/bin/env bash
# Sourced by build.sh. NVIDIA maintains the Thor patches for linux-yocto, so the
# patch set picks the kernel version.
# shellcheck disable=SC2034,SC2153,SC2154
l4t=39.2.2
l4t_sha256=5cab0eff33610f0605ebda3e7d9c5deb950a538556cb4cdf198021d48f9897ef
l4t_url=https://developer.nvidia.com/downloads/embedded/L4T
toolchain_url=$l4t_url/r38_Release_v2.0/release/x-tools.tbz2
toolchain_sha256=6bf10ad05bc6a5f296e592a78d87771b87f0dc917337ba9f4ab4b0f7aabad889
# meta-tegra revision with the module patches for this L4T release.
meta_tegra=1a814a858fb42d1269f8bc744c075eadec76787b

# Print the linux-yocto RT commit that OE-Core released as this version, or
# nothing if there is none.
yocto_revision() {
  local version=$1 recipe=meta/recipes-kernel/linux/linux-yocto-rt_6.18.bb commit text
  for commit in $(git -C "$oe" log --no-renames --diff-filter=AM --format=%H -- "$recipe"); do
    text=$(git -C "$oe" show "$commit:$recipe") || exit 1
    if grep -q "^LINUX_VERSION ?= \"$version\"" <<<"$text"; then
      sed -n 's/^SRCREV_machine ?= "\(.*\)"/\1/p' <<<"$text"
      return
    fi
  done
}

# The patches can be a few days ahead of OE-Core. Take the newest patch set whose
# kernel version OE-Core has released.
select_thor_sources() {
  local oe=/workspace/source/openembedded-core
  rm -rf "$oe"
  git clone -q --bare --single-branch --branch master --filter=blob:none \
    --shallow-since='1 year ago' https://github.com/openembedded/openembedded-core.git "$oe"
  # List each version once with the commit that introduced it. The newest version
  # also gets the later fixes.
  while read -r patches series <&3; do
    revision=$(yocto_revision "$series") || exit 1
    [[ -z $revision ]] || return 0
    echo "OE-Core has no linux-yocto-rt $series yet, trying older Thor patches" >&2
  done 3< <(git -C "$kmeta" log --format='%H %s' | awk '
    NR == 1 { head = $1 }
    match($0, /6\.18\.[0-9]+/) {
      version = substr($0, RSTART, RLENGTH)
      if (!seen[version]++) print (n++ ? $1 : head), version
    }')
  echo "OE-Core has no linux-yocto-rt version that matches the Thor patches" >&2
  exit 1
}

prepare_thor() {
  local kmeta=/workspace/source/tegra-kernel-cache queue
  rm -rf "$kmeta"
  git clone -q --depth=50 --branch yocto-6.18 https://github.com/OE4T/tegra-kernel-cache.git "$kmeta"
  if [[ -n $REVISION ]]; then
    revision=$REVISION patches=$PATCHES
    git -C "$kmeta" fetch -q --depth=1 origin "$patches"
  else
    select_thor_sources
  fi
  git -C "$kmeta" checkout -q --detach "$patches"
  repo=https://git.yoctoproject.org/linux-yocto
  branch=v6.18/standard/preempt-rt/base
  if [[ $(cat "$src/.git/tegra-patches" 2>/dev/null) != "$revision $patches" ]]; then
    if [[ -d $src/.git ]]; then
      rm -f "$src/.git/tegra-patches"
      git -C "$src" reset -q --hard
    fi
    checkout "$revision"
    # The RT branch already has /sys/kernel/realtime. Skip the duplicate, and
    # the rt-compat queue that would revert it.
    for queue in platform sauce tegra-distro; do
      awk -v dir="$kmeta/features/tegra/" '$1 == "patch" { print dir $2 }' "$kmeta/features/tegra/$queue.scc"
    done | grep -v 'Add-sys-kernel-realtime-entry' | xargs git -C "$src" apply --index --whitespace=nowarn
    echo "$revision $patches" > "$src/.git/tegra-patches"
  fi
  [[ $(grep -c '^KERNEL_ATTR_RO(realtime);' "$src/kernel/ksysfs.c") == 1 ]] ||
    { echo "Expected one /sys/kernel/realtime entry" >&2; exit 1; }
  # Keep the RT patch identifier in the package version, outside the release.
  rt=+$(git -C "$src" show HEAD:localversion-rt | tr -d -)
  rm -f "$src/localversion-rt"
  vendor=("$kmeta"/cfg/{tegra,tegra264,tegra-rt,jetson-devkit}.cfg)

  download "$toolchain_url" "$toolchain_sha256"
  download "$l4t_url/r${l4t%%.*}_Release_v${l4t#*.}/sources/public_sources.tbz2" "$l4t_sha256" "public_sources-$l4t.tbz2"
  if [[ $(cat /workspace/source/x-tools/.sha256 2>/dev/null) != "$toolchain_sha256" ]]; then
    rm -rf /workspace/source/x-tools{,.tmp}
    mkdir /workspace/source/x-tools.tmp
    tar -xf /workspace/source/x-tools.tbz2 -C /workspace/source/x-tools.tmp
    echo "$toolchain_sha256" > /workspace/source/x-tools.tmp/x-tools/.sha256
    mv /workspace/source/x-tools.tmp/x-tools /workspace/source/x-tools
  fi
  unset LLVM LLVM_IAS
  export CROSS_COMPILE=/workspace/source/x-tools/aarch64-none-linux-gnu/bin/aarch64-none-linux-gnu-
  tools=(CC="ccache ${CROSS_COMPILE}gcc" HOSTCC="ccache gcc" HOSTCXX="ccache g++")
}

# Build NVIDIA's out-of-tree drivers and install them for package-thor.sh.
build_thor_modules() {
  local oot=/workspace/build/thor/oot meta=/workspace/source/meta-tegra archive patch dir
  if [[ ! -d $meta/.git ]]; then
    git init -q "$meta"
    git -C "$meta" remote add origin https://github.com/OE4T/meta-tegra.git
  fi
  git -C "$meta" cat-file -e "$meta_tegra^{commit}" 2>/dev/null ||
    git -C "$meta" fetch -q --no-tags --depth=1 origin "$meta_tegra"
  git -C "$meta" checkout -q --detach "$meta_tegra"

  rm -rf "$oot" /workspace/build/thor/modules
  mkdir -p "$oot"
  tar -xf "/workspace/source/public_sources-$l4t.tbz2" -C "$oot" --strip-components=2 \
    Linux_for_Tegra/source/{kernel_oot_modules_src,nvidia_{kernel,unified_gpu}_display_driver_source}.tbz2
  for archive in "$oot"/*.tbz2; do
    tar -xf "$archive" -C "$oot"
    rm "$archive"
  done
  while read -r patch dir; do
    patch -s -d "$oot/$dir" -p1 < "$(echo "$meta"/recipes-kernel/nvidia-kernel-oot/nvidia-kernel-oot/"$patch"-*.patch)"
  done <<'EOP'
0001 nvidia-oot
0003 unifiedgpudisp
0004 unifiedgpudisp
0005 nvdisplay
EOP
  # NVIDIA reads the crosstool-NG version as the GCC version, so its compiler
  # check fails even with the matching toolchain. Wi-Fi uses the in-tree rtw89.
  local args=(-C "$oot" NPROC="$jobs" KERNEL_HEADERS="$src" KERNEL_OUTPUT="$build" kernel_name=oot
    IGNORE_PREEMPT_RT_PRESENCE=1 IGNORE_CC_MISMATCH=1 NVIDIA_DISPLAY_MODULE_TARGETS=nvidia-gpu-display
    NV_OOT_REALTEK_RTL8822CE_SKIP_BUILD=y NV_OOT_REALTEK_RTL8852CE_SKIP_BUILD=y)
  make "${args[@]}" modules
  # package-thor.sh checks the dependencies once the kernel's modules are there.
  make "${args[@]}" INSTALL_MOD_PATH=/workspace/build/thor/modules INSTALL_MOD_STRIP=1 DEPMOD=true modules_install
}
