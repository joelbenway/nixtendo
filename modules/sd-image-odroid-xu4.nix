# Copyright (c) Joel Benway
# SPDX-License-Identifier: MIT

{
  config,
  lib,
  pkgs,
  modulesPath,
  ...
}:

{
  imports = [
    (modulesPath + "/installer/sd-card/sd-image.nix")
  ];

  # The boot protocol uses generic Syslinux/Extlinux
  boot.loader.grub.enable = lib.mkDefault false;
  boot.loader.generic-extlinux-compatible.enable = lib.mkDefault true;

  # Keep a small number of generations in /boot on the SD card.
  boot.loader.generic-extlinux-compatible.configurationLimit = lib.mkDefault 5;


  sdImage = {
    # Partition gap before partition 1 in MiB.
    # Exynos 5422 iROM bootloader stages reside up to Sector 2111 + tzsw size (~1.3 MiB).
    # Setting firmwarePartitionOffset = 4 (4 MiB = Sector 8192) ensures root/firmware partitions
    # start well after sector 4096 (2 MiB) and never overwrite fused firmware.
    firmwarePartitionOffset = 4;

    # Produce uncompressed raw .img file
    compressImage = lib.mkDefault false;

    # Grow the root partition and ext4 filesystem to fill the card on first boot.
    expandOnBoot = lib.mkDefault true;

    # No files needed in /boot/firmware partition (U-Boot fused directly into MBR sectors)
    populateFirmwareCommands = "";

    # Populate extlinux bootloader configuration and kernel/initrd/dtb into /boot on rootfs
    populateRootCommands = ''
      mkdir -p ./files/boot
      ${config.boot.loader.generic-extlinux-compatible.populateCmd} -c ${config.system.build.toplevel} -d ./files/boot
    '';

    # Low-level fusing routines using binaries from pkgs.ubootOdroidXU3 directly onto the raw disk image
    # Sector 1:    BL1 (bl1.bin.hardkernel)
    # Sector 31:   BL2 (bl2.bin.hardkernel)
    # Sector 63:   U-Boot (u-boot-dtb.bin)
    # Sector 2111: TrustZone Software (tzsw.bin.hardkernel)
    postBuildCommands = ''
      IMAGE="$img"
      dd conv=notrunc bs=512 seek=1    of="$IMAGE" if="${pkgs.nixtendoUboot}/lib/sd_fuse-xu3/bl1.bin.hardkernel"
      dd conv=notrunc bs=512 seek=31   of="$IMAGE" if="${pkgs.nixtendoUboot}/lib/sd_fuse-xu3/bl2.bin.hardkernel.1mb_uboot"
      dd conv=notrunc bs=512 seek=63   of="$IMAGE" if="${pkgs.nixtendoUboot}/lib/sd_fuse-xu3/u-boot-dtb.bin"
      dd conv=notrunc bs=512 seek=2111 of="$IMAGE" if="${pkgs.nixtendoUboot}/lib/sd_fuse-xu3/tzsw.bin.hardkernel"
    '';
  };
}
