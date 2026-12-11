# Copyright (c) Joel Benway
# SPDX-License-Identifier: MIT

{
  config,
  lib,
  ...
}:

let
  cfg = config.nixtendo.gaming;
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
  ];
}
