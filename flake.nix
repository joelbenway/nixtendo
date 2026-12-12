# Copyright (c) Joel Benway
# SPDX-License-Identifier: MIT

{
  description = "NixOS SD card image and hardware control package for ODROID-XU4 (OGST N64 Case)";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
  };

  outputs =
    { nixpkgs, ... }:
    let
      # Host architecture for cross-compilation builds
      buildSystem = "x86_64-linux";

      # Package overlay providing Gaming-Kit-Tools and the patched Exynos bootloader.
      # Import this when using the granular modules below; nixosModules.default
      # applies it for you.
      overlay = final: prev: {
        gaming-kit-tools = final.callPackage ./pkgs/gaming-kit-tools.nix { };

        # Bootloader package whose lib/sd_fuse-xu3/ firmware is fused into the image.
        # Patch default memory layout: upstream hardcodes fdt_addr_r at +16M and ramdisk_addr_r at +19M from kernel_addr_r.
        # Modern zImage is ~18M and initrd is ~26M, causing U-Boot sysboot/extlinux to clobber the kernel with FDT and crash on boot.
        nixtendoUboot = prev.odroid-xu3-bootloader.override {
          ubootOdroidXU3 = prev.ubootOdroidXU3.overrideAttrs (old: {
            postPatch = (old.postPatch or "") + ''
              substituteInPlace include/configs/exynos5-common.h \
                --replace-fail 'fdt_addr_r=0x43000000' 'fdt_addr_r=0x46000000' \
                --replace-fail 'ramdisk_addr_r=0x43300000' 'ramdisk_addr_r=0x47000000'
            '';
          });
        };

        # Disable RDMA/InfiniBand support in libpcap to eliminate rdma-core (which fails cross-compilation with CMake Python discovery)
        libpcap = prev.libpcap.override { withRdma = false; };

        # bcachefs-tools fails to compile on 32-bit architectures (armv7l) due to 32-bit time_t/tv_sec type mismatch in fusemount.rs
        bcachefs-tools = prev.bcachefs-tools.overrideAttrs (old: {
          meta = (old.meta or { }) // {
            broken = true;
          };
        });

        # pcsx_rearmed's Makefile refuses to build on 32-bit ARM unless a
        # dynarec is named; nixpkgs passes ARCH but never DYNAREC.
        libretro =
          prev.libretro.overrideScope (
            lfinal: lprev:
            prev.lib.optionalAttrs prev.stdenv.hostPlatform.isAarch32 {
              pcsx-rearmed = lprev.pcsx-rearmed.overrideAttrs (old: {
                makeFlags = old.makeFlags ++ [ "DYNAREC=ari64" ];
              });

              # paraLLEl RSP/RDP are x86/Vulkan only; the board needs the arm
              # dynarec and the HLE RSP/GLideN64 path instead.
              mupen64plus = lprev.mupen64plus.overrideAttrs (old: {
                makeFlags =
                  prev.lib.filter (
                    f:
                    !(prev.lib.hasPrefix "HAVE_PARALLEL_R" f) && !(prev.lib.hasPrefix "WITH_DYNAREC" f)
                  ) old.makeFlags
                  ++ [ "WITH_DYNAREC=arm" ];
              });
            }
          );
      };

      # Self-contained appliance module: the base config plus the overlay it needs.
      defaultModule =
        { ... }:
        {
          imports = [ ./configuration.nix ];
          nixpkgs.overlays = [ overlay ];
        };

      # Cross-compiled NixOS system configuration (x86_64-linux -> armv7l-hf-multiplatform)
      nixosOdroidXU4 = nixpkgs.lib.nixosSystem {
        modules = [
          {
            nixpkgs.buildPlatform = buildSystem;
            nixpkgs.hostPlatform = nixpkgs.lib.systems.examples.armv7l-hf-multiplatform;
            nixpkgs.config.allowUnfree = true;

            # Host-specific bring-up key for this appliance. Importers of
            # nixosModules.default set their own keys instead.
            users.users.root.openssh.authorizedKeys.keys = [
              "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIN5g3ew1GW6xx32IqKfk/Sq8DIKox+LXUooAkAzilNIn"
            ];
          }
          defaultModule
        ];
      };
    in
    {
      # Import into another flake, e.g.:
      #   modules = [ inputs.nixtendo.nixosModules.default ./my-odroid.nix ];
      # nixosModules.default already applies overlays.default.
      nixosModules = {
        default = defaultModule;
        gaming = ./modules/gaming.nix;
        ogst = ./modules/ogst-hardware.nix;
        sdImage = ./modules/sd-image-odroid-xu4.nix;
      };

      # Exported packages on the x86_64-linux host builder
      packages.${buildSystem} = {
        # Primary build target: cross-compiled bootable raw SD card image (.img)
        sdImage = nixosOdroidXU4.config.system.build.sdImage;
        default = nixosOdroidXU4.config.system.build.sdImage;

        # Cross-compiled hardware control tools
        gaming-kit-tools = nixosOdroidXU4.pkgs.gaming-kit-tools;
      };

      # Target NixOS system configuration
      nixosConfigurations = {
        odroid-xu4 = nixosOdroidXU4;
      };

      # Flake overlays
      overlays.default = overlay;
    };
}
