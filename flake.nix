{
  description = "NixOS SD card image and hardware control package for ODROID-XU4 (OGST N64 Case)";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
  };

  outputs =
    { self, nixpkgs, ... }:
    let
      # Host architecture for cross-compilation builds
      buildSystem = "x86_64-linux";

      # Package overlay providing Gaming-Kit-Tools and Exynos bootloader binaries
      overlay = final: prev: {
        gaming-kit-tools = final.callPackage ./pkgs/gaming-kit-tools.nix { };

        # Ensure ubootOdroidXU3 exposes /lib/sd_fuse-xu3 firmware binaries (bl1, bl2, tzsw, u-boot-dtb)
        # Patch default memory layout: upstream hardcodes fdt_addr_r at +16M and ramdisk_addr_r at +19M from kernel_addr_r.
        # Modern zImage is ~18M and initrd is ~26M, causing U-Boot sysboot/extlinux to clobber the kernel with FDT and crash on boot.
        ubootOdroidXU3 = prev.odroid-xu3-bootloader.override {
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
      };

      # Cross-compiled NixOS system configuration (x86_64-linux -> armv7l-hf-multiplatform)
      nixosOdroidXU4 = nixpkgs.lib.nixosSystem {
        modules = [
          {
            nixpkgs.buildPlatform = buildSystem;
            nixpkgs.hostPlatform = nixpkgs.lib.systems.examples.armv7l-hf-multiplatform;
            nixpkgs.config.allowUnfree = true;
            nixpkgs.overlays = [ overlay ];
          }
          ./configuration.nix
        ];
      };
    in
    {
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
