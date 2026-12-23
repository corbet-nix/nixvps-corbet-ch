# SPDX-License-Identifier: MIT OR Apache-2.0
# Evaluation check for lib/mk-installer-iso.nix: a generic NixOS installer
# ISO carrying one MAC-matched systemd-networkd unit per machine, syslinux
# local-disk fallback after the timeout, and key-only root SSH.
{
  pkgs,
  nixpkgs,
  system,
  mkInstallerIso,
}:

let
  lib = nixpkgs.lib;

  # Synthetic test key, assembled from pieces so no full key literal sits
  # on a single source line.
  testSshKey = builtins.concatStringsSep "" [
    "ssh-ed25519 "
    "AAAAC3NzaC1lZDI1NTE5AAAAI"
    "ExampleTestKeyOnly000000000000000000000000"
    " admin@example.invalid"
  ];

  uplinks = {
    node-0 = {
      matchConfig.MACAddress = "02:00:00:00:00:01";
      address = [
        "198.51.100.10/24"
        "2001:db8::10/64"
      ];
      routes = [
        {
          Gateway = "198.51.100.1";
          GatewayOnLink = true;
        }
        {
          Gateway = "2001:db8::1";
          GatewayOnLink = true;
        }
      ];
    };
    node-1 = {
      matchConfig.MACAddress = "02:00:00:00:00:02";
      address = [
        "198.51.100.11/24"
        "2001:db8::11/64"
      ];
      routes = [
        {
          Gateway = "198.51.100.1";
          GatewayOnLink = true;
        }
        {
          Gateway = "2001:db8::1";
          GatewayOnLink = true;
        }
      ];
    };
  };

  nameservers = [
    "198.51.100.53"
    "2001:db8::53"
  ];

  defaultIso = mkInstallerIso {
    inherit system uplinks nameservers;
    name = "example-provider";
    authorizedKeys = [ testSshKey ];
  };

  customIso = mkInstallerIso {
    inherit system uplinks nameservers;
    name = "example-provider";
    authorizedKeys = [ testSshKey ];
    timeout = 15;
    hostName = "custom-installer";
  };

  kernelIso = mkInstallerIso {
    inherit system uplinks nameservers;
    name = "example-provider";
    authorizedKeys = [ testSshKey ];
    kernelPackages = p: p.linuxPackages_latest;
    zfsPackage = p: p.zfs_unstable;
  };

  isoCfg = defaultIso.config;
  customCfg = customIso.config;

  failedAssertions = cfg: builtins.filter (a: !a.assertion) cfg.assertions;

  units = lib.filterAttrs (n: _: lib.hasSuffix ".network" n) isoCfg.systemd.network.units;
  lines = unit: lib.splitString "\n" (lib.toLower unit.text);
  allLines = lib.concatMap lines (lib.attrValues units);
  macLines = lib.filter (l: lib.hasPrefix "macaddress=" l) allLines;

  node0Lines = lines units."10-node-0.network";
  node1Lines = lines units."10-node-1.network";
  hasLine = haystack: want: lib.elem (lib.toLower want) haystack;
in
assert failedAssertions isoCfg == [ ];
assert failedAssertions customCfg == [ ];

# Defaults: host name, image name, boot timeout.
assert isoCfg.networking.hostName == "nixos-installer";
assert isoCfg.image.baseName == "nixos-installer-example-provider";
assert isoCfg.boot.loader.timeout == 30;

# Custom timeout / hostName overrides.
assert customCfg.networking.hostName == "custom-installer";
assert customCfg.boot.loader.timeout == 15;

# The kernel: NixOS' default without `kernelPackages`, the caller's set with it.
assert isoCfg.boot.kernelPackages.kernel.version == pkgs.linuxPackages.kernel.version;
assert
  kernelIso.config.boot.kernelPackages.kernel.version == pkgs.linuxPackages_latest.kernel.version;

assert kernelIso.config.boot.zfs.package.outPath == pkgs.zfs_unstable.outPath;

# Syslinux local-disk fallback after the timeout.
assert lib.hasInfix "ONTIMEOUT local" isoCfg.isoImage.syslinuxTheme;
assert lib.hasInfix "COM32 chain.c32" isoCfg.isoImage.syslinuxTheme;
assert lib.hasInfix "APPEND hd0" isoCfg.isoImage.syslinuxTheme;

# One MAC-matched network unit per machine, exact addresses and gateways,
# and no duplicate MACs across all network units.
assert units ? "10-node-0.network";
assert units ? "10-node-1.network";
assert lib.length macLines == 2;

assert hasLine node0Lines "MACAddress=02:00:00:00:00:01";
assert hasLine node0Lines "Address=198.51.100.10/24";
assert hasLine node0Lines "Address=2001:db8::10/64";
assert hasLine node0Lines "Gateway=198.51.100.1";
assert hasLine node0Lines "Gateway=2001:db8::1";

assert hasLine node1Lines "MACAddress=02:00:00:00:00:02";
assert hasLine node1Lines "Address=198.51.100.11/24";
assert hasLine node1Lines "Address=2001:db8::11/64";
assert hasLine node1Lines "Gateway=198.51.100.1";
assert hasLine node1Lines "Gateway=2001:db8::1";

# Networking mode and resolvers.
assert isoCfg.networking.useDHCP == false;
assert isoCfg.networking.useNetworkd == true;
assert isoCfg.systemd.network.enable == true;
assert isoCfg.networking.nameservers == nameservers;

# Key-only root SSH with the caller-supplied keys.
assert isoCfg.services.openssh.enable == true;
assert isoCfg.services.openssh.settings.PermitRootLogin == "prohibit-password";
assert isoCfg.services.openssh.settings.PasswordAuthentication == false;
assert isoCfg.users.users.root.openssh.authorizedKeys.keys == [ testSshKey ];

# Documentation disabled, and the ISO image derivation exists.
assert isoCfg.documentation.enable == false;
assert lib.isDerivation isoCfg.system.build.isoImage;

# Force the ISO image derivation path (without building the ISO) so the
# whole installer configuration is evaluated.
builtins.seq isoCfg.system.build.isoImage.drvPath (
  builtins.seq customCfg.system.build.isoImage.drvPath (
    pkgs.runCommand "installer-iso-eval-check" { } ''
      touch "$out"
    ''
  )
)
