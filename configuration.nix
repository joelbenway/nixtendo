# Copyright (c) Joel Benway
# SPDX-License-Identifier: MIT

{
  config,
  lib,
  pkgs,
  ...
}:

{
  imports = [
    ./modules/gaming.nix
    ./modules/ogst-hardware.nix
    ./modules/sd-appliance.nix
    ./modules/sd-image-odroid-xu4.nix
  ];

  # Host appliance networking
  networking.hostName = lib.mkDefault "nixtendo";

  # Hardware target: Samsung Exynos 5422 / ODROID-XU4
  hardware.deviceTree = {
    enable = true;
    name = "exynos5422-odroidxu4.dtb";
    filter = "*exynos5422-odroidxu4.dtb";
  };

  # Generic Extlinux/Syslinux compatible bootloader for U-Boot is configured in
  # modules/sd-image-odroid-xu4.nix.

  # Mainline kernel for armv7l multiplatform
  boot.kernelPackages = lib.mkDefault pkgs.linuxPackages_latest;

  # gpio_button (OGST power button) uses the legacy /sys/class/gpio interface,
  # which the default multiplatform kernel config leaves disabled.
  # shortcut: the tool hardcodes sysfs GPIO 24 (gpx2-0 base on this SoC); if the
  # dynamic gpiochip base changes, derive it from /sys/class/gpio/gpiochip*/label.
  boot.kernelPatches = [
    {
      name = "enable-gpio-sysfs";
      patch = null;
      structuredExtraConfig = with lib.kernel; {
        GPIO_SYSFS = yes;
        GPIO_SYSFS_LEGACY = yes;
      };
    }
  ];

  # Load Exynos DRM driver early in initrd so HDMI display initializes immediately
  boot.initrd.kernelModules = [
    "exynosdrm"
  ];

  # Panfrost drives the Mali-T628 through Mesa. This is host hardware, so it
  # stays out of the reusable gaming module.
  boot.kernelModules = [ "panfrost" ];

  # Cross-building Mesa's LLVM/clang drivers for armv7l needs a compiler that
  # runs on the board, which trips an upstream libgomp build failure. On this
  # device only panfrost (no LLVM) is needed, so build a trimmed Mesa with
  # build-platform LLVM tools; the defaults stay untouched on real desktops.
  hardware.graphics.package = lib.mkIf (pkgs.stdenv.hostPlatform.system == "armv7l-linux") (
    (pkgs.mesa.override {
      llvmPackages = pkgs.buildPackages.llvmPackages;
      mesa-libclc = pkgs.buildPackages.mesa-libclc;
      spirv-llvm-translator = pkgs.buildPackages.spirv-llvm-translator;
      galliumDrivers = [ "panfrost" ];
      vulkanDrivers = [ ];
      vulkanLayers = [ ];
      withValgrind = false;
    }).overrideAttrs (old: {
      mesonFlags = builtins.filter (f: !(lib.hasPrefix "-Dgallium-rusticl" f)) old.mesonFlags ++ [
        # Panfrost has no VA-API or OpenCL need; both drag LLVM in.
        "-Dgallium-va=disabled"
        "-Dgallium-rusticl=false"
        "-Dllvm=disabled"
      ];
      # postFixup RPATHs the Rusticl library, which rusticl=false does not build.
      postFixup = builtins.replaceStrings [ "$opencl/lib/libRusticlOpenCL.so" ] [ "" ] old.postFixup;
      # No OpenCL/Vulkan here, so these outputs would stay missing entirely.
      postInstall = old.postInstall + "\nmkdir -p $opencl $spirv2dxil";
    })
  );

  # Kernel console parameters for the Exynos 5422 serial UART (ttySAC2). The
  # tty0 console is left out so the RetroArch session owns the display; the
  # serial console stays for recovery.
  boot.kernelParams = lib.mkAfter [
    "console=ttySAC2,115200n8"
    "quiet"
    "loglevel=3"
  ];

  # The reference appliance is a console: RetroArch runs on the internal SSD
  # library, with a pinned uid/gid so ext4 ownership survives a reflash.
  nixtendo.gaming = {
    dataDevice = "/dev/disk/by-label/NIXTENDO";
    uid = 1000;
    gid = 1000;
  };

  # Minimal system closure: disable documentation and man pages
  documentation = {
    enable = false;
    doc.enable = false;
    info.enable = false;
    man.enable = false;
    nixos.enable = false;
  };

  # Strip down desktop/X11 services for an appliance profile
  services.xserver.enable = lib.mkDefault false;

  # Basic timezone and locale
  time.timeZone = lib.mkDefault "UTC";
  i18n.defaultLocale = lib.mkDefault "en_US.UTF-8";

  # Enable SSH service for appliance management
  services.openssh = {
    enable = lib.mkDefault true;
    settings = {
      PermitRootLogin = lib.mkDefault "prohibit-password";
      PasswordAuthentication = lib.mkDefault true;
    };
  };

  # SSH authorized keys are host-specific: callers set
  # users.users.<name>.openssh.authorizedKeys.keys themselves.

  # Publish the hostname over mDNS so it is reachable as <host>.local on a
  # direct link with no DHCP server.
  services.avahi.enable = true;

  # Enable Flakes and experimental commands
  nix.settings = {
    experimental-features = [
      "nix-command"
      "flakes"
    ];
  };

  # Appliance management packages
  environment.systemPackages = with pkgs; [
    dtc
    evtest
    htop
    i2c-tools
    screen
    usbutils
  ];

  system.stateVersion = "24.11";
}
