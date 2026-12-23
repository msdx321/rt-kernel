# Real-time kernels for LiME-rtw

Build ARM64 PREEMPT_RT kernels for the Raspberry Pi and the
[Jetson AGX Thor Developer Kit](#jetson-agx-thor). The Pi kernels come from
[raspberrypi/linux](https://github.com/raspberrypi/linux) and run on the
[Ubuntu Server 26.04 LTS Raspberry Pi image](https://ubuntu.com/download/raspberry-pi).

| Board | Raspberry Pi source | Base configuration | Minimum boot EEPROM |
| --- | --- | --- | --- |
| Pi 4 Model B | [5.15.92](https://github.com/raspberrypi/linux/commit/14b35093ca68bf2c81bbc90aace5007142b40b40) + [RT57](https://cdn.kernel.org/pub/linux/kernel/projects/rt/5.15/older/patch-5.15.92-rt57.patch.xz) | `bcm2711_defconfig` | 2022-11-25 |
| Pi 5 Model B | Latest supported [active LTS](https://www.kernel.org/releases.html), currently [6.18](https://github.com/raspberrypi/linux/tree/rpi-6.18.y) | `bcm2712_defconfig` | 2025-02-11 |

For Pi 5 the build checks active LTS series from newest to oldest. It requires a
Raspberry Pi branch with the BCM2712 configuration, RP1, the 5B device tree
and ARM64 RT support. The branch determines the patch level. Each package
records the commit in its `build-info`.

**Pi 4 is for legacy experiments.** The pinned 5.15 kernel is end of life and
lacks later security fixes. Its ARM64 RT configuration requires KVM off. Two
backports support Ubuntu's Zstandard-compressed firmware and atomic VFAT
directory exchanges during boot validation and rollback.

## Build

Use Docker Compose v2 and internet access. Build the Pi kernels on ARM64.
Other hosts need ARM64 emulation because the headers include build tools that
run on the Pi. Build the Thor kernel on x86-64, where it is cross-compiled.

```bash
./build-kernel.sh                  # build both Pi boards
./build-kernel.sh build pi4        # or build one board
JOBS=8 ./build-kernel.sh build pi5
./build-kernel.sh build thor
```

Each build writes one package per board to `out/<board>/`. It contains the
kernel, modules, device trees and headers. Every build gets a new number, such
as `6.18.70-1002-raspi-realtime`, so it installs next to older kernels. Debug
packages are separate in `out/<board>/debug/`. For external modules built
against these headers, use `make LLVM=1` on a Pi and plain `make` on the Thor.

The Pi 5 and Thor builds follow their upstream sources. To build the sources of
an earlier package again, pass the commits from its `build-info`. `PATCHES` is
the commit at the end of the `patches` URL.

```bash
REVISION=<revision> ./build-kernel.sh build pi5
REVISION=<revision> PATCHES=<commit> ./build-kernel.sh build thor
```

The configuration and packaging still come from this checkout.

## Install and upgrade on a Pi

Use Ubuntu's native [A/B boot layout](https://ubuntu.com/hardware/docs/boards/explanations/piboot-ab/)
on ARM64. [Check the EEPROM date](https://ubuntu.com/hardware/docs/boards/how-to/ubuntu_supported/raspberry-pi/)
with `sudo rpi-eeprom-update`. Keep the stock kernel installed.

Copy the package to the matching Pi and install it. Upgrades work the same way.

```bash
scp out/pi5/linux-image-<release>_*.deb user@pi5.local:

# on the Pi
sudo apt install ./linux-image-<release>_*.deb
sudo piboot-try --reboot           # when ready to try the new kernel
```

The package refuses to install on the wrong board. Ubuntu generates the
initramfs and stages the kernel in `/boot/firmware/new/`. This replaces any
previous `old/` slot and keeps `current/` and the kernel command line intact.

After startup, check the kernel.

```bash
uname -r
cat "/usr/share/doc/linux-image-$(uname -r)/build-info"
sudo piboot-try --status
```

Ubuntu promotes a successful trial to `current/`. If the trial fails before
validation, the next normal boot uses the previous kernel. To undo a
successful trial while `old/` still exists, run `sudo piboot-try --restore-old`
and then `sudo reboot`.

### Kernel updates and removal

Installing the package pauses Ubuntu Raspberry Pi kernel packages, **including
kernel security updates**. Other software and firmware can still update.
`flash-kernel` always selects the newest installed `raspi-realtime` kernel, so
remove a newer one to go back to an older one.

```bash
sudo apt remove linux-image-<release>
```

Removing the last `raspi-realtime` kernel resumes Ubuntu kernel updates and
stages the stock kernel for the next boot.

## Jetson AGX Thor

| Part | Source |
| --- | --- |
| Kernel | [linux-yocto](https://git.yoctoproject.org/linux-yocto) 6.18 with PREEMPT_RT |
| Thor support | [tegra-kernel-cache](https://github.com/OE4T/tegra-kernel-cache), the patches NVIDIA maintains for linux-yocto |
| GPU and other drivers | Jetson Linux 39.2.2 with [meta-tegra](https://github.com/OE4T/meta-tegra) fixes |
| Compiler | NVIDIA's reference GCC 13.2 |

Each build takes the newest patch set whose kernel version is released in
OE-Core, such as 6.18.67. This can be older than the newest 6.18 release.

The Thor must run Jetson Linux 39.2.2 because the GPU driver has to match the
installed NVIDIA libraries. The package enforces this. Check with
`head -1 /etc/nv_tegra_release`.

```bash
scp out/thor/linux-image-<release>_*.deb user@thor:

# on the Thor
sudo apt install ./linux-image-<release>_*.deb
```

This adds a boot entry named `<release>` and leaves the stock kernel as the
default. **Have a serial console or display attached for the first boot**, since
there is no automatic fallback. Then select the new kernel and reboot.

```bash
sudo sed -i 's/^DEFAULT .*/DEFAULT <release>/' /boot/extlinux/extlinux.conf
sudo reboot
```

To go back, pick `primary kernel` in the boot menu or set `DEFAULT primary`.
Removing the package also restores `primary`.

- Upgrade Jetson Linux from the stock kernel. Remove this package first, since
  it is tied to one release. The firmware update also needs UEFI runtime
  services, which are off in this kernel to keep latency low.
- Secure Boot is not supported because the kernel is unsigned.
- To move to a new Jetson Linux release, update the versions, URLs and checksums
  at the top of [`scripts/thor.sh`](scripts/thor.sh). Then check that the
  meta-tegra patches in `build_thor_modules` still match, and that
  [`scripts/kernel-hook-thor`](scripts/kernel-hook-thor) names the module list of
  the new stock kernel (`modules_k6.8`).

## Configuration

[Shared settings](config/lime.config) enable tickless CPU isolation, RCU
offloading, IRQ time accounting, the performance governor, eBPF tracing and
kernel and module BTF. The Pi kernels also use Clang ThinLTO. All targets use
4 KiB pages.
Choose isolated CPUs in the boot command line if needed. On Pi 4, add
`cgroup_enable=memory` there if you need memory cgroups.

Each build exports `out/<board>/config-<release>`. To configure without
compiling, run `./build-kernel.sh config all`.

Put your own settings in `config/<board>.local.config`. They override the shared
and board settings. The build stops if Kconfig does not accept one of them. To
pick settings interactively, run `./build-kernel.sh nconfig pi5`. It saves your
changes to `out/<board>/nconfig.config`. Copy the ones to keep to the local file,
since builds do not read them from `out/`.

`./build-kernel.sh shell` opens the container with its cached sources and build
trees. Use `shell thor` for the Thor.

The optional [LiME-rtw 5.15 compatibility patch](patches/lime-rtw-5.15.patch)
targets LiME-rtw commit `503ec304`. Apply it separately in the LiME checkout
if needed. The kernel build never modifies LiME.

```bash
git -C /path/to/lime-rtw apply "$PWD/patches/lime-rtw-5.15.patch"
```
