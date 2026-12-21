# SPDX-License-Identifier: MIT OR Apache-2.0
{
  pkgs,
  nixpkgs,
  system,
  modules,
}:

let
  lib = nixpkgs.lib;

  hostModule = {
    networking.hostName = "image-bake-test";
    nixvps.imageBake = {
      enable = true;
      rootSize = "1G";
      imageSize = "10G";
    };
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
  };

  systemConfig =
    (lib.nixosSystem {
      inherit system;
      modules = modules ++ [ hostModule ];
    }).config;

  root = systemConfig.image.repart.partitions."20-root";
  esp = systemConfig.image.repart.partitions."10-esp";
in
# Force the documented build target, including repart's own assertions, without
# building a disk image in this evaluation check.
assert lib.isDerivation systemConfig.system.build.image;
assert systemConfig.nixboot.enable;
assert systemConfig.nixboot.loader.program == "systemd-boot";
assert systemConfig.nixboot.loader.efiVariables == "removable";
assert systemConfig.nixboot.loader.selfHeal;
assert systemConfig.nixboot.imageArtifact.enable;
assert systemConfig.nixboot.imageArtifact.deviceClass == "nixvps";
assert systemConfig.nixboot.imageArtifact.disk.enable;
assert systemConfig.nixboot.imageArtifact.disk.rootSize == "1G";
assert systemConfig.nixboot.imageArtifact.disk.imageSize == "10G";
assert systemConfig.image.repart.imageSize == "10G";
assert esp.repartConfig.Label == "disk-root-ESP";
assert root.repartConfig.Label == "disk-root-root";
assert root.repartConfig.SizeMinBytes == "1G";
assert root.nixStorePrefix == "/@nix/store";
assert
  root.repartConfig.Subvolumes == [
    "/@root"
    "/@nix"
    "/@log"
  ];
assert root.repartConfig.DefaultSubvolume == "/@root";
assert esp.contents."/".source == systemConfig.system.build.nixbootBootArtifact;
assert root.contents ? "/@nix/var/nix/db/db.sqlite";
assert root.contents ? "/@nix/var/nix/db/schema";
assert root.contents ? "/@nix/var/nix/profiles";
assert lib.hasInfix "--check-validity"
  systemConfig.systemd.services.nixvps-store-registration.script;
builtins.seq systemConfig.system.build.image.drvPath (
  pkgs.runCommand "image-bake-module-eval-check" { } ''
    touch "$out"
  ''
)
