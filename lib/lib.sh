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

# ---------------- state writing (state law: band state/env.sh) ----------------
# state_set KEY VALUE [EXTRA]
#   Writes:  KEY="VALUE"  # <caller-script> <UTC-stamp> [height=H] [EXTRA]
#   into $STATE_FILE (default: $SCRIPT_DIR/state/env.sh). If KEY already has
#   a line there it is REPLACED in place - never appended, never duplicated;
#   legacy duplicate lines collapse into the one new line. Atomic (temp file
#   + mv). VALUE must be quote- and backslash-free (addresses, numbers, paths).
state_set() {
  local KEY="$1" VAL="$2" EXTRA="${3-}" tmp exist=0 l
  local SRC CALLER STAMP TAG DIR
  if [ -z "$KEY" ] || case "$KEY" in *[!A-Za-z0-9_]*) true;; *) false;; esac; then
    say "state_set: bad KEY '$KEY'"; return 1
  fi
  case "$VAL" in *'"'*|*'\'*) say "state_set: VALUE must not contain quotes/backslashes"; return 1;; esac
  STATE_FILE="${STATE_FILE:-$SCRIPT_DIR/state/env.sh}"
  SRC="${BASH_SOURCE[1]:-unknown}"; CALLER="$(basename "$SRC")"; CALLER="${CALLER%.sh}"
  STAMP="$(date -u +%Y-%m-%dT%H:%M:%SZ)"
  TAG="$CALLER $STAMP"
  [ -n "${HEIGHT:-}" ] && TAG="$TAG height=$HEIGHT"
  [ -n "$EXTRA" ] && TAG="$TAG $EXTRA"
  DIR="$(dirname "$STATE_FILE")"
  mkdir -p "$DIR" || { say "state_set: cannot create $DIR"; return 1; }
  tmp="$(mktemp "$DIR/.state.XXXXXX")" || { say "state_set: mktemp failed"; return 1; }
  if [ -f "$STATE_FILE" ]; then
    while IFS= read -r l || [ -n "$l" ]; do
      case "$l" in
        "$KEY="*) if [ "$exist" = 0 ]; then printf '%s\n' "$KEY=\"$VAL\"  # $TAG"; exist=1; fi ;;
        *) printf '%s\n' "$l" ;;
      esac
    done < "$STATE_FILE" > "$tmp"
  fi
  [ "$exist" = 0 ] && printf '%s\n' "$KEY=\"$VAL\"  # $TAG" >> "$tmp"
  mv "$tmp" "$STATE_FILE" || { rm -f "$tmp"; say "state_set: move failed"; return 1; }
  if [ "$exist" = 1 ]; then say "state     : $KEY updated in place"; else say "state     : $KEY written (new)"; fi
  return 0
}
