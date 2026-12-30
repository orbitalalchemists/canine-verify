#!/usr/bin/env bash
# ============================================================
# 10_keys.sh — key + balance inventory, grantee provisioning
# Project : canine-verify (Orbital Alchemists)
# Role    : pre-flight for the fee-matrix tx scripts (20_fund and up)
# Law     : read-only EXCEPT minting the grantee key when absent;
#           never signs, never broadcasts, always exits 0.
# Usage   : ./10_verify_fees/10_keys.sh   (edit CONFIG per rig; rerun freely — idempotent)
# ============================================================

# ---------------- CONFIG (per rig) ----------------
BIN="$HOME/oa-jackal-homes/oa-68-stageA/canined-baseline"
NODE="tcp://localhost:26657"
KEYRING="$HOME/oa-jackal-homes/oa-testnet-200-dev/smoke-keys"
GRANTER_NAME="smoke-recipient"
GRANTEE_NAME="smoke-grantee"
DENOM="ujkl"
EXPECTED_CHAIN_ID="jackal-testnet-1"
# ---------------------------------------------------

# ---------------- shared helpers (sourced from lib/) ----------------
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$SCRIPT_DIR/../lib/lib.sh"
# rig overrides: untracked config.env in this band dir wins over defaults above
CONFIG_ENV="$SCRIPT_DIR/config.env"
[ -f "$CONFIG_ENV" ] && . "$CONFIG_ENV"

OUTDIR="$(cd "$(dirname "$0")" && pwd)/records"
mkdir -p "$OUTDIR" || { say "CONFIG: cannot create $OUTDIR"; exit 0; }
OUTFILE="$OUTDIR/keys_$(date -u +%Y%m%d_%H%M%S).txt"

main() {

ABOUT="Checks the smoke keyring and ensures smoke-recipient and smoke-grantee exist.
May create ONE new key locally (smoke-grantee) if missing.
No transactions are broadcast - nothing on the chain is changed."
echo "-- what this script does --"
printf '%s\n' "$ABOUT"
printf 'continue? [y/N] '
read -r ANS || ANS=""
case "$ANS" in
  y|Y|yes|YES) echo "confirmed : yes -- proceeding" ;;
  *) echo "confirmed : no -- aborted, nothing done"; exit 0 ;;
esac
  for v in BIN NODE KEYRING GRANTER_NAME GRANTEE_NAME DENOM EXPECTED_CHAIN_ID; do
    eval "val=\$$v"
    case "$val" in ''|'{'*'}') say "CONFIG: $v is empty or unrendered"; return 0;; esac
  done
  [ -x "$BIN" ] || { say "CONFIG: binary not executable: $BIN"; return 0; }

  say "== 10_keys =="
  say "run at    : $(date -u +%Y-%m-%dT%H:%M:%SZ)"

  # 1) node reachability + identity
  say "-- node --"
  ST=$("$BIN" status --node "$NODE" 2>/dev/null)
  if [ -n "$ST" ]; then
    NET=$(printf '%s' "$ST" | jq -r '.NodeInfo.network // ""')
    HEIGHT=$(printf '%s' "$ST" | jq -r '.SyncInfo.latest_block_height // ""')
    CATCHING=$(printf '%s' "$ST" | jq -r '(.SyncInfo.catching_up // false) | tostring')
    say "rpc       : $NODE  chain=$NET height=$HEIGHT catching_up=$CATCHING"
    [ "$NET" = "$EXPECTED_CHAIN_ID" ] || say "  NOTE: chain != expected '$EXPECTED_CHAIN_ID'"
  else
    NET=""
    say "rpc       : $NODE  UNREACHABLE"
    say "  REASON: balances below read na; boot the rig and rerun"
  fi

  # 2) keyring inventory
  say "-- keyring --"
  say "keyring   : $KEYRING"
  "$BIN" keys list --keyring-backend test --home "$KEYRING" 2>/dev/null \
    | grep -E '^- name:|^  address:' || say "  REASON: keys list returned nothing"

  # 3) granter
  say "-- granter --"
  GADDR=$("$BIN" keys show "$GRANTER_NAME" -a --keyring-backend test --home "$KEYRING" 2>/dev/null)
  if [ -n "$GADDR" ]; then
    GBAL=$(bal_of "$GADDR")
    say "$GRANTER_NAME : $GADDR  balance=${GBAL}${DENOM}"
  else
    say "$GRANTER_NAME : MISSING from keyring"
    say "  REASON: fee-matrix tx scripts cannot run without the granter"
  fi

  # 4) grantee — mint if absent (mnemonic captured, never logged)
  say "-- grantee --"
  DADDR=$("$BIN" keys show "$GRANTEE_NAME" -a --keyring-backend test --home "$KEYRING" 2>/dev/null)
  if [ -z "$DADDR" ]; then
    MINT=$("$BIN" keys add "$GRANTEE_NAME" --keyring-backend test --home "$KEYRING" 2>&1)
    DADDR=$(printf '%s' "$MINT" | grep -oE 'jkl1[a-z0-9]+' | head -1)
    if [ -n "$DADDR" ]; then
      say "$GRANTEE_NAME : MINTED $DADDR (mnemonic not logged)"
    else
      say "$GRANTEE_NAME : mint FAILED — keys add produced no address"
    fi
  fi
  if [ -n "$DADDR" ]; then
    DBAL=$(bal_of "$DADDR")
    say "$GRANTEE_NAME : $DADDR  balance=${DBAL}${DENOM}"
  fi

  # 4b) band state — the discovering script writes state (state law)
  if [ -n "$GADDR" ] && [ -n "$DADDR" ]; then
    STATDIR="$SCRIPT_DIR/state"
    mkdir -p "$STATDIR" && {
      cat > "$STATDIR/env.sh" <<EOS
# 10_verify_fees/state/env.sh - discovered facts for this band
# written by 10_keys.sh at $(date -u +%Y-%m-%dT%H:%M:%SZ) height=${HEIGHT:-na}
GRANTER_ADDR="$GADDR"
GRANTEE_ADDR="$DADDR"
EOS
      say "state     : written $STATDIR/env.sh (GRANTER_ADDR, GRANTEE_ADDR)"
    } || say "  NOTE: could not write $STATDIR/env.sh"
  else
    say "state     : NOT written (an address is missing)"
  fi

  # 5) summary
  say "-- summary --"
  say "node_ok   : $([ -n "$ST" ] && echo yes || echo no)  chain=${NET:-na}  height=${HEIGHT:-na}"
  say "granter   : ${GADDR:-missing}  ${GBAL:-na}${DENOM}"
  say "grantee   : ${DADDR:-missing}  ${DBAL:-na}${DENOM}"
  say "record    : $OUTFILE"
  say "== end =="
}

main 2>&1 | tee "$OUTFILE"
exit 0
