# SPDX-License-Identifier: MIT OR Apache-2.0
# Minimal example: two nixvps modules enabled and wired together.
#
# This is a complete flake.nix that pulls nixvps and shows how to enable
# tiny-vm and deploy-target on a single host. All settings are generic, no
# site-specific values — swap in your own cache URL and key where indicated.
# Delivery itself (a receiver that fetches and activates signed targets) is
# nixdeploy's and not part of this example.

{
  description = "Example: nixvps tiny-vm and deploy-target in one config";

  inputs = {
    nixpkgs.url = "github:nixos/nixpkgs/nixos-unstable";
    nixvps.url = "git+https://git.corbet.ch/corbet-nix/nixvps-corbet-ch.git?allRefs=1";
  };

  outputs =
    {
      self,
      nixpkgs,
      nixvps,
    }:
    {
      nixosConfigurations.example-vm = nixpkgs.lib.nixosSystem {
        system = "x86_64-linux";
        modules = [
          # Enable both nixvps modules
          nixvps.nixosModules.tiny-vm
          nixvps.nixosModules.deploy-target

          # Configuration for this host
          {
            networking.hostName = "example-vm";

            # ─── tiny-vm: conservative baseline for small cloud VMs ───────────
            nixvps.tinyVm.enable = true;
            # Defaults: compress=zstd, noatime, space_cache=v2 on btrfs root;
            # journald capped at 200M persistent / 50M in-memory; nix max-jobs=1
            # cores=1; auto-gc weekly older than 30d; bootloader limited to 10 generations;
            # rm/cp/mv aliased to their -i (confirm-before-clobber) forms.
            # Override any:
            # nixvps.tinyVm.journalMaxUse = "100M";
            # nixvps.tinyVm.nixCores = 2;
            # nixvps.tinyVm.gcOlderThan = "7d";

            # ─── deploy-target: trust a signed cache ──────────────────────────
            nixvps.deployTarget.enable = true;
            nixvps.deployTarget = {
              # Add to nix.settings.substituters. Empty by default (no-op).
              caches = [ "https://cache.example.com" ];

              # Public keys of the cache(s) above. Required if you want
              # substitution to actually work; require-sigs is on by default.
              # Format: "cache-hostname-N:base64-encoded-key="
              # This is a PLACEHOLDER — replace with your actual key.
              trustedPublicKeys = [
                "cache.example.com-1:YourActualBase64EncodedPublicKeyHere="
              ];

              # Whether the nix daemon requires a signature on substituted paths.
              # true by default; only disable if you're testing unsigned caches.
              requireSigs = true;
            };

            # Minimal system setup (replace with your actual config)
            users.users.root.initialPassword = "changeme";
            services.openssh.enable = true;
            system.stateVersion = "24.11";
          }
        ];
      };
    };
}
