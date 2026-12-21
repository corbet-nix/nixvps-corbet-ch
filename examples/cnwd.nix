# SPDX-License-Identifier: MIT OR Apache-2.0
# Minimal example: the cnwd node self-recovery watchdog on one host.
#
# This is a complete flake.nix showing nixvps.nixosModules.cnwd enabled
# with a dummy caller package. All values are generic — swap in your own
# cnwd package, node table, API server endpoints, and credentials wiring
# where indicated.

{
  description = "Example: nixvps cnwd node self-recovery watchdog";

  inputs = {
    nixpkgs.url = "github:nixos/nixpkgs/nixos-unstable";
    nixvps.url = "git+https://git.corbet.ch/corbet-nix/nixvps-corbet-ch.git";
  };

  outputs =
    {
      self,
      nixpkgs,
      nixvps,
    }:
    let
      pkgs = nixpkgs.legacyPackages.x86_64-linux;
      dummyCnwd = (pkgs.writeShellScriptBin "cnwd" "exit 0") // {
        meta.mainProgram = "cnwd";
      };
    in
    {
      nixosConfigurations.example-vm = nixpkgs.lib.nixosSystem {
        system = "x86_64-linux";
        modules = [
          nixvps.nixosModules.cnwd

          {
            networking.hostName = "example-vm";

            # ─── cnwd: parameterized node self-recovery watchdog ──────────
            nixvps.cnwd = {
              enable = true;

              # REQUIRED: caller-supplied cnwd package, providing the
              # `cnwd` executable. Select the real package in production.
              package = dummyCnwd;

              # Optional: package providing the `cbrm` panel CLI; added to
              # the unit PATH when set.
              # cbrmPackage = dummyCbrm;

              # REQUIRED: system user the watchdog service runs as, and
              # the HOME it resolves relative kubeconfigSecret paths
              # against.
              user = "cnwd";
              home = "/var/lib/cnwd";

              # Cluster nodes monitored by cnwd. Must be non-empty when
              # enabled; every vm id must be non-empty and unique.
              nodes = [
                {
                  name = "node-0";
                  vm = "91000";
                  public = "198.51.100.10";
                  backbone = "192.0.2.10";
                  netbird = "203.0.113.10";
                }
                {
                  name = "node-1";
                  vm = "91001";
                  public = "198.51.100.11";
                  backbone = "192.0.2.11";
                  netbird = "203.0.113.11";
                }
                {
                  name = "node-2";
                  vm = "91002";
                  public = "198.51.100.12";
                  backbone = "192.0.2.12";
                }
              ];

              # Kubernetes API server URLs tried in order. Must be
              # non-empty when enabled.
              kubeServers = [
                "https://node-0.example.invalid:6443"
                "https://node-1.example.invalid:6443"
              ];

              # Optional threshold overrides written to the JSON cfg
              # object. Allowed keys: not_ready_min, cooldown,
              # max_failed_attempts, attempt_timeout, stop_timeout,
              # start_timeout, ready_timeout, poll.
              thresholds = {
                not_ready_min = 600;
                cooldown = 3600;
              };
            };

            # Minimal system setup (replace with your actual config).
            system.stateVersion = "24.11";
          }
        ];
      };
    };
}
