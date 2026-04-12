# pi5-kernel

Repository layout:

- `Dockerfile`: container image definition
- `compose.yaml`: Docker Compose entrypoint
- `build-kernel.sh`: host-side helper script
- `config/`: saved kernel configuration files
- `out/`: generated `.deb` packages and related build artifacts

Common commands:

```bash
./build-kernel.sh shell
./build-kernel.sh nconfig config-rt-6.12 config-rt-6.12.local
./build-kernel.sh build config-rt-6.12
```

Container paths:

- `/workspace/source`: persistent kernel source volume
- `/workspace/source/linux`: kernel source tree inside that volume
- `/workspace/build`: persistent kernel build cache volume
- `/workspace/.ccache`: persistent compiler cache volume
- `/workspace/config`: bind mount for checked-in kernel configs
- `/workspace/out`: bind mount for host build artifacts
