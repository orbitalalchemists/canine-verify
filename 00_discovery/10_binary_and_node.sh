#!/usr/bin/env bash
# ============================================================
# 10_binary_and_node.sh — environment discovery (READ-ONLY, run first)
# Project : canine-verify (Orbital Alchemists)
# Purpose : capture, in order, every fact later scripts rely on:
#           binary -> node -> node home -> keyring -> balances.
#           Rerun at every rung of the ladder (baseline dev,
#           upgraded dev, testnet, mainnet); the diff between
#           records is the evidence.
# Law     : strictly read-only; always exits 0; output teed to
#           discovery/ as a timestamped record.
# Format  : all project scripts start with user-adjustable CONFIG,
#           then run sequentially. (See NOTES.md.)
# Usage   : ./00_discovery/10_binary_and_node.sh
# ============================================================

# ---------------- CONFIG (per rig) ----------------
BIN="$HOME/oa-jackal-homes/oa-68-stageA/canined-baseline"
NODE="tcp://localhost:26657"
#KEYRING="$HOME/oa-jackal-homes/oa-testnet-200-dev/smoke-keys"
KEYRING="$HOME/oa-jackal-homes/oa-testnet-200-dev-id"
#KEYRING="$HOME/oa-jackal-homes/oa-testnet-200-dev/boot-home"
NODE_HOME="$HOME/oa-jackal-homes/oa-testnet-200-dev/boot-home"
EXPECTED_CHAIN_ID="jackal-testnet-1"
DENOM="ujkl"
# ---------------------------------------------------

# ---------------- shared helpers (sourced from lib/) ----------------
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$SCRIPT_DIR/../lib/lib.sh"
# rig overrides: untracked config.env in this band dir wins over defaults above
CONFIG_ENV="$SCRIPT_DIR/config.env"
[ -f "$CONFIG_ENV" ] && . "$CONFIG_ENV"

OUTDIR="$(cd "$(dirname "$0")" && pwd)/discovery"
mkdir -p "$OUTDIR" || { say "CONFIG: cannot create $OUTDIR"; exit 0; }
OUTFILE="$OUTDIR/discovery_$(date -u +%Y%m%d_%H%M%S).txt"

main() {

ABOUT="Reads node status, keyring and balances, then writes a record file.
No transactions are broadcast - nothing on the chain is changed."
echo "-- what this script does --"
printf '%s\n' "$ABOUT"
printf 'continue? [y/N] '
read -r ANS || ANS=""
case "$ANS" in
  y|Y|yes|YES) echo "confirmed : yes -- proceeding" ;;
  *) echo "confirmed : no -- aborted, nothing done"; exit 0 ;;
esac
  for v in BIN NODE KEYRING NODE_HOME EXPECTED_CHAIN_ID DENOM; do
    eval "val=\$$v"
    case "$val" in ''|'{'*'}') say "CONFIG: $v is empty or unrendered"; return 0;; esac
  done
  [ -x "$BIN" ] || { say "CONFIG: binary not executable: $BIN"; return 0; }

  say "== 10_binary_and_node =="
  say "run at    : $(date -u +%Y-%m-%dT%H:%M:%SZ)  host=$(hostname)"

  # 1) binary
  say "-- binary --"
  say "path      : $BIN"
  VER=$("$BIN" version 2>/dev/null)
  say "version   : ${VER:-UNAVAILABLE}"

  # 2) node
  say "-- node --"
  ST=$("$BIN" status --node "$NODE" 2>/dev/null)
  if [ -n "$ST" ]; then
    NET=$(printf '%s' "$ST" | jq -r '.NodeInfo.network // ""')
    HEIGHT=$(printf '%s' "$ST" | jq -r '.SyncInfo.latest_block_height // ""')
    CATCHING=$(printf '%s' "$ST" | jq -r '(.SyncInfo.catching_up // false) | tostring')
    VPOWER=$(printf '%s' "$ST" | jq -r '.ValidatorInfo.VotingPower // ""')
    VADDR=$(printf '%s' "$ST" | jq -r '.ValidatorInfo.Address // ""')
    say "rpc       : $NODE  chain=$NET height=$HEIGHT catching_up=$CATCHING"
    say "validator : $VADDR power=$VPOWER"
    [ "$NET" = "$EXPECTED_CHAIN_ID" ] || say "  NOTE: chain != expected '$EXPECTED_CHAIN_ID'"
  else
    NET=""; HEIGHT=""
    say "rpc       : $NODE  UNREACHABLE"
    say "  REASON: node/balance sections below read na; boot the rig and rerun"
  fi

  # 3) node home
  say "-- node home --"
  say "home      : $NODE_HOME"
  MGAS=$(grep -E '^minimum-gas-prices' "$NODE_HOME/config/app.toml" 2>/dev/null | head -1)
  if [ -n "$MGAS" ]; then say "app.toml  : $MGAS"; else
    say "app.toml  : minimum-gas-prices NOT FOUND (home wrong or file missing)"
  fi

  # 4) keyring inventory (names + addresses only; mnemonics never logged)
  say "-- keyring --"
  say "keyring   : $KEYRING"
  MAP=$("$BIN" keys list --keyring-backend test --home "$KEYRING" --output json 2>/dev/null \
        | jq -r '.[]? | "\(.name)=\(.address)"')
  if [ -n "$MAP" ]; then printf '%s\n' "$MAP"; else
    say "  REASON: no keys found or keyring unreadable"
  fi

  # 5) balances (per key; needs live node)
  say "-- balances --"
  if [ -n "$ST" ]; then
    printf '%s\n' "$MAP" | while IFS= read -r entry; do
      [ -n "$entry" ] || continue
      kname=${entry%%=*}; kaddr=${entry#*=}
      b=$("$BIN" query bank balances "$kaddr" --node "$NODE" --output json 2>/dev/null \
          | jq -r --arg d "$DENOM" '.balances[]? | select(.denom==$d).amount')
      say "$kname    : $kaddr  ${b:-0}${DENOM}"
    done
  else
    say "skipped   : node unreachable"
  fi

  # 6) addresses - identity tie + derivation (state law: derive here, reuse later)
  say "-- addresses --"
  PVK="$NODE_HOME/config/priv_validator_key.json"
  PVK_HEX=""; PVK_PB64=""
  [ -f "$PVK" ] && { PVK_HEX=$(jq -r '.address // ""' "$PVK"); PVK_PB64=$(jq -r '.pub_key.value // ""' "$PVK"); }
  if [ -n "$PVK_HEX" ] && [ -n "$VADDR" ] && [ "$PVK_HEX" != "$VADDR" ]; then
    say "  NOTE: node reports consensus $VADDR but NODE_HOME signs with $PVK_HEX - wrong NODE_HOME?"
  fi
  PB64="$PVK_PB64"
  [ -z "$PB64" ] && [ -n "$ST" ] && PB64=$(printf '%s' "$ST" | jq -r '.ValidatorInfo.PubKey.value // ""')
  say "consensus : ${VADDR:-na}  pubkey_b64=$([ -n "$PB64" ] && echo set || echo missing)"

  # valcons - show-address from NODE_HOME, cross-checked by prefix relabel of the hex
  VALCONS=$("$BIN" tendermint show-address --home "$NODE_HOME" 2>/dev/null)
  VC_RELAB=$("$BIN" keys parse "$VADDR" 2>/dev/null | grep -m1 'valcons1' | tr -d ' -')
  if [ -n "$VALCONS" ] && [ -n "$VC_RELAB" ] && [ "$VALCONS" != "$VC_RELAB" ]; then
    say "  NOTE: valcons cross-check mismatch (show-address=$VALCONS relabel=$VC_RELAB)"
  fi
  say "valcons   : ${VALCONS:-na}"

  # valoper - staking match on consensus pubkey (AUTHORITATIVE route; see NOTES.md trap)
  VALOPER=""
  if [ -n "$ST" ] && [ -n "$PB64" ]; then
    VALOPER=$("$BIN" query staking validators --node "$NODE" --output json 2>/dev/null \
      | jq -r --arg pk "$PB64" '[.validators[] | select(.consensus_pubkey.key==$pk) | .operator_address][0] // ""')
    if [ -n "$VALOPER" ]; then
      say "valoper   : $VALOPER  (staking match on consensus pubkey)"
    else
      say "  NOTE: valoper NO-MATCH in staking set (pubkey unbonded here?) - nothing written"
    fi
  else
    say "valoper   : skipped (node unreachable or pubkey missing)"
  fi

  # band state - the four derived facts (state law)
  [ -n "$VADDR" ] && state_set CONSENSUS_HEX "$VADDR"
  [ -n "$PB64" ] && state_set CONSENSUS_PUBKEY_B64 "$PB64"
  [ -n "$VALCONS" ] && state_set VALCONS_ADDR "$VALCONS"
  [ -n "$VALOPER" ] && state_set VALOPER_ADDR "$VALOPER"

  # 7) summary
  say "-- summary --"
  say "binary    : version=${VER:-na}"
  say "node_ok   : $([ -n "$ST" ] && echo yes || echo no)  chain=${NET:-na}  height=${HEIGHT:-na}"
  say "keys      : $(printf '%s\n' "$MAP" | grep -c .)"
  say "valcons   : ${VALCONS:-na}"
  say "valoper   : ${VALOPER:-na}"
  say "record    : $OUTFILE"
  say "== end =="
}

main 2>&1 | tee "$OUTFILE"
exit 0
