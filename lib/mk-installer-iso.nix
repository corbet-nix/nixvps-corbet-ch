# SPDX-License-Identifier: MIT OR Apache-2.0
# Generic NixOS installer ISO for a cloud or VPS provider whose panel boots
# a customer-supplied ISO from a virtual CD drive.
#
# One ISO serves every machine of a provider. It carries one
# systemd-networkd unit per machine in `uplinks`, each matched by that
# machine's MAC address, so whichever machine boots the ISO comes up with
# its own static IPv4/IPv6 addresses and routes while the units of the
# other machines match no NIC. The ISO carries public keys and public
# addresses only, never a private key or a secret.
#
# Boot menu (BIOS/syslinux): after `timeout` seconds it boots the local
# disk (`ONTIMEOUT local` with `COM32 chain.c32` and `APPEND hd0`), so the
# ISO can stay attached in a CD-first boot order without trapping normal
# reboots. `LOCALBOOT 0x80` is not used because it fails under SeaBIOS
# with "Boot failed". Building on nixpkgs'
# `installation-cd-minimal.nix` and syslinux `chain.c32` keeps this to
# maintained upstream components rather than a custom ISO assembler.
#
# Arguments:
#   nixpkgs          nixpkgs tree to build against; defaults to the
#                    nixpkgs this flake pins, overridable so consumers
#                    can pass their own for byte-identical builds
#   system           target system, e.g. "x86_64-linux"
#   name             provider name; names the image
#                    (nixos-installer-<name>.iso)
#   uplinks          machine name -> its systemd.network.networks entry
#                    (matchConfig.MACAddress, address, routes)
#   nameservers      resolvers to configure on the installer
#   authorizedKeys   admin SSH public keys for key-only root SSH
#   kernelPackages   optional function `pkgs -> kernel package set` for the
#                    installer's kernel; null keeps NixOS' default (the
#                    long-term line)
#   zfsPackage       optional function `pkgs -> ZFS package`; needed when the
#                    kernel package set brings its own ZFS; null keeps
#                    NixOS' default
#   timeout          boot menu timeout in seconds (default 30)
#   hostName         installer host name (default "nixos-installer")
#
# Returns the NixOS system of the installer; the image is
# `.config.system.build.isoImage`.
{ defaultNixpkgs }:
{
  nixpkgs ? defaultNixpkgs,
  system,
  name,
  uplinks,
  nameservers,
  authorizedKeys,
  timeout ? 30,
  hostName ? "nixos-installer",
  kernelPackages ? null,
  zfsPackage ? null,
}:
let
  kernel =
    { pkgs, ... }:
    {
      boot.kernelPackages = kernelPackages pkgs;
    };
  zfs =
    { pkgs, ... }:
    {
      boot.zfs.package = zfsPackage pkgs;
    };
in
nixpkgs.lib.nixosSystem {
  inherit system;
  modules =
    nixpkgs.lib.optional (kernelPackages != null) kernel
    ++ nixpkgs.lib.optional (zfsPackage != null) zfs
    ++ [
      "${nixpkgs}/nixos/modules/installer/cd-dvd/installation-cd-minimal.nix"
      (
        { lib, options, ... }:
        {
          networking.hostName = hostName;
          image.baseName = lib.mkForce "nixos-installer-${name}";

          boot.loader.timeout = lib.mkForce timeout;
          # The theme is spliced in before nixpkgs' `DEFAULT boot`; ONTIMEOUT overrides only what a timeout runs.
          isoImage.syslinuxTheme = options.isoImage.syslinuxTheme.default + ''

            ONTIMEOUT local
            LABEL local
            MENU LABEL Boot from the local disk (after the timeout)
            COM32 chain.c32
            APPEND hd0
          '';

          networking.useDHCP = lib.mkForce false;
          networking.useNetworkd = true;
          systemd.network.enable = true;
          # one unit per machine, each matched by that machine's MAC address
          systemd.network.networks = lib.mapAttrs' (
            machine: uplink: lib.nameValuePair "10-${machine}" uplink
          ) uplinks;
          networking.nameservers = nameservers;

          services.openssh.enable = true;
          services.openssh.settings = {
            PermitRootLogin = lib.mkForce "prohibit-password";
            PasswordAuthentication = false;
          };
          users.users.root.openssh.authorizedKeys.keys = authorizedKeys;
          documentation.enable = lib.mkForce false;
        }
      )
    ];
}
