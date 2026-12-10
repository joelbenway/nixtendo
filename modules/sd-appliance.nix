# Copyright (c) Joel Benway
# SPDX-License-Identifier: MIT

{
  config,
  lib,
  ...
}:

let
  cfg = config.nixtendo.sd;
in
{
  options.nixtendo.sd = {
    persistentJournal = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = ''
        Keep the systemd journal on the SD card across reboots.
        Disabled keeps it in RAM, which is lighter on the card but loses
        logs on reboot.
      '';
    };

    consoleRecovery = {
      enable = lib.mkEnableOption "a password-protected console recovery account";
      user = lib.mkOption {
        type = lib.types.str;
        default = "recovery";
        description = "Name of the recovery account.";
      };
      hashedPassword = lib.mkOption {
        type = lib.types.nullOr lib.types.str;
        default = null;
        example = "$6$...";
        description = ''
          Hashed password for the recovery account, created with
          `mkpasswd -m sha-512`. Required when enabled.

          Note: if `services.openssh` password authentication is enabled, this
          account can also log in over SSH. Set
          `services.openssh.settings.PasswordAuthentication = false` to keep it
          console-only.
        '';
      };
    };

    watchdog = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = ''
        Arm the Exynos hardware watchdog through systemd, so a hung system
        reboots instead of staying dead.
      '';
    };

    dirtyWriteback = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = ''
        Batch dirty page writeback to reduce write frequency. Trades less SD
        wear for more data at risk on an unclean power loss.
      '';
    };
  };

  config = lib.mkMerge [
    {
      # Do not update access times on reads.
      fileSystems."/".options = [ "noatime" ];

      # Keep /tmp in RAM instead of on the card (25% of 2 GiB).
      boot.tmp.useTmpfs = lib.mkDefault true;
      boot.tmp.tmpfsSize = lib.mkDefault "25%";

      # Compressed swap in RAM; the card is never used as swap.
      zramSwap.enable = lib.mkDefault true;

      # Deduplicate the store and bound it with weekly GC.
      nix.settings.auto-optimise-store = lib.mkDefault true;
      nix.gc = {
        automatic = lib.mkDefault true;
        dates = lib.mkDefault "weekly";
        options = lib.mkDefault "--delete-older-than 14d";
      };

      services.journald.settings.Journal = {
        Storage = lib.mkDefault (
          if cfg.persistentJournal then "persistent" else "volatile"
        );
        RuntimeMaxUse = lib.mkDefault "64M";
        SystemMaxUse = lib.mkDefault "32M";
      };
    }

    (lib.mkIf cfg.watchdog {
      # Load in initrd so /dev/watchdog exists before PID 1 reads
      # RuntimeWatchdogSec at stage-2 startup.
      boot.initrd.kernelModules = [ "s3c2410_wdt" ];
      systemd.settings.Manager = {
        RuntimeWatchdogSec = lib.mkDefault "30s";
        RebootWatchdogSec = lib.mkDefault "2min";
      };
    })

    (lib.mkIf cfg.consoleRecovery.enable {
      assertions = [
        {
          assertion = cfg.consoleRecovery.hashedPassword != null;
          message = "nixtendo.sd.consoleRecovery.hashedPassword must be set when consoleRecovery.enable is true.";
        }
      ];
      users.users.${cfg.consoleRecovery.user} = {
        isNormalUser = true;
        extraGroups = [ "wheel" ];
        initialHashedPassword = cfg.consoleRecovery.hashedPassword;
      };
    })

    (lib.mkIf cfg.dirtyWriteback {
      boot.kernel.sysctl = {
        "vm.dirty_writeback_centisecs" = 6000;
        "vm.dirty_expire_centisecs" = 12000;
        "vm.dirty_ratio" = 10;
        "vm.dirty_background_ratio" = 5;
      };
    })
  ];
}
