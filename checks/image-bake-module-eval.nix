# SPDX-License-Identifier: MIT OR Apache-2.0
{
  pkgs,
  nixpkgs,
  system,
}:

let
  config =
    (nixpkgs.lib.nixosSystem {
      inherit system;
      modules = [
        ../modules/image-bake.nix
        {
          networking.hostName = "image-bake-test";
          nixvps.imageBake.enable = true;
          boot.loader.systemd-boot.enable = true;
          fileSystems."/" = {
            device = "/dev/disk/by-label/disk-root-root";
            fsType = "btrfs";
            options = [ "subvol=@root" ];
          };
          fileSystems."/boot" = {
            device = "/dev/disk/by-label/disk-root-ESP";
            fsType = "vfat";
          };
          system.stateVersion = "26.05";
        }
      ];
    }).config;
in
# Force the documented build target, including repart's own assertions, without
# building a disk image in this evaluation check.
assert pkgs.lib.isDerivation config.system.build.image;
builtins.seq config.system.build.image.drvPath (
  pkgs.runCommand "image-bake-module-eval-check" { } ''
    touch "$out"
  ''
)
