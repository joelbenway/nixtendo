# Nixtendo: NixOS on ODROID-XU4 in OGST Gaming Console Case

This repository provides a complete, self-contained Nix Flake to build a bootable raw SD card image for the **Hardkernel ODROID-XU4** (Samsung Exynos 5422, `armv7l-linux`) housed in the **OGST Gaming Console Case** (N64 shell).

---

## Hardware Integration & Architecture

- **Target Architecture**: `armv7l-linux` (`armv7l-hf-multiplatform`), cross-compiled seamlessly from `x86_64-linux`.
- **Bootloader Geometry (Exynos 5422 iROM Fusing)**:
  - Sector 1 (0x200): BL1 (`bl1.bin.hardkernel`)
  - Sector 31 (0x3E00): BL2 (`bl2.bin.hardkernel.1mb_uboot`)
  - Sector 63 (0x7E00): U-Boot (`u-boot-dtb.bin`)
  - Sector 2111 (0x107E00): TrustZone Software (`tzsw.bin.hardkernel`)
  - Sector 8192 (4 MiB): First partition offset (`firmwarePartitionOffset = 4`), completely preserving the fused early-stage bootloader binaries.
- **OGST Front LCD**:
  - Integrated ILI9340 / ILI9341 320x240 color LCD on `spi_1` (`/dev/spidev1.0`).
  - Device Tree Overlay compiled via `pkgs.dtc` and applied dynamically on boot.
  - Drivers: `spi-s3c64xx`, `fbtft`, `fb_ili9340` exposing framebuffer `/dev/fb1`.
- **OGST Power Management**:
  - Front power button connected to GPIO pin 24 (SYSFS GPIO 198 / Exynos `gpx2-0`).
  - Safe-shutdown daemon (`ogst-button-daemon.service`) running `gpio_button -f` triggers orderly `systemctl poweroff`.
- **Gaming-Kit-Tools Suite**:
  - Packaged from AreaScout/Gaming-Kit-Tools with GCC 14 compatibility patches.
  - Bundled DroidSans font path embedded into `osd2fb`.
  - Tools available in PATH: `show_info`, `img2fb`, `osd2fb`, `gpio_button`.

---

## Flashing the Image to SD Card

The build outputs an uncompressed raw image file (`.img`):

```bash
# Locate the generated image
IMAGE="./result/sd-image/nixos-image-sd-card-26.11.20261023.3ec6363-armv7l-linux.img"

# Flash to your target SD card device (REPLACE /dev/sdX with your actual SD block device!)
sudo dd if="$IMAGE" of=/dev/sdX bs=4M status=progress conv=fsync
```

> [!CAUTION]
> Always verify the target block device using `lsblk` before running `dd`. Writing to the wrong device can cause irreversible data loss.

---

## Building from Source

To cross-compile the SD card image locally on `x86_64-linux`:

```bash
nix build .#sdImage
```

If your local environment has offline remote builders configured, force local evaluation and use public substituters with:

```bash
nix build .#sdImage --builders "" --substituters "https://cache.nixos.org https://cache.numtide.com"
```

---

## Repository Structure

- [`flake.nix`](file:///home/joel/Projects/nixtendo/flake.nix): Flake definition with cross-compilation system setup and package overrides.
- [`configuration.nix`](file:///home/joel/Projects/nixtendo/configuration.nix): Appliance configuration (headless, minimal closure, extlinux bootloader).
- [`modules/sd-image-odroid-xu4.nix`](file:///home/joel/Projects/nixtendo/modules/sd-image-odroid-xu4.nix): Custom SD card generator with low-level Exynos 5422 fusing and 4 MiB alignment.
- [`modules/ogst-hardware.nix`](file:///home/joel/Projects/nixtendo/modules/ogst-hardware.nix): OGST LCD Device Tree overlay loader, kernel modules, udev rules, and safe-shutdown daemon.
- [`pkgs/gaming-kit-tools.nix`](file:///home/joel/Projects/nixtendo/pkgs/gaming-kit-tools.nix): Derivation for the AreaScout OGST tools suite.
- [`dts/ogst-display.dts`](file:///home/joel/Projects/nixtendo/dts/ogst-display.dts): Device Tree overlay for the ILI9340 LCD on `spi_1`.
