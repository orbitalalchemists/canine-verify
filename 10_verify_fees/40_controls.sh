#!/usr/bin/env bash
# ============================================================
# 40_controls.sh — charged controls of the matrix: rows 6, 7, 8
# Project : canine-verify (Orbital Alchemists)
# Row 6   : bank MsgSend self-send (non-whitelisted, success)  -> charged
# Row 7   : MsgPostProofFor  (template, designed failure 1111) -> charged ON FAILURE
# Row 8   : MsgRequestReportForm (template, embedded failure)  -> charged
# Law     : tx/broadcast codes are INFORMATIONAL; the assertion is
#           the fee outcome (granter -FEE per row, fail or not).
# Recipe  : hand-built JSON -> tx sign (direct) -> broadcast (block).
# Usage   : ./10_verify_fees/40_controls.sh   (edit CONFIG per rig)
# ============================================================

# ---------------- CONFIG (per rig) ----------------
BIN="$HOME/oa-jackal-homes/oa-68-stageA/canined-baseline"
NODE="tcp://localhost:26657"
KEYRING="$HOME/oa-jackal-homes/oa-testnet-200-dev/smoke-keys"
CHAIN_ID="jackal-testnet-1"
GRANTER_NAME="smoke-recipient"
DENOM="ujkl"
FEE="5000"
GAS_LIMIT="200000"
SEND_AMOUNT="100000"
TEMPLATE_DIR="$HOME/oa-jackal-homes/oa-68-stageA"
T_ROW7="row6-postprooffor.json"
T_ROW8="row7-requestreport.json"
VERBOSE="no"      # yes = also print full bodies + raw broadcast to console (detail is ALWAYS saved to tx-work/)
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
OUTFILE="$OUTDIR/controls_$(date -u +%Y%m%d_%H%M%S).txt"

# sign + broadcast a prepared unsigned tx; echoes "code height gas hash"

main() {

ABOUT="Broadcasts THREE real transactions from smoke-recipient, fee 5000ujkl each:
  row 6: bank self-send (succeeds, charged)
  row 7: MsgPostProofFor designed failure (charged even on failure)
  row 8: MsgRequestReportForm (charged)
Expect total: granter -15000ujkl. Not idempotent."
echo "-- what this script does --"
printf '%s\n' "$ABOUT"
printf 'continue? [y/N] '
read -r ANS || ANS=""
case "$ANS" in
  y|Y|yes|YES) echo "confirmed : yes -- proceeding" ;;
  *) echo "confirmed : no -- aborted, nothing done"; exit 0 ;;
esac
  for v in BIN NODE KEYRING CHAIN_ID GRANTER_NAME DENOM FEE GAS_LIMIT SEND_AMOUNT TEMPLATE_DIR T_ROW7 T_ROW8; do
    eval "val=\$$v"
    case "$val" in ''|'{'*'}') say "CONFIG: $v is empty or unrendered"; return 0;; esac
  done
  [ -x "$BIN" ] || { say "CONFIG: binary not executable: $BIN"; return 0; }
  [ -f "$TEMPLATE_DIR/$T_ROW7" ] || { say "CONFIG: template not found: $TEMPLATE_DIR/$T_ROW7"; return 0; }
  [ -f "$TEMPLATE_DIR/$T_ROW8" ] || { say "CONFIG: template not found: $TEMPLATE_DIR/$T_ROW8"; return 0; }

  say "== 40_controls =="
  say "run at    : $(date -u +%Y-%m-%dT%H:%M:%SZ)"

  ST=$("$BIN" status --node "$NODE" 2>/dev/null)
  [ -n "$ST" ] || { say "node      : UNREACHABLE — REASON: cannot sign/broadcast; boot the rig and rerun"; return 0; }
  NET=$(printf '%s' "$ST" | jq -r '.NodeInfo.network // ""')
  HEIGHT=$(printf '%s' "$ST" | jq -r '.SyncInfo.latest_block_height // ""')
  say "node      : $NODE chain=$NET height=$HEIGHT"
  [ "$NET" = "$CHAIN_ID" ] || { say "  REASON: chain '$NET' != CONFIG '$CHAIN_ID'; refusing to sign"; return 0; }

  G=$("$BIN" keys show "$GRANTER_NAME" -a --keyring-backend test --home "$KEYRING" 2>/dev/null)
  [ -n "$G" ] || { say "granter   : MISSING — run 10_verify_fees/10_keys.sh first"; return 0; }
  say "granter   : $G (signer and fee payer on all three rows; fee.granter empty)"

  # 1b) cross-check band state (state law: derive-live is the truth; state warns only)
  STATE_FILE="$SCRIPT_DIR/state/env.sh"
  if [ -f "$STATE_FILE" ]; then
    . "$STATE_FILE"
    [ "${GRANTER_ADDR:-}" = "$G" ] || say "  NOTE: state GRANTER_ADDR (${GRANTER_ADDR:-unset}) != live granter $G - stale? rerun 10_keys.sh"
  else
    say "state     : none yet (run 10_keys.sh to write state/env.sh)"
  fi

  GB0=$(bal_of "$G")
  say "before    : granter=${GB0}${DENOM}"
  num "$GB0" || { say "  REASON: balance unreadable; aborting before sends"; return 0; }

  # ---------------- ROW 6: bank self-send ----------------
  say "-- row 6 : bank MsgSend self-send (expect code 0, charged) --"
  cat > "$WORKDIR/row6-unsigned.json" <<EOJ
{
  "body": {
    "messages": [
      {
        "@type": "/cosmos.bank.v1beta1.MsgSend",
        "from_address": "$G",
        "to_address": "$G",
        "amount": [{"denom": "$DENOM", "amount": "$SEND_AMOUNT"}]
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
  BOUT=$(sign_bcast "$WORKDIR/row6-unsigned.json" "$WORKDIR/row6-signed.json" "$GRANTER_NAME")
  [ "$BOUT" = "SIGN FAILED" ] && { say "  REASON: row 6 signing failed; aborting"; return 0; }
  parse "$BOUT"
  say "broadcast : code=${BCODE:-none} height=${BHT:-na} gas_used=${BGAS:-na} txhash=${BHASH:-none}"
  if [ "$BCODE" != "0" ]; then
    say "  failed    : $(printf '%s' "$BOUT" | grep -m1 '^raw_log:' | cut -c1-140)"
    say "  (full output: tx-work/row6-signed-broadcast.txt; VERBOSE=yes to print)"
    [ "$VERBOSE" = "yes" ] && printf '%s\n' "$BOUT" | say
  fi
  GB1=$(bal_of "$G")
  say "balance   : granter=${GB1}${DENOM}"
  ROW6="FAIL"; R6=""
  if num "$GB1"; then
    GD=$((GB1 - GB0))
    say "row6 delta: granter=$GD (expect -$FEE)"
    [ "$GD" -eq "-$FEE" ] || ROW6=""   # placeholder, replaced below
    if [ "$GD" -eq "-$FEE" ]; then ROW6="PASS"; else ROW6="FAIL"; R6=" granter_delta=$GD"; fi
    [ "$BCODE" = "0" ] || { ROW6="FAIL"; R6="$R6 code=$BCODE"; }
  else
    R6=" balance_unreadable"
  fi
  say "row6 verdict: $ROW6$R6"

  # ---------------- ROW 7: MsgPostProofFor ----------------
  say "-- row 7 : MsgPostProofFor (designed failure; expect CHARGED anyway) --"
  jq --arg g "$G" --arg dn "$DENOM" --arg fee "$FEE" --arg gas "$GAS_LIMIT" '
    .body.messages |= walk(if type == "string" and test("^jkl1[0-9a-z]+$") then $g else . end)
    | .auth_info.fee.amount    = [{"denom": $dn, "amount": $fee}]
    | .auth_info.fee.gas_limit = $gas
    | .auth_info.fee.granter   = ""
  ' "$TEMPLATE_DIR/$T_ROW7" > "$WORKDIR/row7-unsigned.json" \
    || { say "  REASON: jq transform failed"; return 0; }
  say "row7 body - full detail: $WORKDIR/row7-unsigned.json"
  if [ "$VERBOSE" = "yes" ]; then sed 's/^/  /' "$WORKDIR/row7-unsigned.json" | say; fi

  BOUT=$(sign_bcast "$WORKDIR/row7-unsigned.json" "$WORKDIR/row7-signed.json" "$GRANTER_NAME")
  [ "$BOUT" = "SIGN FAILED" ] && { say "  REASON: row 7 signing failed; aborting"; return 0; }
  parse "$BOUT"
  say "broadcast : code=${BCODE:-none} height=${BHT:-na} gas_used=${BGAS:-na} txhash=${BHASH:-none}"
  say "row7 msg code: ${BCODE:-none} (informational — Stage A signature: 1111 storage)"
  GB2=$(bal_of "$G")
  say "balance   : granter=${GB2}${DENOM}"
  ROW7="FAIL"; R7=""
  if num "$GB2"; then
    GD=$((GB2 - GB1))
    say "row7 delta: granter=$GD (expect -$FEE, charged even on failure)"
    if [ "$GD" -eq "-$FEE" ]; then ROW7="PASS"; else ROW7="FAIL"; R7=" granter_delta=$GD"; fi
  else
    R7=" balance_unreadable"
  fi
  say "row7 verdict: $ROW7$R7"

  # ---------------- ROW 8: MsgRequestReportForm ----------------
  say "-- row 8 : MsgRequestReportForm (embedded failure; expect CHARGED) --"
  jq --arg g "$G" --arg dn "$DENOM" --arg fee "$FEE" --arg gas "$GAS_LIMIT" '
    .body.messages |= walk(if type == "string" and test("^jkl1[0-9a-z]+$") then $g else . end)
    | .auth_info.fee.amount    = [{"denom": $dn, "amount": $fee}]
    | .auth_info.fee.gas_limit = $gas
    | .auth_info.fee.granter   = ""
  ' "$TEMPLATE_DIR/$T_ROW8" > "$WORKDIR/row8-unsigned.json" \
    || { say "  REASON: jq transform failed"; return 0; }
  say "row8 body - full detail: $WORKDIR/row8-unsigned.json"
  if [ "$VERBOSE" = "yes" ]; then sed 's/^/  /' "$WORKDIR/row8-unsigned.json" | say; fi

  BOUT=$(sign_bcast "$WORKDIR/row8-unsigned.json" "$WORKDIR/row8-signed.json" "$GRANTER_NAME")
  [ "$BOUT" = "SIGN FAILED" ] && { say "  REASON: row 8 signing failed; aborting"; return 0; }
  parse "$BOUT"
  say "broadcast : code=${BCODE:-none} height=${BHT:-na} gas_used=${BGAS:-na} txhash=${BHASH:-none}"
  say "row8 msg code: ${BCODE:-none} (informational)"
  GB3=$(bal_of "$G")
  say "balance   : granter=${GB3}${DENOM}"
  ROW8="FAIL"; R8=""
  if num "$GB3"; then
    GD=$((GB3 - GB2))
    say "row8 delta: granter=$GD (expect -$FEE)"
    if [ "$GD" -eq "-$FEE" ]; then ROW8="PASS"; else ROW8="FAIL"; R8=" granter_delta=$GD"; fi
  else
    R8=" balance_unreadable"
  fi
  say "row8 verdict: $ROW8$R8"

  # summary
  say "-- summary --"
  say "row6 (bank self-send)        : $ROW6$R6"
  say "row7 (PostProofFor, failed)  : $ROW7$R7"
  say "row8 (RequestReportForm)     : $ROW8$R8"
  if [ "$ROW6" = "PASS" ] && [ "$ROW7" = "PASS" ] && [ "$ROW8" = "PASS" ]; then
    say "overall   : PASS — charged-controls signature matches Stage A"
  else
    say "overall   : FAIL — see reasons above"
  fi
  say "record    : $OUTFILE"
  say "== end =="
}

main 2>&1 | tee "$OUTFILE"
exit 0
