#!/usr/bin/env bash
# ============================================================
# 30_feegrant.sh — feegrant rows of the matrix: row 0 + row 5
# Project : canine-verify (Orbital Alchemists)
# Row 0   : MsgGrantAllowance granter->grantee, BasicAllowance capped
#           at ALLOWANCE_CAP. Non-whitelisted msg -> fee CHARGED (granter).
# Row 5   : whitelisted storage msg SENT BY GRANTEE with fee.granter=
#           granter, body reused verbatim from the Stage A template
#           (every jkl address in messages substituted with grantee).
#           Whitelisted -> expect NOBODY charged.
# Recipe  : hand-built JSON -> tx sign (direct) -> broadcast (block).
# Law     : broadcasts real txs (row 0 re-grants/overwrites, row 5
#           re-sends each run); asserts balance deltas; msg code is
#           informational for row 5; always exits 0.
# Usage   : ./10_verify_fees/30_feegrant.sh   (edit CONFIG per rig)
# ============================================================

# ---------------- CONFIG (per rig) ----------------
BIN="$HOME/oa-jackal-homes/oa-68-stageA/canined-baseline"
NODE="tcp://localhost:26657"
KEYRING="$HOME/oa-jackal-homes/oa-testnet-200-dev/smoke-keys"
CHAIN_ID="jackal-testnet-1"
GRANTER_NAME="smoke-recipient"
GRANTEE_NAME="smoke-grantee"
DENOM="ujkl"
FEE="5000"
GAS_LIMIT="200000"
ALLOWANCE_CAP="100000"
VERBOSE="no"      # yes = also print full bodies + raw broadcast to console (detail is ALWAYS saved to tx-work/)
# Stage A template dir (per rig; swap when porting the lane)
TEMPLATE_DIR="$HOME/oa-jackal-homes/oa-68-stageA"
TEMPLATE_NAME="row1-request-attestation.json"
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
OUTFILE="$OUTDIR/feegrant_$(date -u +%Y%m%d_%H%M%S).txt"

main() {

ABOUT="Broadcasts TWO or THREE real transactions:
  row 0 pre: if an allowance already exists, revoke it first (fee 5000ujkl charged to granter)
  row 0: fresh feegrant allowance granter->grantee, capped 100000ujkl (fee 5000ujkl charged to granter)
  row 5: whitelisted storage msg signed by the GRANTEE, fee paid via the grant (expect nobody charged)
Rerun cost: granter -10000ujkl (revoke + grant). First-ever run: -5000ujkl.
The allowance budget is debited by the declared fee on row 5. Not idempotent."
echo "-- what this script does --"
printf '%s\n' "$ABOUT"
printf 'continue? [y/N] '
read -r ANS || ANS=""
case "$ANS" in
  y|Y|yes|YES) echo "confirmed : yes -- proceeding" ;;
  *) echo "confirmed : no -- aborted, nothing done"; exit 0 ;;
esac
  for v in BIN NODE KEYRING CHAIN_ID GRANTER_NAME GRANTEE_NAME DENOM FEE GAS_LIMIT ALLOWANCE_CAP TEMPLATE_DIR TEMPLATE_NAME; do
    eval "val=\$$v"
    case "$val" in ''|'{'*'}') say "CONFIG: $v is empty or unrendered"; return 0;; esac
  done
  [ -x "$BIN" ] || { say "CONFIG: binary not executable: $BIN"; return 0; }
  TEMPLATE="$TEMPLATE_DIR/$TEMPLATE_NAME"
  [ -f "$TEMPLATE" ] || { say "CONFIG: template not found: $TEMPLATE"; return 0; }

  say "== 30_feegrant =="
  say "run at    : $(date -u +%Y-%m-%dT%H:%M:%SZ)"

  # 0) node + actors
  ST=$("$BIN" status --node "$NODE" 2>/dev/null)
  [ -n "$ST" ] || { say "node      : UNREACHABLE — REASON: cannot sign/broadcast; boot the rig and rerun"; return 0; }
  NET=$(printf '%s' "$ST" | jq -r '.NodeInfo.network // ""')
  HEIGHT=$(printf '%s' "$ST" | jq -r '.SyncInfo.latest_block_height // ""')
  say "node      : $NODE chain=$NET height=$HEIGHT"
  [ "$NET" = "$CHAIN_ID" ] || { say "  REASON: chain '$NET' != CONFIG '$CHAIN_ID'; refusing to sign"; return 0; }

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

  # grantee account must exist on chain to sign (20_fund created it)
  ACCT=$("$BIN" query account "$D" --node "$NODE" --output json 2>/dev/null | jq -r '.account_number // ""')
  if [ -z "$ACCT" ]; then
    say "  REASON: grantee account not on chain yet — run 10_verify_fees/20_fund.sh first"; return 0
  fi
  say "grantee   : account_number=$ACCT (on chain)"

  # balances before
  GB0=$(bal_of "$G"); DB0=$(bal_of "$D")
  say "before    : granter=${GB0}${DENOM} grantee=${DB0}${DENOM}"
  num "$GB0" && num "$DB0" || { say "  REASON: balances unreadable; aborting before sends"; return 0; }

  # ---------------- ROW 0: MsgGrantAllowance ----------------
  say "-- row 0 : MsgGrantAllowance (non-whitelisted -> fee charged to granter) --"

  # Pre: the chain REFUSES a re-grant while one exists (code 18, "fee allowance
  # already exists" - filmed 2026-12-29). Revoke first when a grant is present.
  "$BIN" query feegrant grants-by-granter "$G" --node "$NODE" --output json 2>/dev/null > "$WORKDIR/pre-grants.json"
  if jq -e --arg d "$D" '.allowances[]? | select(.grantee == $d)' "$WORKDIR/pre-grants.json" > /dev/null 2>&1; then
    say "row0 pre  : existing allowance found -> revoke first (charged; non-whitelisted)"
    cat > "$WORKDIR/revoke-unsigned.json" <<EOJ
{
  "body": {
    "messages": [
      {
        "@type": "/cosmos.feegrant.v1beta1.MsgRevokeAllowance",
        "granter": "$G",
        "grantee": "$D"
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
    "$BIN" tx sign "$WORKDIR/revoke-unsigned.json" --from "$GRANTER_NAME" \
      --keyring-backend test --home "$KEYRING" --chain-id "$CHAIN_ID" \
      --node "$NODE" --sign-mode direct \
      --output-document "$WORKDIR/revoke-signed.json" 2>&1 | say
    [ -s "$WORKDIR/revoke-signed.json" ] || { say "  REASON: revoke signing failed; aborting"; return 0; }
    RBOUT=$("$BIN" tx broadcast "$WORKDIR/revoke-signed.json" --node "$NODE" --broadcast-mode block 2>&1 | tee "$WORKDIR/revoke-broadcast.txt")
    RCODE=$(printf '%s' "$RBOUT" | grep -m1 '^code:' | awk '{print $2}' | tr -d '"')
    say "revoke    : code=${RCODE:-none} txhash=$(printf '%s' "$RBOUT" | grep -m1 '^txhash:' | awk '{print $2}')"
    [ "$RCODE" = "0" ] || { say "  REASON: revoke failed:"; printf '%s' "$RBOUT" | grep -m1 '^raw_log:' | say; return 0; }
    GB0R=$(bal_of "$G")
    say "revoke    : granter now ${GB0R}${DENOM}"
  else
    say "row0 pre  : no existing allowance -> grant directly"
    GB0R=$GB0
  fi
  cat > "$WORKDIR/row0-unsigned.json" <<EOJ
{
  "body": {
    "messages": [
      {
        "@type": "/cosmos.feegrant.v1beta1.MsgGrantAllowance",
        "granter": "$G",
        "grantee": "$D",
        "allowance": {
          "@type": "/cosmos.feegrant.v1beta1.BasicAllowance",
          "spend_limit": [{"denom": "$DENOM", "amount": "$ALLOWANCE_CAP"}],
          "expiration": null
        }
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

  "$BIN" tx sign "$WORKDIR/row0-unsigned.json" --from "$GRANTER_NAME" \
    --keyring-backend test --home "$KEYRING" --chain-id "$CHAIN_ID" \
    --node "$NODE" --sign-mode direct \
    --output-document "$WORKDIR/row0-signed.json" 2>&1 | say
  [ -s "$WORKDIR/row0-signed.json" ] || { say "  REASON: signing produced no output; aborting"; return 0; }

  BOUT=$("$BIN" tx broadcast "$WORKDIR/row0-signed.json" --node "$NODE" --broadcast-mode block 2>&1 | tee "$WORKDIR/row0-broadcast.txt")
  BCODE=$(printf '%s' "$BOUT" | grep -m1 '^code:' | awk '{print $2}' | tr -d '"')
  BHASH=$(printf '%s' "$BOUT" | grep -m1 '^txhash:' | awk '{print $2}')
  BGAS=$(printf '%s' "$BOUT" | grep -m1 '^gas_used:' | awk '{print $2}' | tr -d '"')
  BHT=$(printf '%s' "$BOUT" | grep -m1 '^height:' | awk '{print $2}' | tr -d '"')
  say "broadcast : code=${BCODE:-none} height=${BHT:-na} gas_used=${BGAS:-na} txhash=${BHASH:-none}"
  if [ "$BCODE" != "0" ]; then
    say "  failed    : $(printf '%s' "$BOUT" | grep -m1 '^raw_log:' | cut -c1-140)"
    say "  (full output: tx-work/row0-broadcast.txt; VERBOSE=yes to print)"
    [ "$VERBOSE" = "yes" ] && printf '%s\n' "$BOUT" | say
  fi

  GB1=$(bal_of "$G"); DB1=$(bal_of "$D")
  say "mid       : granter=${GB1}${DENOM} grantee=${DB1}${DENOM}"

  ROW0="PASS"; R0=""
  if num "$GB1" && num "$DB1"; then
    GD=$((GB1 - GB0R)); DD=$((DB1 - DB0))
    say "row0 deltas: granter=$GD grantee=$DD (grant alone: expect -${FEE} / 0)"
    [ "$BCODE" = "0" ]             || { ROW0="FAIL"; R0="$R0 code=$BCODE"; }
    [ "$GD" -eq "-$FEE" ]          || { ROW0="FAIL"; R0="$R0 granter_delta=$GD"; }
    [ "$DD" -eq 0 ]                || { ROW0="FAIL"; R0="$R0 grantee_delta=$DD"; }
  else
    ROW0="FAIL"; R0=" balances_unreadable"
  fi
  say "row0 verdict: $ROW0$R0"

  # informational: the allowance now on chain
  say "feegrant  : grants-by-granter - full detail: $WORKDIR/feegrant-grants.txt"
  "$BIN" query feegrant grants-by-granter "$G" --node "$NODE" 2>/dev/null > "$WORKDIR/feegrant-grants.txt"
  grep -E "@type|amount:|grantee:|granter:" "$WORKDIR/feegrant-grants.txt" | head -4 | sed 's/^/  /' | say
  if [ "$VERBOSE" = "yes" ]; then sed 's/^/  /' "$WORKDIR/feegrant-grants.txt" | say; fi

  # ---------------- ROW 5: whitelisted msg via feegrant ----------------
  say "-- row 5 : whitelisted msg by GRANTEE, fee.granter=granter (expect nobody charged) --"
  jq --arg d "$D" --arg g "$G" --arg dn "$DENOM" --arg fee "$FEE" --arg gas "$GAS_LIMIT" '
    .body.messages |= walk(if type == "string" and test("^jkl1[0-9a-z]+$") then $d else . end)
    | .auth_info.fee.amount    = [{"denom": $dn, "amount": $fee}]
    | .auth_info.fee.gas_limit = $gas
    | .auth_info.fee.granter   = $g
  ' "$TEMPLATE" > "$WORKDIR/row5-unsigned.json" || { say "  REASON: jq transform of template failed"; return 0; }
  say "row5 body (template substituted; grantee=$D) - full detail: $WORKDIR/row5-unsigned.json"
  if [ "$VERBOSE" = "yes" ]; then sed 's/^/  /' "$WORKDIR/row5-unsigned.json" | say; fi

  "$BIN" tx sign "$WORKDIR/row5-unsigned.json" --from "$GRANTEE_NAME" \
    --keyring-backend test --home "$KEYRING" --chain-id "$CHAIN_ID" \
    --node "$NODE" --sign-mode direct \
    --output-document "$WORKDIR/row5-signed.json" 2>&1 | say
  [ -s "$WORKDIR/row5-signed.json" ] || { say "  REASON: signing produced no output; aborting"; return 0; }

  BOUT=$("$BIN" tx broadcast "$WORKDIR/row5-signed.json" --node "$NODE" --broadcast-mode block 2>&1 | tee "$WORKDIR/row5-broadcast.txt")
  BCODE=$(printf '%s' "$BOUT" | grep -m1 '^code:' | awk '{print $2}' | tr -d '"')
  BHASH=$(printf '%s' "$BOUT" | grep -m1 '^txhash:' | awk '{print $2}')
  BGAS=$(printf '%s' "$BOUT" | grep -m1 '^gas_used:' | awk '{print $2}' | tr -d '"')
  BHT=$(printf '%s' "$BOUT" | grep -m1 '^height:' | awk '{print $2}' | tr -d '"')
  say "broadcast : code=${BCODE:-none} height=${BHT:-na} gas_used=${BGAS:-na} txhash=${BHASH:-none}"
  say "row5 msg code: ${BCODE:-none} (informational — fee behaviour is the assertion)"

  GB2=$(bal_of "$G"); DB2=$(bal_of "$D")
  say "after     : granter=${GB2}${DENOM} grantee=${DB2}${DENOM}"

  ROW5="PASS"; R5=""
  if num "$GB2" && num "$DB2"; then
    GD=$((GB2 - GB1)); DD=$((DB2 - DB1))
    say "row5 deltas: granter=$GD grantee=$DD (expect 0 / 0)"
    [ "$GD" -eq 0 ] || { ROW5="FAIL"; R5="$R5 granter_delta=$GD"; }
    [ "$DD" -eq 0 ] || { ROW5="FAIL"; R5="$R5 grantee_delta=$DD"; }
  else
    ROW5="FAIL"; R5=" balances_unreadable"
  fi
  say "row5 verdict: $ROW5$R5"

  # 4b) band state — this script owns the allowance facts (state law)
  "$BIN" query feegrant grants-by-granter "$G" --node "$NODE" --output json 2>/dev/null > "$WORKDIR/state-grants.json"
  AREM=$(jq -r --arg d "$D" --arg dn "$DENOM" \
    '[.allowances[]? | select(.grantee==$d) | .allowance.spend_limit[]? | select(.denom==$dn).amount][0] // ""' \
    "$WORKDIR/state-grants.json" 2>/dev/null)
  if [ -n "$AREM" ]; then
    SF="$SCRIPT_DIR/state/env.sh"
    mkdir -p "$SCRIPT_DIR/state" && touch "$SF"
    if grep -q '^ALLOWANCE_REMAINING=' "$SF"; then
      sed -i "s/^ALLOWANCE_REMAINING=.*/ALLOWANCE_REMAINING=\"$AREM\"  # 30_feegrant $(date -u +%Y-%m-%dT%H:%M:%SZ) height=${BHT:-na}/" "$SF"
    else
      printf 'ALLOWANCE_REMAINING="%s"  # 30_feegrant %s height=%s\n' "$AREM" "$(date -u +%Y-%m-%dT%H:%M:%SZ)" "${BHT:-na}" >> "$SF"
    fi
    say "state     : ALLOWANCE_REMAINING=$AREM -> $SF"
  else
    say "state     : allowance not parsed (no live grant?) - state not written"
  fi

  # summary
  say "-- summary --"
  say "row0 (grant, fee charged)     : $ROW0$R0"
  say "row5 (whitelisted via grant)  : $ROW5$R5"
  if [ "$ROW0" = "PASS" ] && [ "$ROW5" = "PASS" ]; then
    say "overall   : PASS — feegrant signature matches Stage A"
  else
    say "overall   : FAIL — see reasons above"
  fi
  say "record    : $OUTFILE"
  say "== end =="
}

main 2>&1 | tee "$OUTFILE"
exit 0
