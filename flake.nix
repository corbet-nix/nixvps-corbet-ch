# SPDX-License-Identifier: MIT OR Apache-2.0
{
  description = "nixvps - NixOS profiles for cloud-hosted VPS hardware of any size";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";

    # Boot policy lives in the nixboot plane repo; nixvps only invokes it (modules/boot-hybrid.nix).
    nixboot = {
      url = "git+https://git.corbet.ch/corbet-nix/nixboot-corbet-ch.git?allRefs=1";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # nixboot writes boot.lanzaboote.* unconditionally (even for Limine), so those option
    # declarations must exist on every host that composes it. Nothing of lanzaboote is built
    # or enabled: only its module is imported.
    lanzaboote = {
      url = "github:nix-community/lanzaboote";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs =
    {
      self,
      nixpkgs,
      nixboot,
      lanzaboote,
    }:
    let
      systems = [
        "x86_64-linux"
        "aarch64-linux"
      ];
      forAllSystems = f: nixpkgs.lib.genAttrs systems f;
    in
    {
      nixosModules = {
        pull-update = ./modules/pull-update.nix;
        tiny-vm = ./modules/tiny-vm.nix;
        deploy-target = ./modules/deploy-target.nix;
        nano = ./modules/nano.nix;
        # Generic systemd-repart cloud image bake (ESP + systemd-boot + btrfs
        # root, parameterized). See modules/image-bake.nix for the honest
        # scope note: this is a starting point, not a turnkey per-provider
        # image. Enable via `nixvps.imageBake.enable = true;`, then build the
        # image itself with:
        #   nix build .#nixosConfigurations.<name>.config.system.build.image
        image-bake = ./modules/image-bake.nix;
        # Four independently toggleable "never lose a headless tiny VM"
        # mechanisms (connectivity watchdog, sshd lifeline, serial console
        # flight recorder, external heartbeat). See modules/lifeline.nix.
        # Enable via `nixvps.lifeline.<mechanism>.enable = true;`.
        lifeline = ./modules/lifeline.nix;
        # Limine hybrid BIOS + UEFI boot, configured through nixboot (which owns the loader policy
        # and never supports GRUB). The wrapper composes nixboot and the lanzaboote option
        # declarations it requires. A consumer that composes either itself should make nixvps'
        # inputs follow its own, so each module file is imported once.
        # Enable via `nixvps.boot.hybrid.enable = true;`. See modules/boot-hybrid.nix.
        boot-hybrid = {
          imports = [
            nixboot.nixosModules.nixboot
            lanzaboote.nixosModules.lanzaboote
            ./modules/boot-hybrid.nix
          ];
        };
        # Baseline for sizeable VPS (>= 4 GB): bounded journal, automatic GC, no nix-daemon clamping.
        # Enable via `nixvps.standard.enable = true;`.
        standard = ./modules/standard.nix;
      };

      lib = { };

      checks = forAllSystems (
        system:
        {
          image-bake-module-eval = import ./checks/image-bake-module-eval.nix {
            pkgs = nixpkgs.legacyPackages.${system};
            inherit nixpkgs system;
          };
          boot-hybrid-module-eval = import ./checks/boot-hybrid-module-eval.nix {
            pkgs = nixpkgs.legacyPackages.${system};
            inherit nixpkgs system;
            modules = [
              self.nixosModules.boot-hybrid
              self.nixosModules.standard
            ];
          };
          pull-update-generation-guard = import ./checks/pull-update-generation-guard.nix {
            pkgs = nixpkgs.legacyPackages.${system};
          };
          pull-update-module-eval = import ./checks/pull-update-module-eval.nix {
            pkgs = nixpkgs.legacyPackages.${system};
            inherit nixpkgs system;
          };
          lifeline-host-health = import ./checks/lifeline-host-health.nix {
            pkgs = nixpkgs.legacyPackages.${system};
            inherit nixpkgs system;
          };
        }
        // nixpkgs.lib.optionalAttrs (system == "x86_64-linux") {
          lifeline-host-health-vm = import ./checks/lifeline-host-health-vm.nix {
            pkgs = nixpkgs.legacyPackages.${system};
          };
        }
      );

      formatter = forAllSystems (system: nixpkgs.legacyPackages.${system}.nixfmt-rfc-style);
    };
}
