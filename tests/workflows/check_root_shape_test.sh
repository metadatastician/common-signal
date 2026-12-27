#!/usr/bin/env bash
# SPDX-License-Identifier: MPL-2.0
#
# Regression test for scripts/check-root-shape.sh and its derived allowlist:
# baseline (root-allow.txt) plus the root entries that the vendored gate table
# gates ([gates]) or permits ([permits]) on a capability the profile declares.
# Each case is checked both ways: what a declared capability admits, and what
# is refused once the capability is gone.

set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
FIXTURE=$(mktemp -d)
OUT=$(mktemp)
trap 'rm -rf "$FIXTURE" "$OUT"' EXIT

mkdir -p "$FIXTURE/scripts" "$FIXTURE/.machine_readable"
cp "$ROOT/scripts/check-root-shape.sh" "$ROOT/scripts/deed-field.sh" "$FIXTURE/scripts/"
cp "$ROOT/.machine_readable/template-capability-gates.toml" "$FIXTURE/.machine_readable/"
CHECKER="$FIXTURE/scripts/check-root-shape.sh"

printf '%s\n' README.adoc .machine_readable/ scripts/ > "$FIXTURE/.machine_readable/root-allow.txt"
touch "$FIXTURE/README.adoc"

profile() { # capabilities as a TOML array body, e.g. '"rust"'
    printf '[rsr-profile]\nversion = "1.0.0"\ncapabilities = [%s]\n' "$1" \
        > "$FIXTURE/.machine_readable/rsr-profile.a2ml"
}

expect() { # rc pattern description
    local want="$1" pattern="$2" what="$3" got=0
    bash "$CHECKER" "$FIXTURE" > "$OUT" 2>&1 || got=$?
    if [ "$got" -ne "$want" ] || ! grep -q -- "$pattern" "$OUT"; then
        echo "FAIL: $what (rc=$got, wanted $want and /$pattern/)" >&2
        cat "$OUT" >&2
        exit 1
    fi
    echo "ok: $what"
}

# Baseline only.
profile ''
expect 0 '^PASS:' "static allowlist passes with nothing declared"

# [permits] rows: a declared capability MAY carry the entry at the root.
mkdir "$FIXTURE/crates" "$FIXTURE/adapters" "$FIXTURE/schemas" "$FIXTURE/policies" "$FIXTURE/sources"
expect 1 'crates/' "permit-only entries are refused while no capability is declared"
profile '"rust", "zig", "data-contracts"'
expect 0 '^PASS:' "rust, zig and data-contracts permit crates/, adapters/, schemas/, policies/, sources/"
profile '"rust", "zig"'
expect 1 "admitted when the profile declares 'data-contracts'" "dropping data-contracts refuses schemas/, policies/, sources/"

# A permit is never required: a declared capability without the entry passes.
profile '"rust", "zig", "data-contracts"'
rmdir "$FIXTURE/policies"
expect 0 '^PASS:' "a permitted entry that is absent is not reported missing"

# [gates] rows: a root-level gated file is admitted by its capability.
touch "$FIXTURE/Cargo.toml"
expect 0 '^PASS:' "rust admits a root Cargo.toml"
profile '"zig", "data-contracts"'
expect 1 'Cargo.toml' "without rust a root Cargo.toml is refused"

# Nothing a capability does not name is admitted.
profile '"rust", "zig", "data-contracts"'
mkdir "$FIXTURE/junk"
expect 1 'junk/' "an undeclared root directory is refused"
rmdir "$FIXTURE/junk"

# The allowlist is two-way: a required entry that is absent fails.
echo 'CHANGELOG.adoc' >> "$FIXTURE/.machine_readable/root-allow.txt"
expect 1 'CHANGELOG.adoc' "a required allowlist entry that is absent fails"

# The deed's (canon :gates-sha256) pins the vendored gate table: a table that
# drifted from the pin is a setup error (exit 2), not a silent re-read.
sed -i '$d' "$FIXTURE/.machine_readable/root-allow.txt"
rm "$FIXTURE/.machine_readable/rsr-profile.a2ml"
pin="$(sha256sum "$FIXTURE/.machine_readable/template-capability-gates.toml" | cut -d' ' -f1)"
deed() { # gates-sha256
    printf '(repo-deed\n  :schema-version "1.0.0"\n  :canonical-name "fixture"\n  (canon :version "2.2.0" :gates-sha256 "%s")\n  (rsr-profile :version "1.0.0" :capabilities ("rust" "zig" "data-contracts")))\n' "$1" \
        > "$FIXTURE/fixture_chora.deed"
}
echo 'fixture_chora.deed' >> "$FIXTURE/.machine_readable/root-allow.txt"
deed "$pin"
expect 0 '^PASS:' "capabilities are read from the deed's (rsr-profile …) clause"
deed "$(printf '0%.0s' $(seq 64))"
expect 2 'gates-sha256' "a gate table that does not match the deed's pin is refused"

echo "PASS: derived root allowlist admits declared gates and permits and refuses the rest"
