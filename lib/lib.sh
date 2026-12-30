#!/usr/bin/env bash
# ============================================================
# lib/lib.sh — shared helpers for the canine-verify scripts
# Law     : helpers ONLY. CONFIG, the confirm gate, and all
#           test logic stay in the individual scripts.
#           A helper joins this file only when 2+ scripts need it.
# Sourced : each script does, right after its CONFIG block:
#             SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
#             . "$SCRIPT_DIR/../lib/lib.sh"
# Depends : helpers read caller CONFIG vars at call time
#           (BIN, NODE, DENOM, KEYRING, CHAIN_ID).
# ============================================================

say() { if [ "$#" -eq 0 ]; then cat; else printf '%s\n' "$*"; fi; }

num() { case "$1" in ''|*[!0-9]*) return 1;; *) return 0;; esac; }

bal_of() { # $1 address -> ujkl amount, or "na" if unreadable
  local b
  b=$("$BIN" query bank balances "$1" --node "$NODE" --output json 2>/dev/null \
      | jq -r --arg d "$DENOM" '.balances[]? | select(.denom==$d).amount')
  printf '%s' "${b:-na}"
}

# sign + broadcast a prepared unsigned tx; echoes "code height gas hash"
sign_bcast() { # $1 unsigned path, $2 signed path, $3 signer name
  "$BIN" tx sign "$1" --from "$3" \
    --keyring-backend test --home "$KEYRING" --chain-id "$CHAIN_ID" \
    --node "$NODE" --sign-mode direct \
    --output-document "$2" 2>&1 | say
  [ -s "$2" ] || { printf 'SIGN FAILED'; return; }
  "$BIN" tx broadcast "$2" --node "$NODE" --broadcast-mode block 2>&1 | tee "${2%.json}-broadcast.txt"
}

parse() { # $1 broadcast output; sets BCODE BHT BGAS BHASH
  BCODE=$(printf '%s' "$1" | grep -m1 '^code:'  | awk '{print $2}' | tr -d '"')
  BHT=$(printf '%s'   "$1" | grep -m1 '^height:'| awk '{print $2}' | tr -d '"')
  BGAS=$(printf '%s'  "$1" | grep -m1 '^gas_used:' | awk '{print $2}' | tr -d '"')
  BHASH=$(printf '%s' "$1" | grep -m1 '^txhash:' | awk '{print $2}')
}
