#!/usr/bin/env bash
# Execute the manifest's nix checks with content-keyed result reuse.
set -euo pipefail
exec 2>&1
: "${CCID_BIN:?Missing verified ccid job runtime}"
: "${CI_COMMIT_SHA:?Missing verified source revision}"
: "${CI_REPOSITORY_URL:?Missing canonical repository identity}"
: "${CHECKS:?Missing declared check selection}"
case "$CHECKS" in
  "native,eval,list"|"native,list"|all-systems) ;;
  *) echo "CHECKS must be 'native,eval,list', 'native,list' or 'all-systems', got: $CHECKS" >&2; exit 2 ;;
esac
cache_root=${CI_CACHE_ROOT:-${CARGO_HOME:-}}
[[ $cache_root = /* ]] || { echo 'An absolute persistent CI_CACHE_ROOT or CARGO_HOME is required' >&2; exit 2; }
namespace=$(printf '%s' "$CI_REPOSITORY_URL" | sha256sum | cut -c1-24)
state="$cache_root/ccid-cached/$namespace"
toolchains=${CI_TOOLCHAIN_ROOT:-$cache_root/ccid-cached/toolchains}
[[ $toolchains = /* ]] || { echo 'CI_TOOLCHAIN_ROOT must be absolute' >&2; exit 2; }
mkdir -p "$state" "$toolchains"
exec 9>"$state/lock"
flock -w "${CI_TIMEOUT:-2700}" 9
mkdir -p "$state/moon-cache/hashes" "$state/moon-cache/outputs" "$state/moon-home"
mkdir -p .moon/cache
ln -s "$state/moon-cache/hashes" .moon/cache/hashes
ln -s "$state/moon-cache/outputs" .moon/cache/outputs
# Tool installation is an explicit part of this job, in persistent CI storage.
# `ccid cached` requires moon on PATH: provision moon+proto from the same Nix
# pin and assert the actual versions (moon 2.4.6, proto 0.59.0 at this pin).
tool_source=github:NixOS/nixpkgs/b7c2ada94fe99c15b0dbcf4d11fd7850b957a436
tool_paths=$(nix build --no-link --print-out-paths "$tool_source#moon" "$tool_source#proto")
for path in $tool_paths; do PATH="$path/bin:$PATH"; done
export PROTO_HOME="$toolchains/proto"
export MOON_HOME="$state/moon-home"
export PROTO_AUTO_CLEAN=false PROTO_TELEMETRY=false PROTO_YES=true
export PATH="$(dirname "$CCID_BIN"):$PROTO_HOME/shims:$PROTO_HOME/bin:$PATH"
export ARTIFACT_ROOT="${ARTIFACT_ROOT:-$state/release-artifacts}"
mkdir -p "$ARTIFACT_ROOT"
[[ "$ARTIFACT_ROOT" = /* ]] || { echo "ARTIFACT_ROOT must be absolute" >&2; exit 2; }
export SOURCE_SHA256="$(git archive --format=tar HEAD | sha256sum | cut -d ' ' -f 1)"
export CCID_SOURCE_REVISION="$CI_COMMIT_SHA"
"$CCID_BIN" render --repo "$PWD" --check
nix --version
moon --version
proto --version
nix flake metadata --no-update-lock-file
for check in ${CHECKS//,/ }; do
  "$CCID_BIN" cached --repo "$PWD" --check "$check"
  test -s ".ccid/results/$check.jsonl"
done

# The tests on demand are not built here, but each still has to evaluate. One nix process each: all in one take too much memory.
names=$(nix eval --no-update-lock-file --raw .#lib.checkSets.on-demand.x86_64-linux --apply 'c: toString (builtins.attrNames c)')
broken=
for name in $names; do
  echo "evaluating $name (not built)"
  nix eval --no-update-lock-file --raw ".#lib.checkSets.on-demand.x86_64-linux.$name.drvPath" || broken+=" $name"
  echo
done

# A green run says nothing about the tests that start a machine: name the ones this run left out.
nix eval --raw --no-update-lock-file .#lib.checkSets.on-demand.x86_64-linux --apply 'c: let n = builtins.attrNames c; in "NOT run, ${toString (builtins.length n)} check(s) that no CI job starts (lib.checkSets.on-demand; by hand: nix build .#lib.checkSets.on-demand.x86_64-linux.NAME): ${builtins.concatStringsSep " " n}\n"'
[ -z "$broken" ] || { echo "tests on demand that no longer evaluate:$broken" >&2; exit 1; }
