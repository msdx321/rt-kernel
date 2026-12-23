#!/usr/bin/env bash
set -euo pipefail

release=$1 version=$2 branch=$3 revision=$4 patches=$5
source /workspace/scripts/thor.sh
out=/workspace/out/thor
package=linux-image-$release
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
root=$tmp/root

for kind in image headers; do
  dpkg-deb -x "../linux-$kind-${release}_${version}_arm64.deb" "$root"
done
cp -a "$root/lib/." "$root/usr/lib/"
cp -a /workspace/build/thor/modules/lib/. "$root/usr/lib/"
# The firmware supplies the device tree and only boots an uncompressed Image.
rm -r "$root/lib" "$root/usr/lib/linux-image-$release" "$root/boot/vmlinuz-$release"
cp arch/arm64/boot/Image "$root/boot/Image-$release"
modules=$root/usr/lib/modules/$release
depmod -b "$root/usr" -e -F System.map "$release" 2>&1 | tee "$tmp/depmod.log"
[[ ! -s $tmp/depmod.log ]] || { echo "Unresolved module symbols" >&2; exit 1; }
# The target's kmod generates these indexes during postinst.
rm -f "$modules"/modules.{alias,dep,devname,softdep,symbols,weakdep,*.bin}

cmp .config "$root/boot/config-$release"
cp .config "$root/usr/src/linux-headers-$release/.config"
readelf -SW vmlinux | grep -w '\.BTF'
for module in kernel/drivers/nvme/host/nvme updates/drivers/pci/controller/pcie-tegra264 \
  updates/drivers/net/ethernet/realtek/r8126/r8126 updates/opensource-gpu-disp/nvidia; do
  readelf -SW "$modules/$module.ko" | grep -w '\.BTF'
done
for tool in basic/fixdep mod/modpost; do
  readelf -h "$root/usr/src/linux-headers-$release/scripts/$tool" | grep -w AArch64
done

doc=$root/usr/share/doc/$package
cat > "$doc/build-info" <<EOI
board=thor
release=$release
version=$version
source=https://git.yoctoproject.org/linux-yocto
branch=$branch
revision=$revision
patches=https://github.com/OE4T/tegra-kernel-cache/commit/$patches
l4t=$l4t
EOI

mkdir -p "$root/DEBIAN" "$out/debug"
cat > "$root/DEBIAN/control" <<EOI
Package: $package
Version: $version
Architecture: arm64
Section: kernel
Priority: optional
Maintainer: Local kernel builder <root@localhost>
Installed-Size: $(du -sk "$root" | cut -f1)
Depends: binutils, cpio, kmod, util-linux, nvidia-l4t-initrd, nvidia-l4t-core (>= $l4t), nvidia-l4t-core (<< ${l4t%.*}.$((${l4t##*.} + 1)))
Provides: linux-image, linux-modules-$release, linux-headers-$release
Description: Jetson AGX Thor PREEMPT_RT kernel $release
 Contains the kernel, modules, headers and NVIDIA's out-of-tree drivers. The
 GPU driver only works with the Jetson Linux $l4t userspace.
EOI
for hook in preinst postinst prerm postrm; do
  install -m 755 /workspace/scripts/kernel-hook-thor "$root/DEBIAN/$hook"
done
(cd "$root" && find . -type f ! -path './DEBIAN/*' -printf '%P\0' | xargs -0 md5sum > DEBIAN/md5sums)

cp "../linux-image-$release-dbg_${version}_arm64.deb" "$out/debug/"
deb=${package}_${version}_arm64.deb
dpkg-deb --root-owner-group -Zzstd -b "$root" "$tmp/$deb"
mv "$tmp/$deb" "$out/"
echo "Ready: out/thor/$deb"
