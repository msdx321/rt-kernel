#!/usr/bin/env bash
set -euo pipefail

board=$1 release=$2 version=$3 dtb=$4 branch=$5 revision=$6
out=/workspace/out/$board
package=linux-image-$release
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
root=$tmp/root

# Merge kbuild's stripped image, modules and headers into one package. Ubuntu
# keeps modules and DTBs under the merged /usr tree.
for kind in image headers; do
  dpkg-deb -x "../linux-$kind-${release}_${version}_arm64.deb" "$root"
done
cp -a "$root/lib/." "$root/usr/lib/"
rm -r "$root/lib"
trees=$root/usr/lib/firmware/$release/device-tree
doc=$root/usr/share/doc/$package
# Ubuntu generates these indexes with the target's kmod during postinst.
rm -f "$root/usr/lib/modules/$release"/modules.{alias,dep,devname,softdep,symbols,weakdep,*.bin}
mkdir -p "${trees%/*}"
mv "$root/usr/lib/linux-image-$release" "$trees"
cp "/workspace/source/$board/arch/arm64/boot/dts/overlays/README" "$trees/overlays/"

if [[ $board == pi4 ]]; then
  # piboot-try 1.1 looks up a Pi 5 DTB even on Pi 4. Override only DTB-Id
  # for the 4B and inherit the distro's boot method and flavor list.
  db=$root/usr/share/flash-kernel/db
  mkdir -p "$db"
  printf 'Machine: Raspberry Pi 4 Model B *\nDTB-Id: %s.dtb\n\n' "$dtb" > "$db/00-$release.db"
fi

# The headers include kbuild's host tools, which must run on the Pi. A cross build
# leaves some for the build machine. Drop those. 6.18 rebuilds the ones that
# external modules need, but 5.15 does not.
headers=$root/usr/src/linux-headers-$release
if [[ $(uname -m) != aarch64 ]]; then
  find "$headers" -type f \( -path '*/scripts/*' -o -path '*/tools/*' \) \
    -exec sh -c 'readelf -h "$1" 2>/dev/null | grep -q X86-64' _ {} \; -delete
  if [[ $board == pi4 ]]; then
    source=/workspace/source/pi4/scripts
    cross=(clang --target=aarch64-linux-gnu -O2)
    "${cross[@]}" -o "$headers/scripts/basic/fixdep" "$source/basic/fixdep.c"
    "${cross[@]}" -Iscripts/mod -o "$headers/scripts/mod/modpost" "$source"/mod/{modpost,file2alias,sumversion}.c
    "${cross[@]}" -Iscripts/genksyms "-I$source/genksyms" -o "$headers/scripts/genksyms/genksyms" \
      "$source/genksyms/genksyms.c" scripts/genksyms/{parse.tab,lex.lex}.c
  fi
fi
for tool in basic/fixdep mod/modpost genksyms/genksyms; do
  readelf -h "$headers/scripts/$tool" | grep -w AArch64
done

gzip -t "$root/boot/vmlinuz-$release"
cmp .config "$root/boot/config-$release"
# Recent install-extmod-build only ships the generated configuration.
cp .config "$headers/.config"
fdtget "$trees/broadcom/$dtb.dtb" / compatible | grep -w "raspberrypi,${board#pi}-model-b"
test -s "$trees/overlays/overlay_map.dtb"
readelf -SW vmlinux | grep -w '\.BTF'
readelf -SW drivers/net/wireless/broadcom/brcm80211/brcmfmac/brcmfmac.ko | grep -w '\.BTF'

cat > "$doc/build-info" <<EOF
board=$board
release=$release
version=$version
source=https://github.com/raspberrypi/linux
branch=$branch
revision=$revision
EOF

mkdir -p "$root/DEBIAN" "$out/debug"
cat > "$root/DEBIAN/control" <<EOF
Package: $package
Version: $version
Architecture: arm64
Section: kernel
Priority: optional
Maintainer: Local kernel builder <root@localhost>
Installed-Size: $(du -sk "$root" | cut -f1)
Depends: kmod, linux-base (>= 4.15), dracut | linux-initramfs-tool, piboot-try
Provides: linux-image, linux-modules-$release, linux-headers-$release
Description: Raspberry Pi ${board#pi} PREEMPT_RT kernel $release
 Contains the kernel, modules, device trees and headers. Installing it pauses
 Ubuntu Raspberry Pi kernel updates, including security updates, until the
 last raspi-realtime kernel is removed.
EOF
for hook in preinst postinst prerm postrm; do
  sed "s/@BOARD@/${board#pi}/" /workspace/scripts/kernel-hook > "$root/DEBIAN/$hook"
  chmod 755 "$root/DEBIAN/$hook"
done
(cd "$root" && find . -type f ! -path './DEBIAN/*' -printf '%P\0' | xargs -0 md5sum > DEBIAN/md5sums)

cp "../linux-image-$release-dbg_${version}_arm64.deb" "$out/debug/"
deb=${package}_${version}_arm64.deb
dpkg-deb --root-owner-group -Zzstd -b "$root" "$tmp/$deb"
mv "$tmp/$deb" "$out/"
echo "Ready: out/$board/$deb"
