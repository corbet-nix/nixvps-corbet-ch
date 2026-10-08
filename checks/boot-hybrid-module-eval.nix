# SPDX-License-Identifier: MIT OR Apache-2.0
# Evaluation check for the boot-hybrid and standard modules: the hybrid disk must reach
# Limine (BIOS + UEFI) through nixboot with GRUB off, and the standard tier must not
# clamp the nix-daemon. Forces the toplevel's assertions without building anything.
{
  pkgs,
  nixpkgs,
  system,
  modules,
}:

let
  cfg =
    (nixpkgs.lib.nixosSystem {
      inherit system;
      modules = modules ++ [
        {
          networking.hostName = "boot-hybrid-test";
          nixvps.boot.hybrid.enable = true;
          nixvps.standard.enable = true;
          fileSystems."/" = {
            device = "/dev/disk/by-label/root";
            fsType = "ext4";
          };
          fileSystems."/boot" = {
            device = "/dev/disk/by-partlabel/boot";
            fsType = "vfat";
          };
          system.stateVersion = "26.05";
        }
      ];
    }).config;
  limine = cfg.boot.loader.limine;
in
assert limine.enable;
assert limine.biosSupport && limine.efiSupport;
assert limine.biosDevice == "/dev/sda" && limine.partitionIndex == 1;
assert limine.efiInstallAsRemovable;
assert !cfg.boot.loader.grub.enable;
assert limine.maxGenerations == 10;
# Checksum verification is on by default and fatal on a mismatch.
assert limine.validateChecksums && limine.panicOnChecksumMismatch;
assert cfg.nix.settings.max-jobs == "auto" && cfg.nix.gc.automatic;
builtins.seq cfg.system.build.toplevel.drvPath (
  pkgs.runCommand "boot-hybrid-module-eval-check" { } ''
    touch "$out"
  ''
)
