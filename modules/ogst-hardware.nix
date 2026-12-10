# Copyright (c) Joel Benway
# SPDX-License-Identifier: MIT

{
  config,
  lib,
  pkgs,
  ...
}:

let
  cfg = config.hardware.ogst;

  # Compile Device Tree overlay for ILI9340/ILI9341 display on spi_1 using dtc
  ogstDisplayDtbo = pkgs.runCommand "ogst-display.dtbo" {
    nativeBuildInputs = [ pkgs.buildPackages.dtc ];
  } ''
    dtc -@ -I dts -O dtb -o $out ${../dts/ogst-display.dts}
  '';

  gamingKitTools = pkgs.callPackage ../pkgs/gaming-kit-tools.nix { };
in
{
  options.hardware.ogst = {
    enable = lib.mkEnableOption "ODROID-XU4 OGST Gaming Kit hardware support" // {
      default = true;
    };
  };

  config = lib.mkIf cfg.enable {
    # Compile ogst-display.dts using pkgs.dtc and add it to hardware.deviceTree.overlays
    hardware.deviceTree = {
      enable = true;
      name = lib.mkDefault "exynos5422-odroidxu4.dtb";
      filter = lib.mkDefault "*exynos5422-odroidxu4.dtb";
      overlays = [
        {
          name = "ogst-display";
          dtboFile = ogstDisplayDtbo;
        }
      ];
    };

    # Kernel modules for HDMI DRM and OGST SPI LCD framebuffer driver
    boot.kernelModules = [
      "exynosdrm"
      "spi-s3c64xx"
      "fbtft"
      "fb_ili9340"
    ];

    # Safe-shutdown power button daemon service
    systemd.services.ogst-button-daemon = {
      description = "OGST Gaming Kit Safe-Shutdown Button Daemon";
      wantedBy = [ "multi-user.target" ];
      after = [ "systemd-udev-settle.service" ];
      serviceConfig = {
        Type = "forking";
        ExecStart = "${gamingKitTools}/bin/gpio_button -f '${pkgs.systemd}/bin/systemctl poweroff' -d";
        Restart = "on-failure";
        RestartSec = "5s";
      };
    };

    # Group definitions for device access
    users.groups.video = { };
    users.groups.gpio = { };

    # Udev rules granting video and gpio groups access to /dev/fb* and /dev/gpiochip*
    services.udev.extraRules = ''
      # Framebuffer device access for video group
      KERNEL=="fb[0-9]*", GROUP="video", MODE="0660"
      SUBSYSTEM=="graphics", KERNEL=="fb[0-9]*", GROUP="video", MODE="0660"

      # GPIO device access for gpio group
      KERNEL=="gpiochip[0-9]*", GROUP="gpio", MODE="0660"
      SUBSYSTEM=="gpio", KERNEL=="gpiochip[0-9]*", GROUP="gpio", MODE="0660"
      SUBSYSTEM=="gpio", KERNEL=="gpio*", GROUP="gpio", MODE="0660"
    '';

    # Install gaming-kit-tools into system environment
    environment.systemPackages = [
      gamingKitTools
    ];
  };
}
