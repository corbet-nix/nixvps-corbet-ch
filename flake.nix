# SPDX-License-Identifier: MIT OR Apache-2.0
{
  description = "nixvps - NixOS profiles for cloud-hosted VPS hardware of any size";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";

    # Boot policy lives in the nixboot plane repo; nixvps only invokes it (modules/boot-hybrid.nix).
    nixboot = {
      url = "git+https://git.corbet.ch/corbet-nix/nixboot-corbet-ch.git";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs =
    {
      self,
      nixpkgs,
      nixboot,
    }:
    let
      systems = [
        "x86_64-linux"
        "aarch64-linux"
      ];
      forAllSystems = f: nixpkgs.lib.genAttrs systems f;

      allChecks = forAllSystems (
        system:
        {
          profiles-module-eval = import ./checks/profiles-module-eval.nix {
            pkgs = nixpkgs.legacyPackages.${system};
            inherit nixpkgs system;
          };
          cnwd-module-eval = import ./checks/cnwd-module-eval.nix {
            pkgs = nixpkgs.legacyPackages.${system};
            inherit nixpkgs system;
          };
          image-bake-module-eval = import ./checks/image-bake-module-eval.nix {
            pkgs = nixpkgs.legacyPackages.${system};
            inherit nixpkgs system;
            modules = [ self.nixosModules.image-bake ];
          };
          boot-hybrid-module-eval = import ./checks/boot-hybrid-module-eval.nix {
            pkgs = nixpkgs.legacyPackages.${system};
            inherit nixpkgs system;
            modules = [
              self.nixosModules.boot-hybrid
              self.nixosModules.standard
            ];
          };
          lifeline-host-health = import ./checks/lifeline-host-health.nix {
            pkgs = nixpkgs.legacyPackages.${system};
            inherit nixpkgs system;
          };
          lifeline-module-eval = import ./checks/lifeline-module-eval.nix {
            pkgs = nixpkgs.legacyPackages.${system};
            inherit nixpkgs system;
          };
          installer-iso-eval = import ./checks/installer-iso-eval.nix {
            pkgs = nixpkgs.legacyPackages.${system};
            inherit nixpkgs system;
            mkInstallerIso = self.lib.mkInstallerIso;
          };
        }
        // nixpkgs.lib.optionalAttrs (system == "x86_64-linux") {
          lifeline-host-health-vm = import ./checks/lifeline-host-health-vm.nix {
            pkgs = nixpkgs.legacyPackages.${system};
          };
        }
      );
    in
    {
      nixosModules = {
        tiny-vm = ./modules/tiny-vm.nix;
        deploy-target = ./modules/deploy-target.nix;
        nano = ./modules/nano.nix;
        # Generic systemd-repart cloud image bake (ESP + systemd-boot + btrfs
        # root, parameterized), composing nixboot's image artifact. See
        # modules/image-bake.nix for the honest scope note: this is a starting
        # point, not a turnkey per-provider image. Enable via
        # `nixvps.imageBake.enable = true;`, then build the image itself with:
        #   nix build .#nixosConfigurations.<name>.config.system.build.image
        image-bake = {
          imports = [
            nixboot.nixosModules.nixboot
            ./modules/image-bake.nix
          ];
        };
        # Four independently toggleable "never lose a headless tiny VM"
        # mechanisms (connectivity watchdog, sshd lifeline, serial console
        # flight recorder, external heartbeat). See modules/lifeline.nix.
        # Enable via `nixvps.lifeline.<mechanism>.enable = true;`.
        lifeline = ./modules/lifeline.nix;
        # Limine hybrid BIOS + UEFI boot, configured through nixboot (which owns the loader policy
        # and never supports GRUB). The wrapper composes nixboot; lanzaboote is an optional nixboot
        # backend that Limine hosts never need, so it is neither an input nor imported here. A
        # consumer that composes nixboot itself should make nixvps' input follow its own, so the
        # module file is imported once.
        # Enable via `nixvps.boot.hybrid.enable = true;`. See modules/boot-hybrid.nix.
        boot-hybrid = {
          imports = [
            nixboot.nixosModules.nixboot
            ./modules/boot-hybrid.nix
          ];
        };
        # Baseline for sizeable VPS (>= 4 GB): bounded journal, automatic GC, no nix-daemon clamping.
        # Enable via `nixvps.standard.enable = true;`.
        standard = ./modules/standard.nix;
        # Parameterized cnwd node self-recovery watchdog (caller supplies binary package and deployment config).
        # Enable via `nixvps.cnwd.enable = true;`. See modules/cnwd.nix.
        cnwd = ./modules/cnwd.nix;
      };

      lib = {
        mkInstallerIso = import ./lib/mk-installer-iso.nix {
          defaultNixpkgs = nixpkgs;
        };
      };

      # The tests that start a machine. No CI job starts them; a CI run names them as NOT run (.ci/not-run.sh).
      # By hand, on a machine with /dev/kvm: nix build -L .#NAME
      lib.checkSets.on-demand = [
        "lifeline-host-health-vm"
      ];

      # What `nix flake check` builds, here and in CI: every test except those on demand.
      checks = forAllSystems (system: removeAttrs self.legacyPackages.${system} self.lib.checkSets.on-demand);

      # Every test by its name. Not under `checks`, because `nix flake check` builds all there is; of this output it
      # builds nothing.
      legacyPackages = allChecks;

      formatter = forAllSystems (system: nixpkgs.legacyPackages.${system}.nixfmt-rfc-style);
    };
}
