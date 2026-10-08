# SPDX-License-Identifier: MIT OR Apache-2.0
# boot-hybrid.nix -- one disk that boots under BOTH BIOS and UEFI, through nixboot.
#
# Cloud providers differ in firmware: many panels still hand out SeaBIOS VMs
# today and may move to UEFI later. This module makes the same disk work in
# either case with Limine in hybrid mode: its BIOS stage lives in the MBR plus a
# GPT BIOS boot partition (type EF02), its UEFI binary sits at the removable
# path \EFI\BOOT\BOOTX64.EFI on the ESP, and both read the same
# <espMountPoint>/limine/limine.conf. No NVRAM write is ever needed.
#
# nixvps does not implement any boot logic. It only answers the VPS-specific
# questions (which disk, which partition) and hands them to nixboot, which owns
# the loader policy and never supports GRUB. The flake wrapper in
# `nixosModules.boot-hybrid` composes nixboot for you (lanzaboote is an optional
# nixboot backend that Limine does not use); this file is the policy only.
#
# The disk layout itself is the consumer's: nixvps never partitions anything.
# It expects a GPT disk with a ~1 MiB BIOS boot partition and a FAT ESP
# mounted at `espMountPoint`.
#
# Enable via `nixvps.boot.hybrid.enable = true;`.

{
  config,
  lib,
  ...
}:

let
  cfg = config.nixvps.boot.hybrid;
in
{
  options.nixvps.boot.hybrid = {
    enable = lib.mkEnableOption "Limine hybrid BIOS + UEFI boot through nixboot";

    disk = lib.mkOption {
      type = lib.types.str;
      default = "/dev/sda";
      description = ''
        Whole disk that receives Limine's BIOS stage 1 (the MBR boot code).
      '';
    };

    biosPartitionIndex = lib.mkOption {
      type = lib.types.ints.positive;
      default = 1;
      description = ''
        1-based GPT index of the BIOS boot partition (type EF02) on `disk`
        that holds Limine's stage 2.
      '';
    };

    espMountPoint = lib.mkOption {
      type = lib.types.str;
      default = "/boot";
      description = ''
        Where the FAT ESP is mounted. Kernels, initrds and the Limine
        binaries for every kept generation live there, so size it for
        `generations`.
      '';
    };

    generations = lib.mkOption {
      type = lib.types.ints.positive;
      default = 10;
      description = "How many system generations stay bootable from the Limine menu.";
    };

    fileChecksums = lib.mkOption {
      type = lib.types.nullOr (
        lib.types.enum [
          "off"
          "warn"
          "enforce"
        ]
      );
      default = "enforce";
      description = ''
        Limine's check of every kernel, initrd and wallpaper against the BLAKE2b
        hash recorded in `limine.conf`. "enforce" refuses to boot a file whose
        hash no longer matches (a corrupted or half-written ESP), "warn" only
        shows a warning, "off" records nothing, and null leaves nixboot (and
        through it nixpkgs) at its own default. Handed to
        `nixboot.loader.fileChecksums` with `mkDefault`, so a consumer may also
        set that option directly.
      '';
    };
  };

  config = lib.mkIf cfg.enable {
    nixboot = {
      enable = true;
      loader = {
        program = "limine";
        # A BIOS-booted VM has no efivarfs, so the firmware never gets an NVRAM
        # entry from us; UEFI finds the loader at the fallback path instead.
        efiVariables = "removable";
        biosDevice = cfg.disk;
        biosPartitionIndex = cfg.biosPartitionIndex;
        fileChecksums = lib.mkDefault cfg.fileChecksums;
      };
      esp.mountPoint = cfg.espMountPoint;
      generations.keep = cfg.generations;
    };

    # nixboot reads the ESP path from esp.mountPoint but does not write the
    # NixOS-level option the Limine installer reads, so keep the two in step.
    boot.loader.efi.efiSysMountPoint = lib.mkDefault cfg.espMountPoint;
  };
}
