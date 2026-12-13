# RetroArch Gaming Console Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Turn the Nixtendo image into a RetroArch console that boots straight into Ozone on KMS/DRM, with a reusable `nixtendo.gaming.*` module and storage that works with or without a data drive.

**Architecture:** One new NixOS module, `modules/gaming.nix`, owns the account, the data tree, the optional mount, the wrapped RetroArch, the tty1 systemd service, Samba and Bluetooth. `configuration.nix` opts into the reference ext4 SSD mount and drops the tty0 console. `flake.nix` exports the module for reuse.

**Tech Stack:** NixOS module system, RetroArch 1.22.2 via `pkgs.wrapRetroArch`, libretro cores, systemd/PAM, Samba, BlueZ, Panfrost + Mesa.

**Spec:** `docs/superpowers/specs/2026-12-10-retroarch-gaming-design.md`

## Global Constraints

- Target is cross-compiled `armv7l-hf-multiplatform` from `x86_64-linux`; every package referenced must evaluate for armv7l.
- Every source file keeps the two-line header:
  `# Copyright (c) Joel Benway` / `# SPDX-License-Identifier: MIT`.
- The module never formats, partitions, or guesses a disk. No `dataDevice` means no mount entry.
- No X11 or Wayland may be required. `services.xserver.enable` stays false.
- Values a consumer might override use `lib.mkDefault`, matching `modules/sd-appliance.nix`.
- Run commands from the repo root. In every task, first run
  `export CFG=.#nixosConfigurations.odroid-xu4.config`
  and use `$CFG` below.
- `nix flake check --no-build` must pass at the end of every task.

## Review Focus

- **Absent or unformatted data drive:** the system must boot to an empty console, not hang or restart-loop. Task 2 declares the mount `nofail`; Task 4 keeps the mount out of the unit's `requires`; Task 7 reboots with the drive unplugged.
- **Consumer already using disko:** declaring both would duplicate the mount. Task 2 pins `dataDevice = null` to produce no `fileSystems` entry; Task 7 is not needed for this, the eval is the test.
- **Guest Samba writes:** files must land owned by the games user, not `nobody`. Task 5 pins `force user`/`force group` and greps the generated `smb.conf`; Task 7 copies a ROM over SMB and checks ownership.
- **tty1 ownership:** RetroArch must not fight `getty@tty1` and must have a logind session for DRM master. Task 4 pins `Conflicts`/`Before`/`TTYPath`/`PAMName`; Task 7 checks it takes the display.
- **Black screen or empty core list:** a wrong GL/KMS driver pair or a `libretro_directory` that does not contain the cores fails silently. Task 3 pins both; Task 7 runs `retroarch --verbose` and opens Core Information/Scan Directory.

---

### Task 1: Module skeleton, options, account, library tree

**Files:**
- Create: `modules/gaming.nix`
- Modify: `configuration.nix:12-16` (imports)

**Interfaces:**
- Produces: `config.nixtendo.gaming.{enable,dataDir,dataDevice,dataFsType,dataMountOptions,user,uid,gid,samba.enable,bluetooth.enable,extraCores,settings}`; the `games` user and group; `${dataDir}/{roms,saves,states,bios,playlists,config}` owned by that user. Tasks 2-6 consume these.

- [ ] **Step 1: Write the failing check**

```bash
export CFG=.#nixosConfigurations.odroid-xu4.config
nix eval --raw $CFG.nixtendo.gaming.dataDir
```

Expected: error, `attribute 'nixtendo' does not exist`.

- [ ] **Step 2: Create `modules/gaming.nix` with the option surface and account**

Header first, then:

```nix
{ config, lib, ... }:

let
  cfg = config.nixtendo.gaming;
in
{
  options.nixtendo.gaming = {
    enable = lib.mkEnableOption "the RetroArch gaming console" // { default = true; };

    dataDir = lib.mkOption {
      type = lib.types.str;
      default = "/var/lib/nixtendo";
      description = "Root of the ROM, save, BIOS, playlist and config tree.";
    };

    dataDevice = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      example = "/dev/disk/by-label/NIXTENDO";
      description = "Device to mount at dataDir. null declares no mount.";
    };

    dataFsType = lib.mkOption {
      type = lib.types.str;
      default = "ext4";
      description = "Filesystem type of dataDevice.";
    };

    dataMountOptions = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ "noatime" "nofail" "x-systemd.device-timeout=5" ];
      description = "Mount options for dataDevice.";
    };

    user = lib.mkOption {
      type = lib.types.str;
      default = "games";
      description = "Unprivileged account that owns the library and runs RetroArch.";
    };

    uid = lib.mkOption {
      type = lib.types.nullOr lib.types.int;
      default = null;
      description = "Pinned UID, or null to let NixOS assign one.";
    };

    gid = lib.mkOption {
      type = lib.types.nullOr lib.types.int;
      default = null;
      description = "Pinned GID, or null to let NixOS assign one.";
    };

    samba.enable = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Expose a guest-writable Samba share of the ROM directory.";
    };

    bluetooth.enable = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Enable BlueZ for wireless controllers.";
    };

    extraCores = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
      description = "Extra libretro core attribute names to bundle.";
    };

    settings = lib.mkOption {
      type = lib.types.attrsOf (lib.types.oneOf [ lib.types.str lib.types.int lib.types.bool ]);
      default = { };
      description = "Extra RetroArch settings, merged over the module defaults.";
    };
  };

  config = lib.mkMerge [
    (lib.mkIf cfg.enable {
      assertions = [
        {
          assertion = cfg.user != "root";
          message = "nixtendo.gaming.user must not be root.";
        }
      ];

      users.groups.${cfg.user}.gid = cfg.gid;
      users.users.${cfg.user} = {
        isNormalUser = true;
        uid = cfg.uid;
        group = cfg.user;
        extraGroups = [ "audio" "input" "render" "video" ];
      };

      systemd.tmpfiles.rules = map (
        d: "d ${cfg.dataDir}/${d} 0755 ${cfg.user} ${cfg.user} -"
      ) [ "roms" "saves" "states" "bios" "playlists" "config" ];
    })
  ];
}
```

- [ ] **Step 3: Import it from `configuration.nix`**

Add `./modules/gaming.nix` to the `imports` list.

- [ ] **Step 4: Run the checks**

```bash
nix eval --raw $CFG.nixtendo.gaming.dataDir                # /var/lib/nixtendo
nix eval --raw $CFG.nixtendo.gaming.dataFsType             # ext4
nix eval --raw $CFG.users.users.games.group                # games
nix eval --raw $CFG.users.groups.games.name                # games
nix eval --json $CFG.users.users.games.extraGroups         # ["audio","input","render","video"]
nix eval --json $CFG.systemd.tmpfiles.rules | grep -c '/var/lib/nixtendo/roms 0755 games games'  # 1
nix flake check --no-build
```

- [ ] **Step 5: Commit**

```bash
git add modules/gaming.nix configuration.nix
git commit -m "feat(gaming): add module options, games account, and library tree"
```

---

### Task 2: Optional data mount

**Files:**
- Modify: `modules/gaming.nix` (`config` block)

**Interfaces:**
- Consumes: Task 1 options.
- Produces: `config.fileSystems.${dataDir}` only when `dataDevice != null`, with `device`, `fsType`, `options`; `boot.supportedFilesystems` gains `dataFsType` only when a device is set.

- [ ] **Step 1: Write the failing check**

```bash
nix eval --raw --expr 'let f = builtins.getFlake (toString ./.); in (f.nixosConfigurations.odroid-xu4.extendModules { modules = [ { nixtendo.gaming.dataDevice = "/dev/disk/by-label/NIXTENDO"; } ]; }).config.fileSystems."/var/lib/nixtendo".device'
```

Expected: error, `fileSystems` has no attribute `/var/lib/nixtendo` (no mount is declared yet).

- [ ] **Step 2: Add the conditional mount to `config`**

```nix
    (lib.mkIf (cfg.dataDevice != null) {
      fileSystems.${cfg.dataDir} = {
        device = cfg.dataDevice;
        fsType = cfg.dataFsType;
        options = cfg.dataMountOptions;
      };
      boot.supportedFilesystems = [ cfg.dataFsType ];
    })
```

- [ ] **Step 3: Verify the three consumer scenarios**

```bash
# reference: ext4 by label
nix eval --raw --expr 'let f = builtins.getFlake (toString ./.); in (f.nixosConfigurations.odroid-xu4.extendModules { modules = [ { nixtendo.gaming.dataDevice = "/dev/disk/by-label/NIXTENDO"; } ]; }).config.fileSystems."/var/lib/nixtendo".device'
# btrfs with compression
nix eval --raw --expr 'let f = builtins.getFlake (toString ./.); c = (f.nixosConfigurations.odroid-xu4.extendModules { modules = [ { nixtendo.gaming = { dataDevice = "/dev/disk/by-label/DATA"; dataFsType = "btrfs"; dataMountOptions = [ "compress=zstd:3" "nofail" ]; }; } ]; }).config; in "${c.fileSystems."/var/lib/nixtendo".fsType} ${toString (builtins.elem "btrfs" c.boot.supportedFilesystems)}"'
# disko-style pre-mounted path: no mount declared
nix eval --json --expr 'let f = builtins.getFlake (toString ./.); in (f.nixosConfigurations.odroid-xu4.extendModules { modules = [ { nixtendo.gaming.dataDir = "/mnt/games"; } ]; }).config.fileSystems --apply (fs: builtins.hasAttr "/mnt/games" fs)'
```

Expected: `/dev/disk/by-label/NIXTENDO`, then `btrfs true`, then `false`.

- [ ] **Step 4: Run the checks**

```bash
nix eval --json $CFG.fileSystems --apply 'fs: builtins.hasAttr "/var/lib/nixtendo" fs'   # false
nix eval --json --expr 'let f = builtins.getFlake (toString ./.); in (f.nixosConfigurations.odroid-xu4.extendModules { modules = [ { nixtendo.gaming.dataDevice = "/dev/disk/by-label/NIXTENDO"; } ]; }).config.fileSystems."/var/lib/nixtendo".options' | grep -o nofail   # nofail
nix flake check --no-build
```

- [ ] **Step 5: Commit**

```bash
git add modules/gaming.nix
git commit -m "feat(gaming): add an optional, nofail data mount"
```

---

### Task 3: RetroArch build, cores, and defaults

**Files:**
- Modify: `modules/gaming.nix` (`let` block, `config` block)

**Interfaces:**
- Consumes: `cfg.dataDir`, `cfg.extraCores`, `cfg.settings`.
- Produces: `retroarch` (a `retroarch-with-cores-1.22.2` derivation) in `environment.systemPackages`; the core set; the RetroArch settings; `hardware.graphics.enable`; the `panfrost` module.

- [ ] **Step 1: Write the failing check**

```bash
nix eval --json $CFG.environment.systemPackages --apply 'ps: map (p: p.name) ps' | grep -c retroarch-with-cores
```

Expected: `0`.

- [ ] **Step 2: Add the package to the module `let` block**

`pkgs` joins the function arguments. Use a separate core bundle for `libretro_directory`; the wrapper's `-L` flags are not discoverable by the Ozone core menu.

```nix
  baseCores = [
    "snes9x" "genesis-plus-gx" "nestopia" "fceumm" "gambatte" "mgba"
    "beetle-pce-fast" "fbneo" "pcsx-rearmed" "mupen64plus"
  ];
  cores = baseCores ++ cfg.extraCores;
  corePaths = map (c: pkgs.libretro.${c}) cores;

  coreBundle = pkgs.symlinkJoin {
    name = "nixtendo-retroarch-cores";
    paths = corePaths;
  };

  retroarch = pkgs.wrapRetroArch {
    cores = corePaths;
    settings = {
      video_driver = "gl";
      video_context_driver = "kms";
      audio_driver = "alsa";
      input_driver = "udev";
      joypad_driver = "udev";
      menu_driver = "ozone";
      video_fullscreen = "true";
      libretro_directory = "${coreBundle}/lib/retroarch/cores";
      savefile_directory = "${cfg.dataDir}/saves";
      savestate_directory = "${cfg.dataDir}/states";
      system_directory = "${cfg.dataDir}/bios";
      playlist_directory = "${cfg.dataDir}/playlists";
      config_save_on_exit = "true";
      autosave_interval = "10";
      savestate_auto_save = "true";
      savestate_auto_load = "false";
    } // cfg.settings;
  };
```

- [ ] **Step 3: Add the display stack and package to `config`**

Inside the existing `lib.mkIf cfg.enable` block:

```nix
      hardware.graphics.enable = true;
      boot.kernelModules = [ "panfrost" ];
      environment.systemPackages = [ retroarch ];
```

- [ ] **Step 4: Run the checks**

```bash
nix eval --json $CFG.environment.systemPackages --apply 'ps: map (p: p.name) ps' | grep -o 'retroarch-with-cores-1.22.2'
nix eval --raw $CFG.hardware.graphics.enable        # true
nix flake check --no-build
```

Instantiating the package forces all ten cores; a core that does not evaluate for armv7l fails here.

- [ ] **Step 5: Commit**

```bash
git add modules/gaming.nix
git commit -m "feat(gaming): bundle RetroArch, ten cores, and KMS defaults"
```

---

### Task 4: tty1 session service

**Files:**
- Modify: `modules/gaming.nix` (`config` block)

**Interfaces:**
- Consumes: `retroarch`, `cfg.user`, `cfg.dataDir`.
- Produces: `systemd.services.retroarch`, wanted by `multi-user.target`, owning tty1, with no hard dependency on the data mount.

- [ ] **Step 1: Write the failing check**

```bash
nix eval --raw $CFG.systemd.services.retroarch.serviceConfig.User
```

Expected: error, `attribute 'retroarch' does not exist`.

- [ ] **Step 2: Add the service**

```nix
      systemd.services.retroarch = {
        description = "RetroArch console";
        wantedBy = [ "multi-user.target" ];
        wants = [ "network.target" ] ++ lib.optional cfg.bluetooth.enable "bluetooth.target";
        after = [ "local-fs.target" "systemd-udev-settle.service" ]
          ++ lib.optional cfg.bluetooth.enable "bluetooth.target";
        conflicts = [ "getty@tty1.service" ];
        before = [ "getty@tty1.service" ];
        serviceConfig = {
          User = cfg.user;
          PAMName = "login";
          TTYPath = "/dev/tty1";
          TTYReset = true;
          TTYVHangup = true;
          StandardInput = "tty";
          StandardOutput = "tty";
          StandardError = "journal";
          Environment = [
            "HOME=/home/${cfg.user}"
            "XDG_CONFIG_HOME=${cfg.dataDir}/config"
          ];
          ExecStartPre = "+${pkgs.kbd}/bin/chvt 1";
          ExecStart = "${retroarch}/bin/retroarch";
          Restart = "always";
          RestartSec = 2;
          KillSignal = "SIGTERM";
          TimeoutStopSec = 20;
          SupplementaryGroups = [ "audio" "input" "render" "video" ];
        };
      };
```

- [ ] **Step 3: Run the checks**

```bash
nix eval --raw $CFG.systemd.services.retroarch.serviceConfig.User            # games
nix eval --raw $CFG.systemd.services.retroarch.serviceConfig.TTYPath         # /dev/tty1
nix eval --raw $CFG.systemd.services.retroarch.serviceConfig.PAMName         # login
nix eval --json $CFG.systemd.services.retroarch.serviceConfig.Conflicts      # ["getty@tty1.service"]
nix eval --raw $CFG.systemd.services.retroarch.serviceConfig.KillSignal      # SIGTERM
nix eval --json $CFG.systemd.services.retroarch.serviceConfig.TimeoutStopSec # 20
nix eval --json $CFG.systemd.services.retroarch.wantedBy                     # ["multi-user.target"]
nix eval --json $CFG.systemd.services.retroarch.requires --apply 'r: builtins.filter (n: builtins.match ".*[Nn]ixtendo.*" n != null) r'  # []
nix eval --json $CFG.systemd.services.retroarch.after | grep -c local-fs.target  # 1
nix flake check --no-build
```

- [ ] **Step 4: Commit**

```bash
git add modules/gaming.nix
git commit -m "feat(gaming): start RetroArch on tty1 with a logind session"
```

---

### Task 5: Samba ingress and Bluetooth

**Files:**
- Modify: `modules/gaming.nix` (`config` block)

**Interfaces:**
- Consumes: `cfg.samba.enable`, `cfg.bluetooth.enable`, `cfg.user`, `cfg.dataDir`.
- Produces: `services.samba` with a guest-writable `roms` share forced to the games user; `hardware.bluetooth.enable`.

- [ ] **Step 1: Write the failing check**

```bash
nix eval --raw $CFG.services.samba.settings.roms.path
```

Expected: error, `attribute 'roms' does not exist`.

- [ ] **Step 2: Add Samba and Bluetooth**

```nix
    (lib.mkIf (cfg.enable && cfg.samba.enable) {
      services.samba = {
        enable = true;
        openFirewall = true;
        settings = {
          global."map to guest" = "Bad User";
          global."guest account" = "nobody";
          roms = {
            path = "${cfg.dataDir}/roms";
            browseable = "yes";
            writable = "yes";
            "guest ok" = "yes";
            "force user" = cfg.user;
            "force group" = cfg.user;
            "create mask" = "0664";
            "directory mask" = "0775";
          };
        };
      };
    })

    (lib.mkIf (cfg.enable && cfg.bluetooth.enable) {
      hardware.bluetooth.enable = true;
    })
```

Note: the samba `settings` option is a submodule, so `global` merges with the module default (`security = user`, `invalid users = [ "root" ]`).

- [ ] **Step 3: Run the checks**

```bash
nix eval --json $CFG.services.samba.settings.roms
nix eval --raw $CFG.services.samba.settings.global."map to guest"    # Bad User
nix eval --raw $CFG.services.samba.settings.global.security          # user
nix eval --json $CFG.networking.firewall.allowedTCPPorts | grep -c 445 # 1
nix eval --raw $CFG.hardware.bluetooth.enable                        # true
CONF=$(nix build --no-link --print-out-paths $CFG.environment.etc."samba/smb.conf".source)
grep -E 'force user = games|force group = games|guest ok = yes|path = /var/lib/nixtendo/roms' "$CONF"
nix flake check --no-build
```

- [ ] **Step 4: Commit**

```bash
git add modules/gaming.nix
git commit -m "feat(gaming): add Samba ROM share and Bluetooth controllers"
```

---

### Task 6: Reference host, flake export, documentation

**Files:**
- Modify: `configuration.nix` (kernel params, gaming options)
- Modify: `flake.nix:77-81` (`nixosModules`)
- Modify: `README.md`
- Modify: `docs/superpowers/specs/2026-12-10-retroarch-gaming-design.md:4` (status)

**Interfaces:**
- Consumes: every `nixtendo.gaming` option from Tasks 1-5.
- Produces: the reference appliance configuration and `nixosModules.gaming`.

- [ ] **Step 1: Write the failing check**

```bash
nix eval --raw $CFG.users.users.games.uid     # null before this task
nix eval --json $CFG.boot.kernelParams
```

Expected: `null`, then `["console=ttySAC2,115200n8","console=tty0"]`.

- [ ] **Step 2: Wire the reference host**

In `configuration.nix`, replace the kernel params and add the gaming block:

```nix
  boot.kernelParams = [
    "console=ttySAC2,115200n8"
    "quiet"
    "loglevel=3"
  ];

  nixtendo.gaming = {
    dataDevice = "/dev/disk/by-label/NIXTENDO";
    uid = 1000;
    gid = 1000;
  };
```

- [ ] **Step 3: Export the module from the flake**

```nix
      nixosModules = {
        default = defaultModule;
        gaming = ./modules/gaming.nix;
        ogst = ./modules/ogst-hardware.nix;
        sdImage = ./modules/sd-image-odroid-xu4.nix;
      };
```

- [ ] **Step 4: Set the spec status**

Change `Status: draft for approval` to `Status: approved 2026-12-10`.

- [ ] **Step 5: Document it in `README.md`**

Add a section covering: the console boots to RetroArch; format the data drive once with
`mkfs.ext4 -L NIXTENDO /dev/disk/by-id/<verified device>`; storage alternatives
(`dataDevice = null`, btrfs via `dataFsType`/`dataMountOptions`, disko via `dataDir`);
the Samba `roms` share and that it is guest-writable on the LAN; copying from a
USB stick (`mount`/`udisksctl`, then `cp` into `roms/<system>/`); `bluetoothctl` pairing;
`roms/<system>/` plus one Ozone "Scan Directory" per system; and `enable = false` to opt out.

- [ ] **Step 6: Run the checks**

```bash
nix eval --raw $CFG.users.users.games.uid                        # 1000
nix eval --raw $CFG.users.groups.games.gid                       # 1000
nix eval --raw $CFG.fileSystems."/var/lib/nixtendo".device       # /dev/disk/by-label/NIXTENDO
nix eval --json $CFG.boot.kernelParams                           # ["console=ttySAC2,115200n8","quiet","loglevel=3"]
nix flake show --no-build 2>/dev/null | grep -E 'gaming|odroid-xu4'
nix flake check --no-build
```

- [ ] **Step 7: Commit**

```bash
git add configuration.nix flake.nix README.md docs/superpowers/specs/2026-12-10-retroarch-gaming-design.md
git commit -m "feat(gaming): enable the console on the reference host and document it"
```

---

### Task 7: Verify on the board

**Files:** none (hardware verification; record results in the commit message or a note).

**Interfaces:**
- Consumes: the deployed configuration.

- [ ] **Step 1: Confirm the board is reachable**

```bash
ssh "root@[fe80::21e:6ff:fe36:47c8%eno1]" true
```

- [ ] **Step 2: Deploy without building an image**

```bash
nixos-rebuild switch --flake .#odroid-xu4 \
  --target-host "root@[fe80::21e:6ff:fe36:47c8%eno1]" --use-remote-sudo
```

- [ ] **Step 3: Format and mount the SSD once (skip if already `NIXTENDO`)**

On the board, identify the drive by size, model, and serial, then format:

```bash
lsblk -o NAME,SIZE,MODEL,SERIAL
mkfs.ext4 -L NIXTENDO /dev/disk/by-id/<verified-ata-device>
systemctl daemon-reload
mount /var/lib/nixtendo
findmnt /var/lib/nixtendo
```

Expected: mounted, empty, owned by `games`.

- [ ] **Step 4: Check the session and display**

```bash
systemctl status retroarch --no-pager
journalctl -u retroarch -b --no-pager | tail -40
dmesg | grep -i panfrost
```

Expected: `active (running)`, Ozone visible on the TV, Panfrost initialized. If it is a black screen, read `journalctl` for the chosen video/context driver and adjust `nixtendo.gaming.settings` (this is the spec's main unknown).

- [ ] **Step 5: Check audio, controllers, and the share**

```bash
aplay -l                                   # HDMI card listed
ls /dev/input/by-id                        # pad appears/disappears on hotplug
bluetoothctl                               # scan/trust/pair the GameSir
```

From the workstation:

```bash
smbclient //nixtendo.local/roms -N -c 'ls'
smbclient //nixtendo.local/roms -N -c 'put /etc/hostname test.txt'
```

On the board: `ls -l /var/lib/nixtendo/roms/test.txt` must show `games games`, then delete it.

- [ ] **Step 6: Verify the degraded boot**

Power off, unplug the SSD, boot. Expected: system boots, `retroarch` runs, library is empty, no failed-mount restart loop. Then attach the drive and run `systemctl start var-lib-nixtendo.mount` and `systemctl restart retroarch`; notes written while it was absent stay on the SD card.

- [ ] **Step 7: Commit any tuning**

```bash
git add modules/gaming.nix
git commit -m "fix(gaming): tune RetroArch settings for the board"
```

(Skip if no tuning was needed.)

---

### Task 8: Build and publish the image

**Files:**
- Modify: `/home/joel/Sync/flash-nixtendo.sh` (outside the repo)

- [ ] **Step 1: Build the image**

```bash
nix build .#sdImage --print-out-paths
```

- [ ] **Step 2: Copy it next to the flash script and hash it**

```bash
IMG="$(nix build .#sdImage --no-link --print-out-paths)"
cp -L "$IMG" /home/joel/Sync/
sha256sum "/home/joel/Sync/$(basename "$IMG")"
```

- [ ] **Step 3: Update `flash-nixtendo.sh`**

Point `IMG=` at the new file name and `EXPECTED_SHA=` at the new hash.

- [ ] **Step 4: Verify the script's image and hash agree**

```bash
cd /home/joel/Sync
IMG=$(sed -n 's/^IMG="\$SCRIPT_DIR\/\(.*\)"$/\1/p' flash-nixtendo.sh)
SHA=$(sed -n 's/^EXPECTED_SHA="\(.*\)"$/\1/p' flash-nixtendo.sh)
echo "$SHA  $IMG" | sha256sum -c -
```

Expected: `<file>: OK`.

- [ ] **Step 5: Commit the repo side (if the flake output name changed) and report**

```bash
git status --short
```

The synced image and flash script live outside the repo; mention the new hash in the handoff.
