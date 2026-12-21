# examples

Minimal, working, option-accurate example configurations showing how to use
the nixvps modules in a real NixOS flake.

## Minimal example with tiny-vm and deploy-target

**`configuration.nix`** — a complete flake demonstrating:

- `nixvps.tinyVm` enabled with defaults (btrfs tuning, clamped journald,
  nix build parallelism capped to 1/1, weekly GC at 30d)
- `nixvps.deployTarget` enabled to trust a signed binary cache

All values are generic (cache.example.com, a placeholder key); swap in your
own cache URL and signing key before deploying. Delivery (a receiver that
fetches and activates signed targets) is nixdeploy's.

To check parsing: `nix-instantiate --parse configuration.nix`.

## lifeline: all four mechanisms

**`lifeline.nix`** — a complete flake demonstrating `nixvps.lifeline.watchdog`,
`.sshLifeline`, `.console`, and `.heartbeat` enabled together on one host,
with generic values (overlay interface, probe IPs, agent unit, serial
device, monitoring URL) throughout.

To check parsing: `nix-instantiate --parse lifeline.nix`.

## cnwd: node self-recovery watchdog

**`cnwd.nix`** — a complete flake demonstrating `nixvps.cnwd` enabled with a
dummy caller package, two-three synthetic nodes, generic `example.invalid`
API servers and RFC 5737 addresses throughout.

To check parsing: `nix-instantiate --parse cnwd.nix`.

## Per-module quickstart

See the main [README](../README.md) for copy-pasteable per-module snippets
under "Usage".
