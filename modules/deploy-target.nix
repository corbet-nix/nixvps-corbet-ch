# SPDX-License-Identifier: MIT OR Apache-2.0
# deploy-target.nix — the guest's cache trust: it configures a node to TRUST a
# signed binary cache and nothing else.
#
# A node running this module SUBSTITUTES signed closures from the configured
# cache(s) and never builds them on-box: `nix.settings.require-sigs = true`
# means the daemon only accepts store paths whose signature matches one of
# `trustedPublicKeys`; an unsigned or wrongly-signed path is refused even if
# the cache offering it is reachable.
#
# What it no longer does (removed 2026-11-05, when no consumer was left): the
# inbound deploy identity (`deployAuthorizedKeys`), the staging directory
# (`stagingDir`), the substitution clamp (`httpConnections`,
# `downloadBufferSize`) and the in-place delivery ceiling
# (`maxInplaceDeltaBytes`). Delivery belongs to nixdeploy, whose receiver owns
# those limits and renders the daemon clamp itself; the pull-based updater
# (`pull-update.nix`) went at the same time for the same reason.
#
# Enable via options.nixvps.deployTarget.enable; every setting defaults to
# empty/neutral, so enabling with no other options changes nothing except
# honoring require-sigs. Concrete caches and keys belong in a private consumer.

{ config, lib, ... }:

let
  cfg = config.nixvps.deployTarget;
in
{
  options.nixvps.deployTarget = {
    enable = lib.mkEnableOption "trust a signed binary cache (require-sigs and the cache's public keys)";

    caches = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
      description = ''
        Signed binary cache URLs to substitute closures from, e.g.
        "https://cache.example.com". Added to `nix.settings.substituters`
        alongside whatever is already configured; does not replace nixpkgs'
        own defaults.
      '';
    };

    trustedPublicKeys = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
      description = ''
        The cache's signing public key(s), e.g.
        "cache.example.com-1:base64-encoded-key=". REQUIRED for anything
        from `caches` to actually be substituted: `require-sigs` is on by
        default, so an unsigned or unrecognized-key closure is refused even
        though the cache itself is reachable.
      '';
    };

    requireSigs = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = ''
        Whether the nix daemon requires a valid signature (from
        `trustedPublicKeys` or another trusted key) before accepting any
        substituted path. Leave this on unless you have a specific reason
        to trust unsigned closures.
      '';
    };
  };

  config = lib.mkIf cfg.enable {
    nix.settings = {
      substituters = lib.mkAfter cfg.caches;
      trusted-public-keys = lib.mkAfter cfg.trustedPublicKeys;
      require-sigs = cfg.requireSigs;
    };
  };
}
