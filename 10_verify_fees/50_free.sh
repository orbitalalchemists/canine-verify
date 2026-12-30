#!/usr/bin/env bash
# ============================================================
# 50_free.sh — the free lane: whitelisted quartet, direct (rows 1-4)
# Project : canine-verify (Orbital Alchemists)
# Row 1   : MsgRequestAttestationForm (whitelisted, direct) -> expect NO charge
# Row 2   : MsgPostProof             (whitelisted, direct) -> expect NO charge
# Row 3   : MsgAttest                (whitelisted, direct) -> expect NO charge
# Row 4   : MsgReport                (whitelisted, direct) -> expect NO charge
# Law     : exec/broadcast codes are INFORMATIONAL (rows will likely FAIL on
#           state: no real contracts on the rig -> e.g. "contract not found").
#           The assertion is the FEE outcome: signer delta = 0 after every
#           row, even failing ones (the whitelist waiver happens at ante,
#           before execution), and the feegrant allowance (if a grant
#           exists) is never touched, because fee.granter is empty -> the
#           feegrant code (UseGrantedFees) never runs.
# Guard   : the ante chain verifies the SIGNATURE before fees, so an
#           un-substituted template (creator != signer) would fail before
#           the fee step and fake a zero delta. Every row aborts unless
#           the Stage A placeholder address was verifiably replaced.
# Recipe  : Stage A templates -> per-rig address substitution -> tx sign
#           (direct) -> broadcast (block).
# Usage   : ./10_verify_fees/50_free.sh   (edit CONFIG per rig)
# ============================================================

# ---------------- CONFIG (per rig) ----------------
BIN="$HOME/oa-jackal-homes/oa-68-stageA/canined-baseline"
NODE="tcp://localhost:26657"
KEYRING="$HOME/oa-jackal-homes/oa-testnet-200-dev/smoke-keys"
CHAIN_ID="jackal-testnet-1"
SIGNER_NAME="smoke-recipient"
GRANTEE_NAME="smoke-grantee"
DENOM="ujkl"
FEE="5000"
GAS_LIMIT="200000"
TEMPLATE_DIR="$HOME/oa-jackal-homes/oa-68-stageA"
OLD_ADDR="jkl1at0e5wgfe2m8xjtc4r3c65swlk3qavd8dj339v"  # Stage A placeholder baked into the templates
T_ROW1="row1-request-attestation.json"
T_ROW2="row2-postproof.json"
T_ROW3="row3-attest.json"
T_ROW4="row4-report.json"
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
OUTFILE="$OUTDIR/free_$(date -u +%Y%m%d_%H%M%S).txt"

allow_left() { # $1 granter, $2 grantee -> remaining ujkl spend_limit, "" if none/uncapped
  "$BIN" query feegrant grants-by-granter "$1" --node "$NODE" --output json 2>/dev/null \
    | jq -r --arg d "$2" '[.allowances[]? | select(.grantee==$d)][0]
        | .allowance.spend_limit[]? | select(.denom=="ujkl") | .amount' 2>/dev/null
}

# sign + broadcast a prepared unsigned tx; echoes "code height gas hash"

LAST_RESULT=""
run_row() { # $1 row number, $2 template file, $3 msg label ; sets LAST_RESULT
  local n="$1" t="$2" label="$3" B0 B1 BOUT d
  say "-- row $n : $label (whitelisted, direct -> expect NO charge) --"
  grep -q "$OLD_ADDR" "$TEMPLATE_DIR/$t" || {
    say "  REASON: template has no placeholder address; a no-op substitution would"
    say "          make creator != signer and fail BEFORE the fee step (fake pass)"
    LAST_RESULT="ABORT(no-placeholder)"; return
  }
  sed "s|$OLD_ADDR|$G|g" "$TEMPLATE_DIR/$t" > "$WORKDIR/row${n}-unsigned.json"
  grep -q "$G" "$WORKDIR/row${n}-unsigned.json" || {
    say "  REASON: substitution produced nothing; row aborted"
    LAST_RESULT="ABORT(substitution)"; return
  }
  say "  body     : tx-work/row${n}-unsigned.json (fee.granter empty - that absence is the test)"
  if [ "$VERBOSE" = "yes" ]; then sed 's/^/  /' "$WORKDIR/row${n}-unsigned.json" | say; fi

  B0=$(bal_of "$G"); num "$B0" || { say "  REASON: balance unreadable before row; aborted"; LAST_RESULT="ABORT(balance)"; return; }

  BOUT=$(sign_bcast "$WORKDIR/row${n}-unsigned.json" "$WORKDIR/row${n}-signed.json" "$SIGNER_NAME")
  [ "$BOUT" = "SIGN FAILED" ] && { say "  REASON: signing failed; row aborted"; LAST_RESULT="ABORT(sign)"; return; }
  parse "$BOUT"
  say "broadcast : code=${BCODE:-none} height=${BHT:-na} gas_used=${BGAS:-na} txhash=${BHASH:-none}"
  if [ "$BCODE" != "0" ]; then
    say "  failed    : $(printf '%s' "$BOUT" | grep -m1 '^raw_log:' | cut -c1-140)"
    say "  (full output: tx-work/row${n}-signed-broadcast.txt; VERBOSE=yes to print)"
    [ "$VERBOSE" = "yes" ] && printf '%s\n' "$BOUT" | say
  fi

  B1=$(bal_of "$G"); d="na"
  if num "$B1"; then d=$((B1 - B0)); fi
  say "row${n} delta : signer=${d} (expect 0; code=${BCODE:-?} is informational)"
  if [ "$d" = "0" ]; then LAST_RESULT="PASS"; else LAST_RESULT="FAIL(delta=${d})"; fi
}

main() {

ABOUT="Broadcasts FOUR real transactions from smoke-recipient (direct, NO feegrant),
fee 5000ujkl declared each: MsgRequestAttestationForm, MsgPostProof, MsgAttest,
MsgReport - the whitelisted provider quartet.
Expect: signer delta 0 after EVERY row (even failing ones - the waiver happens
at ante, before execution); feegrant allowance untouched (no fee.granter set).
Exec codes are informational; rows will likely fail on state (no real
contracts). May write storage state if a msg succeeds; must move NO balances.
Not idempotent."
echo "-- what this script does --"
printf '%s\n' "$ABOUT"
printf 'continue? [y/N] '
read -r ANS || ANS=""
case "$ANS" in
  y|Y|yes|YES) echo "confirmed : yes -- proceeding" ;;
  *) echo "confirmed : no -- aborted, nothing done"; exit 0 ;;
esac

  for v in BIN NODE KEYRING CHAIN_ID SIGNER_NAME DENOM FEE GAS_LIMIT TEMPLATE_DIR OLD_ADDR T_ROW1 T_ROW2 T_ROW3 T_ROW4; do
    eval "val=\$$v"
    case "$val" in ''|'{'*'}') say "CONFIG: $v is empty or unrendered"; return 0;; esac
  done
  [ -x "$BIN" ] || { say "CONFIG: binary not executable: $BIN"; return 0; }
  for t in "$T_ROW1" "$T_ROW2" "$T_ROW3" "$T_ROW4"; do
    [ -f "$TEMPLATE_DIR/$t" ] || { say "CONFIG: template not found: $TEMPLATE_DIR/$t"; return 0; }
  done

  say "== 50_free =="
  say "run at    : $(date -u +%Y-%m-%dT%H:%M:%SZ)"

  ST=$("$BIN" status --node "$NODE" 2>/dev/null)
  [ -n "$ST" ] || { say "node      : UNREACHABLE - REASON: cannot sign/broadcast; boot the rig and rerun"; return 0; }
  NET=$(printf '%s' "$ST" | jq -r '.NodeInfo.network // ""')
  HEIGHT=$(printf '%s' "$ST" | jq -r '.SyncInfo.latest_block_height // ""')
  say "node      : $NODE chain=$NET height=$HEIGHT"
  [ "$NET" = "$CHAIN_ID" ] || { say "  REASON: chain '$NET' != CONFIG '$CHAIN_ID'; refusing to sign"; return 0; }

  G=$("$BIN" keys show "$SIGNER_NAME" -a --keyring-backend test --home "$KEYRING" 2>/dev/null)
  [ -n "$G" ] || { say "signer    : MISSING - run 10_verify_fees/10_keys.sh first"; return 0; }
  say "signer    : $G (signer and fee payer on all four rows; fee.granter empty)"

  # 1b) cross-check band state (state law: derive-live is the truth; state warns only)
  STATE_FILE="$SCRIPT_DIR/state/env.sh"
  if [ -f "$STATE_FILE" ]; then
    . "$STATE_FILE"
    [ "${GRANTER_ADDR:-}" = "$G" ] || say "  NOTE: state GRANTER_ADDR (${GRANTER_ADDR:-unset}) != live signer $G - stale? rerun 10_keys.sh"
  else
    say "state     : none yet (run 10_keys.sh to write state/env.sh)"
  fi

  D=$("$BIN" keys show "$GRANTEE_NAME" -a --keyring-backend test --home "$KEYRING" 2>/dev/null)
  [ -n "$D" ] || say "grantee   : missing (allowance check will be skipped)"

  GB0=$(bal_of "$G")
  say "before    : granter=${GB0}${DENOM}"
  num "$GB0" || { say "  REASON: balance unreadable; aborting before sends"; return 0; }

  BEFORE_ALLOW=""
  [ -n "$D" ] && BEFORE_ALLOW=$(allow_left "$G" "$D")

  # ---------------- ROWS 1-4: the whitelisted quartet, direct ----------------
  run_row 1 "$T_ROW1" "MsgRequestAttestationForm"; R1="$LAST_RESULT"
  run_row 2 "$T_ROW2" "MsgPostProof";              R2="$LAST_RESULT"
  run_row 3 "$T_ROW3" "MsgAttest";                 R3="$LAST_RESULT"
  run_row 4 "$T_ROW4" "MsgReport";                 R4="$LAST_RESULT"

  # ---------------- ALLOWANCE: untouched by the direct path ----------------
  if [ -z "$D" ]; then
    say "allowance : grantee key missing -> check skipped"; ALLOW="SKIP"
  else
    AFTER_ALLOW=$(allow_left "$G" "$D")
    if [ -z "$BEFORE_ALLOW" ] && [ -z "$AFTER_ALLOW" ]; then
      say "allowance : no grant present -> untouched trivially (run 10_verify_fees/30_feegrant.sh to arm this check)"
      ALLOW="SKIP"
    else
      say "allowance : before=${BEFORE_ALLOW:-none} after=${AFTER_ALLOW:-none} (expect identical)"
      if [ -n "${ALLOWANCE_REMAINING:-}" ] && [ -n "$AFTER_ALLOW" ] && [ "${ALLOWANCE_REMAINING}" != "$AFTER_ALLOW" ]; then
        say "  NOTE: state ALLOWANCE_REMAINING=${ALLOWANCE_REMAINING} != live ${AFTER_ALLOW} - stale? rerun 30_feegrant.sh"
      fi
      [ "$BEFORE_ALLOW" = "$AFTER_ALLOW" ] && ALLOW="PASS" || ALLOW="FAIL"
    fi
  fi

  GBF=$(bal_of "$G")
  say "after     : granter=${GBF}${DENOM} (started ${GB0}${DENOM})"

  # ---------------- VERDICT ----------------
  OVERALL="PASS"
  for r in "$R1" "$R2" "$R3" "$R4"; do [ "$r" = "PASS" ] || OVERALL="FAIL"; done
  { [ "$ALLOW" = "PASS" ] || [ "$ALLOW" = "SKIP" ]; } || OVERALL="FAIL"
  say "== VERDICT =="
  say "row1 $R1 | row2 $R2 | row3 $R3 | row4 $R4 | allowance $ALLOW"
  if [ "$OVERALL" = "PASS" ]; then
    say "OVERALL: PASS - the free lane is free: whitelisted direct msgs charged"
    say "nobody (exec failures informational) and the allowance was untouched."
  else
    say "OVERALL: FAIL - a fee moved where none should; see deltas above."
  fi
  say "record    : $OUTFILE"
}

main 2>&1 | tee "$OUTFILE"
exit 0
