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
  - Front power button connected to GPIO 24 (Exynos `gpx2-0`; legacy SYSFS interface).
  - Safe-shutdown daemon (`ogst-button-daemon.service`) running `gpio_button -f` triggers orderly `systemctl poweroff`.
- **Gaming-Kit-Tools Suite**:
  - Packaged from AreaScout/Gaming-Kit-Tools with GCC 14 compatibility patches.
  - Bundled DroidSans font path embedded into `osd2fb`.
  - Tools available in PATH: `show_info`, `img2fb`, `osd2fb`, `gpio_button`.

---

## Flashing the Image to SD Card

Builds produce a raw `.img`; releases publish the same image as `.img.zst`.
`scripts/flash-nixtendo.sh` handles both. It refuses partitions, mounted
disks, and undersized cards, checks the `.sha256` next to the image, and asks
for confirmation before writing:

```bash
# Flash a local build or a downloaded release (replace /dev/sdX!)
scripts/flash-nixtendo.sh /dev/sdX ./result/sd-image/nixos-image-*.img
scripts/flash-nixtendo.sh /dev/sdX ~/Downloads/nixos-image-*.img.zst
```

With the image in the script's directory you can omit the path:
`scripts/flash-nixtendo.sh /dev/sdX`.

> [!CAUTION]
> Always verify the target block device using `lsblk` before running `dd`. Writing to the wrong device can cause irreversible data loss.

### Hardware Prerequisites & Boot Checklist

1. **Boot Mode Switch (eMMC vs SD)**:
   - On the ODROID-XU4 board, find the small mechanical slide switch near the HDMI port.
   - Ensure it is set to **MicroSD** (toggled away from the board edge toward the micro SD slot). If it is set to eMMC, the board iROM will not read the SD card.
2. **HDMI Display Connection**:
   - The Exynos DRM display pipeline requires the monitor to be plugged in and powered on **before** the ODROID-XU4 is powered. Hotplugging after boot can leave the display uninitialized.
3. **Status LEDs**:
   - **Solid Red**: 5V DC power good.
   - **Blinking Blue**: Heartbeat indicator. Once the Linux kernel boots, the blue LED blinks in a steady heartbeat rhythm. If the blue LED stays off or steady solid, U-Boot or the kernel has halted early.

---

## Building from Source

To cross-compile the SD card image locally on `x86_64-linux`:

```bash
nix build .#sdImage
```

The build cross-compiles from `x86_64-linux`. Remote builders configured in
`nix.conf` are used automatically; avoid `--builders ""` unless you
specifically want to force a local build (it turns a cached build into a
~90-minute rebuild).

### Releases

Pushing a tag (`git tag v0.1.0 && git push origin v0.1.0`) builds the image in
GitHub Actions and attaches `nixos-image-*.img.zst` plus its `.sha256` to the
release; a tag containing `-` (e.g. `v0.2.0-rc1`) is published as a
prerelease. Manual runs from the Actions tab upload the same files as a
workflow artifact instead.

A cold cross-build of the whole armv7l system does not fit in GitHub's six-hour
job limit, so CI pulls from a [Cachix](https://cachix.org) cache named
`nixtendo`. Set it up once:

1. Create a free cache named `nixtendo` (or change the name in
   `.github/workflows/release.yml`).
2. Add its auth token as the `CACHIX_AUTH_TOKEN` repository secret.
3. Seed it from a machine that has the image built:

   ```bash
   CACHIX_AUTH_TOKEN=... scripts/seed-cache.sh nixtendo
   ```

The workflow substitutes the seeded paths and pushes new build results back,
so subsequent tags only rebuild what changed.

---

## Reusing the flake

The flake exports:

- `nixosModules.default` — the full appliance module. It imports
  `configuration.nix` (which pulls in the OGST hardware and SD image
  modules) and applies `overlays.default` for you.
- `nixosModules.ogst` — OGST hardware support only: LCD device-tree
  overlay, kernel modules, udev rules, and the power-button daemon.
- `nixosModules.gaming` — the RetroArch console only (`nixtendo.gaming.*`).
- `nixosModules.sdImage` — Exynos SD image generator only.
- `overlays.default` — adds `nixtendoUboot` (patched U-Boot) and
  `gaming-kit-tools`. Required for the granular modules; already applied
  by `nixosModules.default`.
- `packages.x86_64-linux.sdImage`, `.gaming-kit-tools`.

Import it as a host in another flake:

```nix
{
  inputs.nixtendo.url = "github:you/nixtendo";
  inputs.nixpkgs.follows = "nixtendo/nixpkgs";

  outputs = { nixpkgs, nixtendo, ... }: {
    nixosConfigurations.odroid = nixpkgs.lib.nixosSystem {
      modules = [
        {
          nixpkgs.buildPlatform = "x86_64-linux";
          nixpkgs.hostPlatform = nixpkgs.lib.systems.examples.armv7l-hf-multiplatform;
        }
        nixtendo.nixosModules.default
        {
          networking.hostName = "my-odroid";
          users.users.root.openssh.authorizedKeys.keys = [
            "ssh-ed25519 AAAA..."
          ];
        }
      ];
    };
  };
}
```

Appliance policy defaults (hostname, SSH, kernel, bootloader, X11) are
`lib.mkDefault`, so any of them can be overridden; list options such as
`environment.systemPackages` and `boot.kernelParams` append. No SSH key is
baked into the module — set your own.

The built image grows the root partition and filesystem to fill the card on
first boot (`sdImage.expandOnBoot`), so a 3.4 GiB image is fine on a large SD
card.

### SD-card tuning

`nixosModules.default` applies SD-friendly defaults from
[`modules/sd-appliance.nix`](file:///home/joel/Projects/nixtendo/modules/sd-appliance.nix):

- `noatime` on `/`, `/tmp` on tmpfs (25%), and zram swap (no swap on the card)
- RAM-only journal by default, store dedup + weekly GC, 5 boot generations
- the Exynos hardware watchdog armed by systemd (30 s runtime, 2 min reboot)

Override any of them from the importing config:

```nix
nixtendo.sd = {
  persistentJournal = true;   # keep logs across reboots (default: false)
  watchdog = true;            # default: true
  dirtyWriteback = false;     # batch writes, more data at risk on power loss
  consoleRecovery = {         # console fallback if SSH breaks (default: off)
    enable = true;
    hashedPassword = "$6$..."; # mkpasswd -m sha-512
    # user = "recovery";       # default
  };
};
```

The recovery account is added to `wheel`. If OpenSSH password authentication
is on, it can also log in over SSH; set
`services.openssh.settings.PasswordAuthentication = false` to keep it
console-only.

### Gaming console

The reference image boots into RetroArch's Ozone menu on KMS/DRM (no X or
Wayland) as the unprivileged `games` user. Ten cores ship by default: NES
(`nestopia`, `fceumm`), SNES (`snes9x`), Genesis (`genesis-plus-gx`), Game Boy
(`gambatte`), GBA (`mgba`), PC Engine (`beetle-pce-fast`), arcade (`fbneo`),
PS1 (`pcsx-rearmed`), and N64 (`mupen64plus`). Add more by libretro attribute
name with `nixtendo.gaming.extraCores`. On `armv7l` the N64 core is built
without its x86-only paraLLEl RSP and Vulkan renderer, so it runs through HLE
and GLideN64; N64 stays a stretch goal with modest performance.

The library lives under `nixtendo.gaming.dataDir` (default `/var/lib/nixtendo`):

```
roms/<system>/   saves/   states/   bios/   playlists/   config/
```

**Storage is a consumer choice.** The default declares no mount. The reference
host mounts an ext4 drive by label; format it once, by hand, after confirming
the device with `lsblk -o NAME,SIZE,MODEL,SERIAL`:

```bash
mkfs.ext4 -L NIXTENDO /dev/disk/by-id/<verified device>
```

```nix
nixtendo.gaming = {
  dataDevice = "/dev/disk/by-label/NIXTENDO";
  uid = 1000;   # pin so ext4 ownership survives a reflash
  gid = 1000;
};
```

Other setups:

| Setup | Configuration |
| --- | --- |
| btrfs | `dataFsType = "btrfs"; dataMountOptions = [ "compress=zstd:3" "noatime" "nofail" ];` |
| existing or disko mount | leave `dataDevice = null`, point `dataDir` at the mountpoint |
| no separate drive | leave both at defaults; the library lives on the SD root |

The mount uses `nofail`, so a missing drive boot yields an empty console rather
than a failed boot. The module never formats or repartitions anything. If you
boot without the drive, attach it later and run
`systemctl start var-lib-nixtendo.mount`, then `systemctl restart retroarch`.
Saves written while the drive was away stay on the SD card under the same
path.

**ROMs** arrive over the LAN through the guest-writable Samba share
`\\nixtendo\roms` (not authenticated; trusted LAN only) or from a USB stick
(`mount`/`udisksctl`, then `cp` into `roms/<system>/`). Run Ozone's
"Scan Directory" once per system to build playlists; BIOS files go in `bios/`.

**Controllers:** USB pads work on hotplug. Bluetooth pads pair once over SSH
(`bluetoothctl`: `scan on`, `pair`, `trust`, `connect`) and reconnect on their
own. The XU4 has no built-in Bluetooth, so a USB dongle is required.

**Power:** the OGST button requests a clean shutdown; RetroArch gets 20 seconds
to flush saves and writes an auto state on exit (not auto-loaded on boot).

Disable the whole stack with `nixtendo.gaming.enable = false`.

---

## Repository Structure

- [`flake.nix`](file:///home/joel/Projects/nixtendo/flake.nix): Flake definition. Exports `nixosModules`, `overlays.default`, the cross-compiled packages, and the reference `odroid-xu4` system.
- [`configuration.nix`](file:///home/joel/Projects/nixtendo/configuration.nix): Appliance configuration (headless, minimal closure, extlinux bootloader).
- [`modules/sd-image-odroid-xu4.nix`](file:///home/joel/Projects/nixtendo/modules/sd-image-odroid-xu4.nix): Custom SD card generator with low-level Exynos 5422 fusing and 4 MiB alignment.
- [`modules/sd-appliance.nix`](file:///home/joel/Projects/nixtendo/modules/sd-appliance.nix): SD-card tuning options (`nixtendo.sd.*`): journal, watchdog, recovery account, writeback.
- [`modules/ogst-hardware.nix`](file:///home/joel/Projects/nixtendo/modules/ogst-hardware.nix): OGST LCD Device Tree overlay loader, kernel modules, udev rules, and safe-shutdown daemon.
- [`modules/gaming.nix`](file:///home/joel/Projects/nixtendo/modules/gaming.nix): RetroArch console options (`nixtendo.gaming.*`): account, data mount, cores, tty1 session, Samba share, Bluetooth.
- [`pkgs/gaming-kit-tools.nix`](file:///home/joel/Projects/nixtendo/pkgs/gaming-kit-tools.nix): Derivation for the AreaScout OGST tools suite.
- [`scripts/flash-nixtendo.sh`](file:///home/joel/Projects/nixtendo/scripts/flash-nixtendo.sh): SD-card flasher for `.img` and `.img.zst` with device and checksum guards.
- [`scripts/seed-cache.sh`](file:///home/joel/Projects/nixtendo/scripts/seed-cache.sh): Pushes the image's build closure to the Cachix cache used by CI.
- [`.github/workflows/release.yml`](file:///home/joel/Projects/nixtendo/.github/workflows/release.yml): Tag builds that publish the compressed image as a release asset.
- [`dts/ogst-display.dts`](file:///home/joel/Projects/nixtendo/dts/ogst-display.dts): Device Tree overlay for the ILI9340 LCD on `spi_1`.

---

## License

MIT. See [`LICENSE`](file:///home/joel/Projects/nixtendo/LICENSE). The packaged
[Gaming-Kit-Tools](https://github.com/AreaScout/Gaming-Kit-Tools) suite keeps
its own GPL-3.0 license.
