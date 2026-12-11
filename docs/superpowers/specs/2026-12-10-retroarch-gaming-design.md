# Retro gaming on the ODROID-XU4: RetroArch-only console

Date: 2026-12-10
Status: approved 2026-12-10

## Intent

The Nixtendo image should boot into a working retro console by default: HDMI
TV, gamepad in hand, no keyboard. The N64-style case is the identity of the
build, but N64 emulation is a stretch goal, not the promise. Everything up to
PS1 should be solid; N64 and PSP are best-effort and tunable.

The user wants this as a reusable flake feature, so the gaming stack belongs in
a NixOS module with options, enabled by default in the reference appliance.

## Goals

- Boot directly into RetroArch's Ozone menu on KMS/DRM, with no X or Wayland.
- A curated core set that covers NES, SNES, Genesis/Mega Drive, Game Boy,
  GBA, PC Engine, arcade, PS1, and N64.
- Games live on the internal USB-SATA SSD, not the SD card or the Nix store.
- Saves, save states, BIOS, playlists, and config also live on the SSD so an OS
  reflash does not lose progress.
- ROMs can be copied over the network (Samba share) and from a USB stick.
- Up to four controllers, USB plug-and-play, Bluetooth paired once and
  reconnecting automatically. The GameSir Nova Lite is the first controller.
- HDMI audio works out of the box; a silent console is a failure.
- Reusable `nixtendo.gaming.*` options with sensible defaults; the reference
  image enables the module.

## Non-goals

- Pegasus or any custom graphical frontend; RetroArch's Ozone is the UI.
- Box-art scraping, metadata editing, or a themed shelf.
- Netplay, achievements, shaders, or GPU upscaling beyond native resolution.
- Guaranteed PSP, Dreamcast, or GameCube emulation.
- Bundling ROMs, BIOS files, or firmware.
- Integrating the OGST status LCD, boot splash, or a custom boot animation.
- Wi-Fi setup (the board uses Ethernet).

## Anti-goals

- Depending on an X11 or Wayland compositor for the console to work.
- Requiring a keyboard to boot, choose a game, or quit.
- Letting a missing or failed SSD prevent the system from booting.
- Putting user data (ROMs, saves) in the immutable Nix store.
- Shipping copyrighted content.

## Constraints found

- The GPU is a Mali-T628 MP6 driven by Panfrost on the mainline kernel. It is
  a Midgard v4 part: GLES 2.0 / GL 2.1 class, non-conformant, no Vulkan.
- RetroArch in this nixpkgs is built with `--enable-egl` and `--enable-kms`
  (verified from the derivation), so the KMS/DRM path exists.
- The XU4 device tree exposes the GPU node as enabled
  (`samsung,exynos5420-mali`, `arm,mali-t628`) and `CONFIG_DRM_PANFROST=m`.
- Nixpkgs' RetroArch udev autoconfig already has a `GameSir Nova Lite` profile.
- The kernel has Bluetooth, HIDP, USB HID, and joydev. The XU4 has no built-in
  Bluetooth, so a USB dongle is required.
- Standalone `mupen64plus` is x86_64-only in nixpkgs; the libretro core builds
  for armv7l.
- The image currently has no graphical session, no audio setup, and no game
  directories. X11 is disabled.
- SD-card wear tuning is already in place (`noatime`, zram, volatile journal,
  store GC). The gaming library must not add SD writes.
- Reports of Xorg/Wayland being unhappy with Panfrost on this board are the
  reason the frontend alternative below is rejected.

## Approaches considered

### A. RetroArch on KMS/DRM (chosen)

RetroArch owns the display directly through EGL/KMS with its Ozone menu. There
is no compositor, no X, and no second UI process.

- Fewest moving parts and the path the kernel and RetroArch both support.
- Gamepad-only navigation, playlists, thumbnails, and per-core settings are
  all native RetroArch features.
- Less custom-looking than a Pegasus shelf, which is the accepted trade.
- The frontend sits above storage, cores, and controllers, so a different
  frontend can be added later without redoing the rest.

### B. Pegasus on minimal X11 (rejected for v1)

A kiosk X session with a small WM, Pegasus fullscreen, and RetroArch as an X
client would give the custom N64-style shelf.

- Adds X, a window manager, Qt, and a second GPU consumer on a non-conformant
  GL 2.1 driver with known reports of Panfrost/Xorg trouble on this board.
- More failure modes for a first version; needs a spike before it can be
  trusted. Not chosen now.

### C. Wayland kiosk with Pegasus (rejected)

Single-app compositors make launching RetroArch from Pegasus awkward, and it
adds the same GPU risk with less maturity on this hardware. No advantage over
X11 here.

## Design

### Module and options

New `modules/gaming.nix`, imported by `configuration.nix`. Namespace
`nixtendo.gaming`.

- `enable` (default `true`) — the default image is a console.
- `dataDir` (default `/var/lib/nixtendo`) — root of ROMs, saves, BIOS, config.
  Point it at a disko-managed mount or any existing path.
- `dataDevice` (default `null`) — when set, declare a mount for `dataDir`.
  `null` means the module declares no mount and uses whatever filesystem is
  already at `dataDir` (including the SD root). The reference host sets
  `/dev/disk/by-label/NIXTENDO`.
- `dataFsType` (default `ext4`) — filesystem type for that mount; `btrfs`,
  `exfat`, etc. are accepted and added to `boot.supportedFilesystems`.
- `dataMountOptions` (default `[ "noatime" "nofail"
  "x-systemd.device-timeout=5" ]`) — override or add options; remove `nofail`
  if a missing library should block boot.
- `user` (default `games`) — the unprivileged account that owns the library and
  runs RetroArch.
- `uid`/`gid` (default `null`) — optional pinned IDs. The reference host pins
  1000 so ext4 ownership survives reflashes; importers who already have a user
  at 1000 leave these null and let NixOS assign one.
- `samba.enable` (default `true`) — expose a writable share for ROM transfer.
- `bluetooth.enable` (default `true`) — enable BlueZ for wireless controllers.
- `extraCores` (default `[]`) — extra libretro attribute names to bundle.
- `settings` (default `{}`) — extra RetroArch key/value pairs, merged over the
  module defaults.

### Storage layout

```
/var/lib/nixtendo/
  roms/<system>/      user-supplied games
  saves/              battery saves
  states/             save states
  bios/               user-supplied BIOS/firmware
  playlists/          RetroArch .lpl files
  config/             RetroArch config
```

The layout is independent of the filesystem. The reference build formats the
internal SSD once as ext4 with label `NIXTENDO` and mounts it by label.
Formatting is a documented, manual one-time step (`mkfs.ext4 -L NIXTENDO`); the
module never formats or repartitions a disk, because auto-format can destroy the
wrong device. `dataDevice = null` (the default) declares no mount, so the
library lives wherever `dataDir` already is.

This is deliberately flexible:

| Setup | Configuration |
| --- | --- |
| Internal SSD, reference | `dataDevice = "/dev/disk/by-label/NIXTENDO"`, ext4 |
| Different filesystem | `dataFsType = "btrfs"`, plus `dataMountOptions = [ "compress=zstd:3" "noatime" "nofail" ]` |
| Existing/disko-managed mount | leave `dataDevice = null`, set `dataDir` to the mountpoint |
| No separate drive | leave both at defaults; the library lives on the SD root |

Filesystems without Unix ownership (exFAT, NTFS) need their own `uid=`/`gid=`
mount options; ext4 and btrfs are the recommended choices for saves.

`nofail` means a dead or absent drive yields an empty library instead of a
failed boot. Directories are created with `systemd.tmpfiles` and owned by the
games user. The `games` account is created by the module; `uid`/`gid` are
optional pins, with the reference host pinning 1000 so ext4 ownership survives
an OS reinstall. Its passwd home is `/home/<user>` on the SD card, so login
still works without the drive; RetroArch's config lives on the data mount via
`XDG_CONFIG_HOME`.

If the mount is absent, `dataDir` stays on the SD rootfs and the console starts
with an empty library. This is the only degraded mode that writes to SD; it is
limited to config and save files, and it is preferable to a dead screen. The
service does not hard-require the mount, so a missing drive cannot cause a
restart loop.

#### disko compatibility

The module does not import or require disko. If a consumer already declares the
library disk with disko, disko owns the mount and the `nixtendo.gaming` side
only needs `dataDir` pointed at that mountpoint with `dataDevice = null`.
Declaring both would create a duplicate `fileSystems` entry. The reference SD
image keeps its custom Exynos fusing layout and does not use disko for the
boot disk.

### Session

A systemd service runs RetroArch as the `games` user on tty1:

- `After` local-fs, udev settle, and Bluetooth; explicitly not a hard
  requirement on the data mount.
- `Conflicts=getty@tty1.service`, `TTYPath=/dev/tty1`, `TTYReset`,
  `TTYVHangup`, `chvt 1` before start.
- Supplementary groups `video`, `render`, `input`, `audio`, `bluetooth`.
- `PAMName=login` to get a proper login session and device ACLs.
- `Restart=always`, so quitting RetroArch returns to the menu instead of a
  blank VT. Systemd's start limit stops a crash loop; SSH and the serial
  console remain for recovery.
- `KillSignal=SIGTERM`, `TimeoutStopSec=20`, so the OGST power button's
  `systemctl poweroff` gives RetroArch time to flush saves.
- Environment sets `HOME=/home/${user}` and `XDG_CONFIG_HOME=${dataDir}/config`.

X11 stays disabled. Local recovery is the serial console (`ttySAC2`) plus SSH;
a USB keyboard can be used for a getty on another VT if needed.

### RetroArch defaults

The wrapped RetroArch is created with `retroarch.withCores`; the wrapper already
supplies Ozone assets, the joypad autoconfig directory, and core metadata.

Core set: `snes9x`, `genesis-plus-gx`, `nestopia`, `fceumm`, `gambatte`,
`mgba`, `beetle-pce-fast`, `fbneo`, `pcsx-rearmed`, `mupen64plus`. All ten
evaluate for armv7l in this nixpkgs. If one fails to build, it is dropped and
noted in the README; repairing a package is a separate task, not part of this
project.

Key settings: `video_driver=gl`, `video_context_driver=kms`,
`audio_driver=alsa`, `input_driver=udev`, `joypad_driver=udev`,
`menu_driver=ozone`, fullscreen, playlist/save/state/system directories under
`dataDir`, `config_save_on_exit=true`. HDMI audio is required; the exact ALSA
device is tuned on the board. The module's settings are appended by the
wrapper, so module defaults win at every boot while in-game changes still
persist to the writable config.

Save behavior for the power button: `autosave_interval=10` limits SRAM loss
during play, `savestate_auto_save=true` writes an auto state on a clean exit,
and `savestate_auto_load=false` keeps a normal boot from silently loading an
old state. A hard power cut still loses the last few seconds.

### Controllers

BlueZ is enabled. USB pads work immediately through udev and RetroArch
autoconfig. Bluetooth pads are paired once from an SSH session with
`bluetoothctl`; BlueZ reconnects them afterwards. RetroArch assigns player
ports in connection order. The GameSir Nova Lite profile is already present.

### Network share

Samba exposes `roms` writable to the LAN, mapping guest writes to the games
user. SSH stays available for pairing and debugging. The share is a convenience
on a trusted LAN, not an authenticated service; this is documented.

### ROM ingress

Network is the primary path. A USB stick can be mounted manually (or via
`udisksctl`) and copied into the library. There is no automatic import service.

### Library setup

First boot has an empty library. The user drops games into
`roms/<system>/`, then uses Ozone's "Import Content -> Scan Directory" once per
system. Playlists are written to `playlists/`. BIOS files go in `bios/`.
Automatic playlist regeneration is future work.

### Boot and console

For a console-like boot, drop `console=tty0` from the kernel command line but
keep the serial console (`console=ttySAC2,115200n8`) for recovery, add
`quiet loglevel=3`, and let the gaming service own tty1. The watchdog and SD
tuning from `sd-appliance.nix` stay as they are.

## Verification

- `nix flake check --no-build` and evaluation of all options.
- Evaluate the consumer scenarios: no `dataDevice` (library on root), a btrfs
  device with compression options, and a pre-mounted/disko-style `dataDir`.
- Deploy to the running board over SSH before building an image:
  - confirm RetroArch takes DRM master on tty1 and Ozone renders;
  - check `eglinfo`/RetroArch verbose output for the Panfrost renderer;
  - test HDMI audio, 1080p output, and controller hotplug;
  - pair the GameSir over Bluetooth and confirm reconnection;
  - format the SSD, mount it, play a game, and copy a ROM over Samba.
- Then build the image, update the synced copy, and update
  `flash-nixtendo.sh` with the new checksum.

## Decisions from review

These were open in the first draft; the builder settled them as follows:

- **Formatting is manual.** The module never auto-formats. The one-time
  `mkfs.ext4 -L NIXTENDO` is documented, and the drive is identified by size,
  model, and serial before touching it.
- **No drive means an empty console, not a dead one.** The service does not
  hard-require the mount. Config and saves may briefly land on the SD in that
  degraded mode; this is bounded and documented.
- **The games account IDs are optional pins.** The module leaves them unset so
  importers with a uid-1000 user do not collide; the reference host pins 1000
  so ext4 ownership survives a reinstall. Passwd home stays on SD, config and
  saves live on the data mount.
- **Storage is a consumer choice.** `dataDevice = null` (the default) means no
  mount is declared; the library can sit on the SD root, a disko-managed
  mount, or a drive described with `dataDevice`/`dataFsType`/`dataMountOptions`.
  ext4 is the reference default; btrfs and exFAT are accepted, not assumed.
- **disko is compatible, not a dependency.** Consumers who already use disko
  set `dataDir` to its mountpoint and leave `dataDevice = null`.
- **The power button is a clean shutdown.** `SIGTERM` with a 20-second stop
  timeout, `autosave_interval=10`, auto state on exit, no auto-load.
- **HDMI audio is required**, not best-effort.
- **A core that will not build is dropped**, not repaired as part of this work.
- **Recovery is serial plus SSH**, with the frontend restarting on clean exits.

## Left to the builder

- Exact RetroArch setting values for KMS, audio device, refresh rate, and
  integer scaling, tuned on the board.
- Whether the systemd/PAM/tty arrangement needs adjustment on this kernel.
- Whether a Bluetooth dongle needs extra firmware or a specific USB port.
- N64 core options and which games are playable.
- Whether to auto-generate playlists in a later iteration.
- Whether to add a controller-pairing helper later.

## Risks

- Panfrost on KMS may have visual glitches or fail to take the display; this is
  the main unknown and is measured before committing to the image.
- HDMI audio routing may need an explicit ALSA device.
- A missing SSD silently yields an empty library; acceptable, but worth a
  visible message in a later version.
- N64 performance is game-dependent and not promised.
