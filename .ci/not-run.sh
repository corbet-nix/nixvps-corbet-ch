#!/usr/bin/env bash
# Names the tests this run did not start, so that nobody takes a green run for theirs.
set -euo pipefail
nix eval --no-update-lock-file --raw .#lib.checkSets.on-demand --apply \
  'names: "NOT run, ${toString (builtins.length names)} check(s) that no CI job starts (lib.checkSets.on-demand; by hand: nix build -L .#NAME): ${toString names}\n"'
