#!/usr/bin/env bash
# ============================================================
# 20_fund.sh — fund the grantee (first real tx; sign/broadcast recipe)
# Project : canine-verify (Orbital Alchemists)
# Recipe  : hand-built JSON -> tx sign (direct) -> broadcast (block).
#           Proven by hand 2026-12-29 (height 8220, deltas -105000/+100000).
# Law     : broadcasts ONE real bank send per run (granter -> grantee);
#           asserts balance deltas; always exits 0. Each run is a new tx.
# Usage   : ./10_verify_fees/20_fund.sh   (edit CONFIG per rig)
# ============================================================

# ---------------- CONFIG (per rig) ----------------
BIN="$HOME/oa-jackal-homes/oa-68-stageA/canined-baseline"
NODE="tcp://localhost:26657"
KEYRING="$HOME/oa-jackal-homes/oa-testnet-200-dev/smoke-keys"
CHAIN_ID="jackal-testnet-1"
GRANTER_NAME="smoke-recipient"
GRANTEE_NAME="smoke-grantee"
AMOUNT="100000"
DENOM="ujkl"
FEE="5000"
GAS_LIMIT="200000"
VERBOSE="no"      # yes = also print full raw broadcast to console (detail is ALWAYS saved to tx-work/)
# ---------------------------------------------------

# ---------------- shared helpers (sourced from lib/) ----------------
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$SCRIPT_DIR/../lib/lib.sh"
# rig overrides: untracked config.env in this band dir wins over defaults above
CONFIG_ENV="$SCRIPT_DIR/config.env"
[ -f "$CONFIG_ENV" ] && . "$CONFIG_ENV"

OUTDIR="$(cd "$(dirname "$0")" && pwd)/records"
WORKDIR="$(cd "$(dirname "$0")" && pwd)/tx-work"
mkdir -p "$OUTDIR" "$WORKDIR" || { say "CONFIG: cannot create work dirs"; exit 0; }
OUTFILE="$OUTDIR/fund_$(date -u +%Y%m%d_%H%M%S).txt"

main() {

ABOUT="Broadcasts ONE real transaction: 100000ujkl from smoke-recipient to smoke-grantee,
fee 5000ujkl paid by smoke-recipient. Every run is a new tx (not idempotent).
Expect: granter -105000ujkl, grantee +100000ujkl."
echo "-- what this script does --"
printf '%s\n' "$ABOUT"
printf 'continue? [y/N] '
read -r ANS || ANS=""
case "$ANS" in
  y|Y|yes|YES) echo "confirmed : yes -- proceeding" ;;
  *) echo "confirmed : no -- aborted, nothing done"; exit 0 ;;
esac
  for v in BIN NODE KEYRING CHAIN_ID GRANTER_NAME GRANTEE_NAME AMOUNT DENOM FEE GAS_LIMIT; do
    eval "val=\$$v"
    case "$val" in ''|'{'*'}') say "CONFIG: $v is empty or unrendered"; return 0;; esac
  done
  [ -x "$BIN" ] || { say "CONFIG: binary not executable: $BIN"; return 0; }

  say "== 20_fund =="
  say "run at    : $(date -u +%Y-%m-%dT%H:%M:%SZ)"

  # 0) node must be alive to sign (account fetch) and broadcast
  ST=$("$BIN" status --node "$NODE" 2>/dev/null)
  [ -n "$ST" ] || { say "node      : UNREACHABLE — REASON: cannot sign/broadcast; boot the rig and rerun"; return 0; }
  NET=$(printf '%s' "$ST" | jq -r '.NodeInfo.network // ""')
  HEIGHT=$(printf '%s' "$ST" | jq -r '.SyncInfo.latest_block_height // ""')
  say "node      : $NODE chain=$NET height=$HEIGHT"
  [ "$NET" = "$CHAIN_ID" ] || { say "  REASON: chain '$NET' != CONFIG '$CHAIN_ID'; refusing to sign"; return 0; }

  # 1) actors
  G=$("$BIN" keys show "$GRANTER_NAME" -a --keyring-backend test --home "$KEYRING" 2>/dev/null)
  D=$("$BIN" keys show "$GRANTEE_NAME" -a --keyring-backend test --home "$KEYRING" 2>/dev/null)
  [ -n "$G" ] || { say "granter   : MISSING — run 10_verify_fees/10_keys.sh first"; return 0; }
  [ -n "$D" ] || { say "grantee   : MISSING — run 10_verify_fees/10_keys.sh first"; return 0; }
  say "granter   : $G"
  say "grantee   : $D"

  # 1b) cross-check band state (state law: derive-live is the truth; state warns only)
  STATE_FILE="$SCRIPT_DIR/state/env.sh"
  if [ -f "$STATE_FILE" ]; then
    . "$STATE_FILE"
    [ "${GRANTER_ADDR:-}" = "$G" ] || say "  NOTE: state GRANTER_ADDR (${GRANTER_ADDR:-unset}) != live granter $G - stale? rerun 10_keys.sh"
    [ "${GRANTEE_ADDR:-}" = "$D" ] || say "  NOTE: state GRANTEE_ADDR (${GRANTEE_ADDR:-unset}) != live grantee $D - stale? rerun 10_keys.sh"
  else
    say "state     : none yet (run 10_keys.sh to write state/env.sh)"
  fi

  # 2) balances before
  GB=$(bal_of "$G"); DB=$(bal_of "$D")
  say "before    : granter=${GB}${DENOM} grantee=${DB}${DENOM}"
  num "$GB" && num "$DB" || { say "  REASON: balances unreadable; aborting before send"; return 0; }

  # 3) build unsigned tx (row-6-class control: fee WILL be charged)
  cat > "$WORKDIR/fund-unsigned.json" <<EOJ
{
  "body": {
    "messages": [
      {
        "@type": "/cosmos.bank.v1beta1.MsgSend",
        "from_address": "$G",
        "to_address": "$D",
        "amount": [{"denom": "$DENOM", "amount": "$AMOUNT"}]
      }
    ],
    "memo": "",
    "timeout_height": "0",
    "extension_options": [],
    "non_critical_extension_options": []
  },
  "auth_info": {
    "signer_infos": [],
    "fee": {
      "amount": [{"denom": "$DENOM", "amount": "$FEE"}],
      "gas_limit": "$GAS_LIMIT",
      "payer": "",
      "granter": ""
    }
  },
  "signatures": []
}
EOJ

  # 4) sign (auto account/sequence fetch from node)
  "$BIN" tx sign "$WORKDIR/fund-unsigned.json" --from "$GRANTER_NAME" \
    --keyring-backend test --home "$KEYRING" --chain-id "$CHAIN_ID" \
    --node "$NODE" --sign-mode direct \
    --output-document "$WORKDIR/fund-signed.json" 2>&1 | say
  [ -s "$WORKDIR/fund-signed.json" ] || { say "  REASON: signing produced no output; aborting"; return 0; }

  # 5) broadcast (block mode)
  BOUT=$("$BIN" tx broadcast "$WORKDIR/fund-signed.json" --node "$NODE" --broadcast-mode block 2>&1 | tee "$WORKDIR/fund-broadcast.txt")
  BCODE=$(printf '%s' "$BOUT" | grep -m1 '^code:' | awk '{print $2}')
  BHASH=$(printf '%s' "$BOUT" | grep -m1 '^txhash:' | awk '{print $2}')
  BGAS=$(printf '%s' "$BOUT" | grep -m1 '^gas_used:' | awk '{print $2}')
  BHT=$(printf '%s' "$BOUT" | grep -m1 '^height:' | awk '{print $2}')
  say "broadcast : code=${BCODE:-none} height=${BHT:-na} gas_used=${BGAS:-na} txhash=${BHASH:-none}"
  if [ "$BCODE" != "0" ]; then
    say "  failed    : $(printf '%s' "$BOUT" | grep -m1 '^raw_log:' | cut -c1-140)"
    say "  (full output: tx-work/fund-broadcast.txt; VERBOSE=yes to print)"
    [ "$VERBOSE" = "yes" ] && printf '%s\n' "$BOUT" | say
  fi

  # 6) balances after + delta assertions
  GA=$(bal_of "$G"); DA=$(bal_of "$D")
  say "after     : granter=${GA}${DENOM} grantee=${DA}${DENOM}"

  VERDICT="PASS"; REASONS=""
  if num "$GA" && num "$DA"; then
    GDELTA=$((GA - GB)); DDELTA=$((DA - DB))
    say "deltas    : granter=$GDELTA grantee=$DDELTA (expected -${AMOUNT}-fee / +${AMOUNT})"
    [ "$DDELTA" -eq "$AMOUNT" ] || { VERDICT="FAIL"; REASONS="$REASONS grantee_delta=$DDELTA"; }
    [ "$GDELTA" -eq -$((AMOUNT + FEE)) ] || { VERDICT="FAIL"; REASONS="$REASONS granter_delta=$GDELTA"; }
  else
    VERDICT="FAIL"; REASONS="$REASONS balances_unreadable_after"
  fi

  # 7) verdict
  say "-- verdict --"
  if [ "$VERDICT" = "PASS" ]; then
    say "verdict   : PASS  fee_charged=${FEE}${DENOM} grantee_delta=+${AMOUNT}"
  else
    say "verdict   : FAIL$REASONS"
  fi
  say "record    : $OUTFILE"
  say "== end =="
}

main 2>&1 | tee "$OUTFILE"
exit 0
