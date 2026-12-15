#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
#
# Regression test for this repo's root shape under the derived allowlist
# (standards gate table 0.4.0, owner ruling 2026-12-15: permit-only [permits]).
# Runs scripts/check-root-shape.sh on a copy of the working tree, so the real
# repo is never modified:
#   * as committed, the root passes;
#   * a planted stray root file fails;
#   * withdrawing each declared capability turns exactly its own roots back
#     into drift, with a hint naming that capability.

set -euo pipefail

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

fail() { echo "FAIL: $1" >&2; exit 1; }

copy() { # <dest>: the tracked and untracked-but-not-ignored tree, as a fresh git repo
    mkdir -p "$1"
    (cd "$REPO" && git ls-files -co --exclude-standard -z | tar --null -T - -cf -) | tar -C "$1" -xf -
    git -C "$1" init -q
    # Track what was copied, as the real repo does: the checker skips
    # git-ignored entries, and an ignore rule does not apply to tracked files.
    git -C "$1" add -A -f
}

F="$WORK/tree"; copy "$F"
bash "$F/scripts/check-root-shape.sh" "$F" > "$WORK/out" 2>&1 || { cat "$WORK/out" >&2; fail "the root does not pass as committed"; }
grep -q 'derived: .*crates.*adapters.*schemas.*policies.*sources' "$WORK/out" ||
    fail "the PASS line did not derive the five permitted roots: $(grep derived: "$WORK/out")"

: > "$F/STRAY.adoc"
if bash "$F/scripts/check-root-shape.sh" "$F" > "$WORK/out" 2>&1; then fail "a planted stray root file was accepted"; fi
grep -q 'STRAY.adoc' "$WORK/out" || fail "the failure did not name the stray"
rm "$F/STRAY.adoc"

PROFILE="$F/.machine_readable/rsr-profile.a2ml"
cp "$PROFILE" "$WORK/profile"
withdraw() { # <capability> <root entry that must become drift>...
    local cap="$1"; shift
    sed "s/\"$cap\"[, ]*//; s/, *\]/]/" "$WORK/profile" > "$PROFILE"
    grep -q "\"$cap\"" "$PROFILE" && fail "test setup: could not withdraw $cap"
    if bash "$F/scripts/check-root-shape.sh" "$F" > "$WORK/out" 2>&1; then fail "withdrawing $cap still passed"; fi
    for e in "$@"; do
        grep -qE "^  - $e.*declares '$cap'" "$WORK/out" || fail "withdrawing $cap: $e was not drift naming '$cap'"
    done
    cp "$WORK/profile" "$PROFILE"
}
withdraw rust Cargo.toml Cargo.lock crates/
withdraw zig adapters/
withdraw data-contracts schemas/ policies/ sources/

echo "PASS: root shape is derived from rust, zig and data-contracts, and each withdrawal is caught"
