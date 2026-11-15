{
  config,
  lib,
  pkgs,
  ...
}:

{
  imports = [
    ./modules/ogst-hardware.nix
    ./modules/sd-image-odroid-xu4.nix
  ];

  # Host appliance networking
  networking.hostName = "nixtendo";

  # Hardware target: Samsung Exynos 5422 / ODROID-XU4
  hardware.deviceTree = {
    enable = true;
    name = "exynos5422-odroidxu4.dtb";
    filter = "*exynos5422-odroidxu4.dtb";
  };

  # Generic Extlinux/Syslinux compatible bootloader for U-Boot
  boot.loader.grub.enable = false;
  boot.loader.generic-extlinux-compatible.enable = true;

  # Mainline kernel for armv7l multiplatform
  boot.kernelPackages = pkgs.linuxPackages_latest;

  # Load Exynos DRM driver early in initrd so HDMI display initializes immediately
  boot.initrd.kernelModules = [
    "exynosdrm"
  ];

  # Kernel console parameters for Exynos 5422 serial UART (ttySAC2) and virtual console (tty0 for HDMI)
  # Listing tty0 last makes it the primary system console for systemd and boot output
  boot.kernelParams = [
    "console=ttySAC2,115200n8"
    "console=tty0"
  ];

  # Minimal system closure: disable documentation and man pages
  documentation = {
    enable = false;
    doc.enable = false;
    info.enable = false;
    man.enable = false;
    nixos.enable = false;
  };

  # Strip down desktop/X11 services for an appliance profile
  services.xserver.enable = false;

  # Basic timezone and locale
  time.timeZone = lib.mkDefault "UTC";
  i18n.defaultLocale = lib.mkDefault "en_US.UTF-8";

  # Enable SSH service for appliance management
  services.openssh = {
    enable = true;
    settings = {
      PermitRootLogin = lib.mkDefault "prohibit-password";
      PasswordAuthentication = lib.mkDefault true;
    };
  };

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
