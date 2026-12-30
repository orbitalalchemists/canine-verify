#!/usr/bin/env bash
# ============================================================
# 90_verdict.sh — band verdict: aggregate latest records into one table
# Project : canine-verify (Orbital Alchemists)
# Law     : READ-ONLY aggregator. Scans this band's records/, walks
#           newest-first per script family, reads the first record
#           that carries a verdict signature, prints the band table
#           and OVERALL. No chain access, no tx, free, idempotent.
#           Re-running scripts is a human choice; never done here.
# Signatures (filmed 2026-12-29/30):
#           keys     -> "node_ok   : yes"          (no verdict line)
#           fund     -> "verdict   : PASS"         (lowercase)
#           feegrant -> "overall   : PASS"         (lowercase)
#           controls -> "overall   : PASS"         (lowercase)
#           free     -> "OVERALL: PASS"            (uppercase)
# Usage   : ./10_verify_fees/90_verdict.sh   (no CONFIG edits needed)
# ============================================================

# ---------------- CONFIG (per rig) ----------------
VERBOSE="no"   # yes = also print each matched verdict line + skipped stubs
# ---------------------------------------------------

# ---------------- shared helpers (sourced from lib/) ----------------
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
. "$SCRIPT_DIR/../lib/lib.sh"
# rig overrides: untracked config.env in this band dir wins over defaults above
CONFIG_ENV="$SCRIPT_DIR/config.env"
[ -f "$CONFIG_ENV" ] && . "$CONFIG_ENV"

OUTDIR="$(cd "$(dirname "$0")" && pwd)/records"
mkdir -p "$OUTDIR" || { say "CONFIG: cannot create records dir"; exit 0; }
OUTFILE="$OUTDIR/verdict_$(date -u +%Y%m%d_%H%M%S).txt"

main() {

ABOUT="Reads this band's records/ directory (NO chain access, nothing broadcast):
picks the newest record per script family that carries a verdict signature,
extracts PASS/FAIL, prints the band table and OVERALL. Aborted-run stubs
(no verdict line) are skipped. Free and idempotent."
echo "-- what this script does --"
printf '%s\n' "$ABOUT"
printf 'continue? [y/N] '
read -r ANS || ANS=""
case "$ANS" in
  y|Y|yes|YES) echo "confirmed : yes -- proceeding" ;;
  *) echo "confirmed : no -- aborted, nothing done"; exit 0 ;;
esac

  say "== 90_verdict =="
  say "run at    : $(date -u +%Y-%m-%dT%H:%M:%SZ)  (read-only aggregator)"
  say "band      : 10_verify_fees"
  say "-- band table (newest signed record per script) --"
  printf '%-10s %-7s %-21s %s\n' "script" "verdict" "last run" "record"

  OVERALL="PASS"; GREEN=0; TOTAL=0
  for prefix in keys fund feegrant controls free; do
    TOTAL=$((TOTAL + 1))
    case "$prefix" in
      keys)     PRE='^node_ok[[:space:]]*: yes'; FRE='^node_ok[[:space:]]*: no' ;;
      fund)     PRE='^verdict[[:space:]]*: PASS'; FRE='^verdict[[:space:]]*: FAIL' ;;
      feegrant) PRE='^overall[[:space:]]*: PASS'; FRE='^overall[[:space:]]*: FAIL' ;;
      controls) PRE='^overall[[:space:]]*: PASS'; FRE='^overall[[:space:]]*: FAIL' ;;
      free)     PRE='^OVERALL: PASS';             FRE='^OVERALL: FAIL' ;;
    esac
    REC=""; SKIPPED=0
    for cand in $(ls -1t "$SCRIPT_DIR/records/${prefix}_"*.txt 2>/dev/null); do
      if grep -Eq "$PRE|$FRE" "$cand"; then REC="$cand"; break; fi
      SKIPPED=$((SKIPPED + 1))
    done
    if [ -z "$REC" ]; then
      if [ "$SKIPPED" -gt 0 ]; then STATE="NO-SIG"; else STATE="NO RUN"; fi
      STAMP="-"; DETAIL="(no signed record)"
      OVERALL="FAIL"
    else
      if grep -Eq "$PRE" "$REC"; then STATE="PASS"; GREEN=$((GREEN + 1)); else STATE="FAIL"; OVERALL="FAIL"; fi
      STAMP=$(grep -m1 '^run at' "$REC" | awk '{print $4}')
      DETAIL=$(basename "$REC")
      if [ "$VERBOSE" = "yes" ]; then
        say "  $DETAIL: $(grep -E "$PRE|$FRE" "$REC" | head -1)"
        [ "$SKIPPED" -gt 0 ] && say "  $DETAIL: skipped $SKIPPED verdict-less record(s) before this one"
      fi
    fi
    printf '%-10s %-7s %-21s %s\n' "$prefix" "$STATE" "${STAMP:--}" "$DETAIL"
  done

  say "-- band verdict --"
  say "OVERALL: $OVERALL - $GREEN/$TOTAL scripts green (latest signed records)"
  say "law      : FAIL means a script's newest signed record is FAIL, NO-SIG, or missing"
  say "record    : $OUTFILE"
  say "== end =="
}

main 2>&1 | tee "$OUTFILE"
exit 0
