# Copyright (c) Joel Benway
# SPDX-License-Identifier: MIT

{
  config,
  lib,
  pkgs,
  ...
}:

let
  cfg = config.nixtendo.gaming;

  baseCores = [
    "snes9x"
    "genesis-plus-gx"
    "nestopia"
    "fceumm"
    "gambatte"
    "mgba"
    "beetle-pce-fast"
    "fbneo"
    "pcsx-rearmed"
    "mupen64plus"
  ];
  cores = baseCores ++ cfg.extraCores;
  corePaths = map (c: pkgs.libretro.${c}) cores;

  # The wrapper's -L flags are not discoverable by the Ozone core menu, so the
  # cores also get a stable directory to scan.
  coreBundle = pkgs.symlinkJoin {
    name = "nixtendo-retroarch-cores";
    paths = corePaths;
  };

  # The wrapper interpolates every value into a quoted string; booleans must
  # become "true"/"false" rather than failing evaluation.
  extraSettings = lib.mapAttrs (
    _: v: if builtins.isBool v then lib.boolToString v else toString v
  ) cfg.settings;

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
    } // extraSettings;
  };
in
{
  options.nixtendo.gaming = {
    enable = lib.mkEnableOption "the RetroArch gaming console" // {
      default = true;
    };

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
      default = [
        "noatime"
        "nofail"
        "x-systemd.device-timeout=5"
      ];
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
      type = lib.types.attrsOf (lib.types.oneOf [
        lib.types.str
        lib.types.int
        lib.types.bool
      ]);
      default = { };
      description = "Extra RetroArch settings, merged over the module defaults.";
    };
  };

  config = lib.mkMerge [
    (lib.mkIf cfg.enable {
      hardware.graphics.enable = lib.mkDefault true;
      environment.systemPackages = [ retroarch ];

      systemd.services.retroarch = {
        description = "RetroArch console";
        wantedBy = [ "multi-user.target" ];
        wants =
          [ "network.target" ] ++ lib.optional cfg.bluetooth.enable "bluetooth.target";
        after =
          [ "local-fs.target" "systemd-udev-settle.service" ]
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
          SupplementaryGroups = [
            "audio"
            "input"
            "render"
            "video"
          ];
        };
      };

      assertions = [
        {
          assertion = cfg.user != "root";
          message = "nixtendo.gaming.user must not be root.";
        }
      ];

      users.groups.${cfg.user}.gid = lib.mkDefault cfg.gid;
      users.users.${cfg.user} = {
        isNormalUser = lib.mkDefault true;
        uid = lib.mkDefault cfg.uid;
        # isNormalUser itself defaults the primary group to "users".
        group = lib.mkOverride 900 cfg.user;
        extraGroups = [
          "audio"
          "input"
          "render"
          "video"
        ];
      };

      systemd.tmpfiles.rules = map (
        d: "d ${cfg.dataDir}/${d} 0755 ${cfg.user} ${cfg.user} -"
      ) [
        "roms"
        "saves"
        "states"
        "bios"
        "playlists"
        "config"
      ];
    })

    (lib.mkIf (cfg.dataDevice != null) {
      fileSystems.${cfg.dataDir} = {
        device = cfg.dataDevice;
        fsType = cfg.dataFsType;
        options = cfg.dataMountOptions;
      };
      boot.supportedFilesystems = [ cfg.dataFsType ];
    })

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
  ];
}
