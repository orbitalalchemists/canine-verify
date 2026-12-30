#!/usr/bin/env bash
# 40_verify_live/20_probe_peers.sh - ANODE request (2): peer status probe
# Compares live peers (/net_info) against configured persistent_peers (config.toml).
# Read-only: writes a record file and band state. Nothing on the chain is changed.

# ---------------- CONFIG (per rig; band config.env overrides) ----------------
BIN="${BIN:-$HOME/bin/canined}"
NODE="${NODE:-tcp://localhost:26657}"
EXPECTED_CHAIN_ID="${EXPECTED_CHAIN_ID:-jackal-testnet-1}"
NODE_HOME="${NODE_HOME:-$HOME/.canine}"

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"

. "$SCRIPT_DIR/../lib/lib.sh"

OUTDIR="$SCRIPT_DIR/records"
mkdir -p "$OUTDIR" || { echo "CONFIG: cannot create $OUTDIR"; exit 0; }
OUTFILE="$OUTDIR/peers_$(date -u +%Y%m%d_%H%M%S).txt"

main() {

ABOUT="Reads live peers (/net_info) and configured persistent_peers
(config.toml), reports IDs, connection direction and IPs, and flags
mismatches: connected-but-unconfigured, and configured-but-absent
(cometbft rejects dials whose answering ID differs - a mismatch shows
as configured-but-absent). Read-only - nothing is changed."
echo "-- what this script does --"
printf '%s\n' "$ABOUT"
printf 'continue? [y/N] '
read -r ANS || ANS=""
case "$ANS" in
  y|Y|yes|YES) echo "confirmed : yes -- proceeding" ;;
  *) echo "confirmed : no -- aborted, nothing done"; exit 0 ;;
esac

  # rig overrides (sourced after defaults: command-line env still wins)
  CONFIG_ENV="$SCRIPT_DIR/config.env"
  [ -f "$CONFIG_ENV" ] && . "$CONFIG_ENV"

  say "== 20_probe_peers =="
  say "run at    : $(date -u +%Y-%m-%dT%H:%M:%SZ)  host=$(hostname)"
  HTTP_NODE=$(printf '%s' "$NODE" | sed 's|^tcp:|http:|')

  # 1) node sanity (own status also tags the state writes)
  ST=$("$BIN" status --node "$NODE" 2>/dev/null)
  if [ -z "$ST" ]; then say "rpc       : $NODE  UNREACHABLE - boot the rig and rerun"; return 0; fi
  NET=$(printf '%s' "$ST" | jq -r '.NodeInfo.network // ""')
  HEIGHT=$(printf '%s' "$ST" | jq -r '.SyncInfo.latest_block_height // ""')
  [ "$NET" = "$EXPECTED_CHAIN_ID" ] || say "  NOTE: chain=$NET != expected '$EXPECTED_CHAIN_ID'"
  say "rpc       : $NODE  chain=$NET height=$HEIGHT"

  # 2) configured persistent_peers (IDs only, deduped)
  CT="$NODE_HOME/config/config.toml"
  if [ ! -f "$CT" ]; then say "  NOTE: config.toml not found at $CT"; fi
  CFG_RAW=$(sed -n 's/^persistent_peers *= *"\([^"]*\)".*/\1/p' "$CT" 2>/dev/null | head -1)
  CFG_IDS=""
  [ -n "$CFG_RAW" ] && CFG_IDS=$(printf '%s' "$CFG_RAW" | tr ',' '\n' | sed -E 's/@.*//' | sed '/^$/d' | sort -u)
  NCFG=$(printf '%s\n' "$CFG_IDS" | grep -c .)
  [ "$NCFG" = 0 ] && say "configured: none in persistent_peers (normal for a solo rig)"

  # 3) live peers (filmed empty path; populated rows film on orion)
  NI=$(curl -s "$HTTP_NODE/net_info")
  NLIVE=$(printf '%s' "$NI" | jq -r '.result.peers | length' 2>/dev/null)
  case "$NLIVE" in ''|*[!0-9]*) say "rpc       : /net_info UNREADABLE"; return 0 ;; esac
  say "-- live peers ($NLIVE) --"
  LIVE_IDS=""
  FLAGS=0
  if [ "$NLIVE" -gt 0 ]; then
    ROWS=$(printf '%s' "$NI" | jq -r '.result.peers[] | [.node_info.id, (if .is_outbound then "outbound" else "inbound" end), (.remote_ip // "?")] | join("|")')
    while IFS= read -r row; do
      [ -n "$row" ] || continue
      pid=${row%%|*}; rest=${row#*|}; pdir=${rest%%|*}; rip=${rest#*|}
      say "peer      : $pid  dir=$pdir  ip=$rip"
      LIVE_IDS="$LIVE_IDS$pid"$'\n'
      printf '%s\n' "$CFG_IDS" | grep -qx "$pid" || { say "  FLAG: connected but NOT in persistent_peers"; FLAGS=$((FLAGS+1)); }
    done <<< "$ROWS"
  else
    say "peer      : none (normal for a solo rig - reported, not failed)"
  fi

  # 4) configured-but-absent (down peer, or one answering with a different ID)
  if [ "$NCFG" -gt 0 ]; then
    while IFS= read -r cid; do
      [ -n "$cid" ] || continue
      printf '%s' "$LIVE_IDS" | grep -qx "$cid" || { say "  FLAG: configured $cid absent from live peers (down, or answering with a DIFFERENT ID)"; FLAGS=$((FLAGS+1)); }
    done <<< "$CFG_IDS"
  fi

  # 5) summary + band state (state law)
  say "-- summary --"
  say "peers     : live=$NLIVE  configured=$NCFG  flags=$FLAGS"
  state_set PEER_LIVE_COUNT "$NLIVE"
  state_set PEER_CONFIG_COUNT "$NCFG"
  state_set PEER_FLAGS "$FLAGS"
}

main 2>&1 | tee "$OUTFILE"
exit 0
