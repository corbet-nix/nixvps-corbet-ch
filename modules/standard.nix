# SPDX-License-Identifier: MIT OR Apache-2.0
# standard.nix -- baseline profile for sizeable cloud VPS (roughly >= 4 GB RAM,
# several vCPUs, 100 GB+ disk).
#
# The counterpart of tiny-vm.nix and nano.nix for hardware that has room to
# spare: it bounds what can grow without limit (journal, old generations) and
# deliberately does NOT clamp the nix-daemon, so rebuilds use every core.
# Every value is `lib.mkDefault`, so a consumer overrides any single one
# without a fight. Nothing here is site-specific.
#
# Enable via `nixvps.standard.enable = true;`.

{
  config,
  lib,
  ...
}:

let
  cfg = config.nixvps.standard;
in
{
  options.nixvps.standard = {
    enable = lib.mkEnableOption "baseline profile for a sizeable (>= 4 GB) cloud VPS";

    journalMaxUse = lib.mkOption {
      type = lib.types.str;
      default = "1G";
      description = "Upper bound on persistent journal disk usage (`SystemMaxUse=`).";
    };

    journalRuntimeMaxUse = lib.mkOption {
      type = lib.types.str;
      default = "200M";
      description = "Upper bound on the in-memory journal (`RuntimeMaxUse=`).";
    };

    gcOlderThan = lib.mkOption {
      type = lib.types.str;
      default = "14d";
      description = ''
        Age threshold for the weekly Nix garbage collection
        (`--delete-older-than`). Rollback history older than this goes.
      '';
    };
  };

  config = lib.mkIf cfg.enable {
    services.journald.settings.Journal = {
      SystemMaxUse = lib.mkDefault cfg.journalMaxUse;
      RuntimeMaxUse = lib.mkDefault cfg.journalRuntimeMaxUse;
      Compress = lib.mkDefault true;
    };

    # No max-jobs/cores here on purpose: nix's own defaults (`auto`) use all
    # cores, which is right for a box that is not memory-starved.
    nix.settings.auto-optimise-store = lib.mkDefault true;
    nix.gc = {
      automatic = lib.mkDefault true;
      dates = lib.mkDefault "weekly";
      options = lib.mkDefault "--delete-older-than ${cfg.gcOlderThan}";
    };
  };
}
