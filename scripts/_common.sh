#!/bin/bash
# _common.sh — Shared helpers for build scripts. Source this, don't run it.

bold()  { printf "\033[1m%s\033[0m\n" "$*"; }
green() { printf "\033[32m%s\033[0m\n" "$*"; }
red()   { printf "\033[31m%s\033[0m\n" "$*"; }
step()  { printf "\n\033[1;34m→ %s\033[0m\n" "$*"; }
die()   { red "error: $*" >&2; exit 1; }

# load_env VAR1 VAR2 ... — source .env and verify required vars exist
load_env() {
    [[ -f ".env" ]] || die ".env not found."
    set -a; source .env; set +a
    for var in "$@"; do
        [[ -n "${!var:-}" ]] || die "Missing $var in .env"
    done
}

# Use the same Sparkle distribution and pinned package checksum as the app.
load_update_signer() {
    SPARKLE_ACCOUNT=org.nflab.browser.updates
    local packages="${NFBROWSER_DERIVED_DATA:-$PWD/.build/DerivedData}/SourcePackages"
    SPARKLE_BIN="$packages/artifacts/sparkle/Sparkle/bin"
    [[ -x "$SPARKLE_BIN/generate_keys" && -x "$SPARKLE_BIN/generate_appcast" && -x "$SPARKLE_BIN/sign_update" ]] ||
        die "Resolve the pinned Sparkle package with ./scripts/test.sh first."
    NF_UPDATE_PUBLIC_KEY="$("$SPARKLE_BIN/generate_keys" --account "$SPARKLE_ACCOUNT" -p)" ||
        die "Missing NF Browser signing key. See SECURITY.md."
    [[ "$NF_UPDATE_PUBLIC_KEY" =~ ^[a-zA-Z0-9+/]{43}=$ ]] || die "Invalid NF Browser public key."
}
