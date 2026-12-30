#!/usr/bin/env bash
# 40_verify_live/10_signature_window.sh - ANODE request (1): validator health check
# Counts our signatures in the last WINDOW_BLOCKS committed blocks via /commit and
# verifies the height is advancing. Read-only: writes a record file and band state.
# ---------------- CONFIG (per rig; band config.env overrides) ----------------
BIN="${BIN:-$HOME/bin/canined}"
NODE="${NODE:-tcp://localhost:26657}"
EXPECTED_CHAIN_ID="${EXPECTED_CHAIN_ID:-jackal-testnet-1}"
WINDOW_BLOCKS="${WINDOW_BLOCKS:-50}"   # committed blocks to inspect
SLEEP_SECS="${SLEEP_SECS:-20}"         # height-advance sample (member ruling: 5s is too short)
VERBOSE="${VERBOSE:-no}"               # yes = per-block lines on console
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"

. "$SCRIPT_DIR/../lib/lib.sh"

OUTDIR="$SCRIPT_DIR/records"
mkdir -p "$OUTDIR" || { say "CONFIG: cannot create $OUTDIR"; exit 0; }

main() {

ABOUT="Checks validator liveness: height advance and our signatures in the
last $WINDOW_BLOCKS committed blocks (RPC /commit). Read-only - nothing on
the chain is changed. Run before AND after an upgrade and diff the records."
echo "-- what this script does --"
printf '%s\n' "$ABOUT"
printf 'continue? [y/N] '
read -r ANS || ANS=""
case "$ANS" in
  y|Y|yes|YES) echo "confirmed : yes -- proceeding" ;;
  *) echo "confirmed : no -- aborted, nothing done"; exit 0 ;;
esac

  say "== 10_signature_window =="
  say "run at    : $(date -u +%Y-%m-%dT%H:%M:%SZ)  host=$(hostname)"

  # 0) prereq - discovery band state (derivation law: addresses come from 00_discovery)
  DSTATE="$SCRIPT_DIR/../00_discovery/state/env.sh"
  [ -f "$DSTATE" ] && . "$DSTATE"
  if [ -z "$CONSENSUS_HEX" ]; then
    say "state     : CONSENSUS_HEX missing - run 00_discovery/10_binary_and_node.sh first"
    return 0
  fi
  # rig override still wins (also lets you audit a NEIGHBOUR by reseating CONSENSUS_HEX)
  CONFIG_ENV="$SCRIPT_DIR/config.env"
  [ -f "$CONFIG_ENV" ] && . "$CONFIG_ENV"

  HTTP_NODE=$(printf '%s' "$NODE" | sed 's|^tcp:|http:|')
  say "rpc       : $NODE  window=$WINDOW_BLOCKS blocks  sample=${SLEEP_SECS}s"

  # 1) height now + chain guard
  ST=$("$BIN" status --node "$NODE" 2>/dev/null)
  if [ -z "$ST" ]; then say "rpc       : UNREACHABLE - boot the rig and rerun"; return 0; fi
  NET=$(printf '%s' "$ST" | jq -r '.NodeInfo.network // ""')
  HEIGHT=$(printf '%s' "$ST" | jq -r '.SyncInfo.latest_block_height // ""')
  [ "$NET" = "$EXPECTED_CHAIN_ID" ] || say "  NOTE: chain=$NET != expected '$EXPECTED_CHAIN_ID'"
  say "height    : $HEIGHT chain=$NET"

  # 2) height-advance check (report, never fail - solo rigs stall)
  A=$HEIGHT
  sleep "$SLEEP_SECS"
  B=$("$BIN" status --node "$NODE" 2>/dev/null | jq -r '.SyncInfo.latest_block_height // ""')
  case "$B" in ''|*[!0-9]*)
    say "  NOTE: height unreadable after ${SLEEP_SECS}s - node stalled mid-run"
    return 0 ;;
  esac
  if [ "$B" = "$A" ]; then
    say "advance   : 0 blocks in ${SLEEP_SECS}s - retrying once"
    sleep "$SLEEP_SECS"
    B=$("$BIN" status --node "$NODE" 2>/dev/null | jq -r '.SyncInfo.latest_block_height // ""')
    case "$B" in ''|*[!0-9]*) say "  NOTE: height unreadable on retry"; return 0 ;; esac
  fi
  ADV=$((B-A))
  [ "$ADV" = 0 ] && say "  NOTE: no advance after retry - reported, not failed"
  say "advance   : +$ADV blocks in ${SLEEP_SECS}s"

  # 3) signature window - last WINDOW_BLOCKS committed blocks (filmed /commit shape)
  C=0; ERRS=0; MISSES=""
  i=0
  while [ "$i" -lt "$WINDOW_BLOCKS" ]; do
    N=$((HEIGHT-i))
    S=$(curl -s "$HTTP_NODE/commit?height=$N" | jq --arg a "$CONSENSUS_HEX" \
        '[.result.signed_header.commit.signatures[]? | select(. != null and .validator_address==$a)] | length')
    case "$S" in
      1) C=$((C+1)); v=yes ;;
      0) v=NO; MISSES="$MISSES $N" ;;
      *) v=ERR; ERRS=$((ERRS+1)) ;;
    esac
    [ "$VERBOSE" = yes ] && say "  block $N : $v"
    i=$((i+1))
  done

  # 4) result + band state (state law)
  say "-- result --"
  say "validator : $CONSENSUS_HEX"
  say "window    : blocks $((HEIGHT-WINDOW_BLOCKS+1))..$HEIGHT ($WINDOW_BLOCKS committed)"
  say "signed    : $C/$WINDOW_BLOCKS"
  say "missed at :${MISSES:- none}"
  say "curl errs : $ERRS"
  state_set SIGN_WINDOW_COUNT "$C"
  state_set SIGN_WINDOW_SIZE "$WINDOW_BLOCKS"
  state_set SIGN_WINDOW_AT_HEIGHT "$HEIGHT"
  state_set SIGN_WINDOW_ADVANCE "$ADV"
}

OUTFILE="$OUTDIR/signature_window_$(date -u +%Y%m%d_%H%M%S).txt"
main 2>&1 | tee "$OUTFILE"
exit 0
