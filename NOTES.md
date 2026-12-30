# NOTES — canine-test-transactions (dev rig, baseline v5.1.2)

## The fee-free whitelist — mechanism read from source (2026-12-29)
Fork: JackalLabs/cosmos-sdk-new@v0.45.17-0.20251103190617-25fd7eb141f1
(canine-chain go.mod replace block, ~:174). Jackal's own intent, from the
comment above that replace line: "using jackal labs free post proof ante
handler - better way to do this in the future."

Whitelist (fork x/auth/ante/fee.go, freeMessages ~:29): MsgPostProof,
MsgRequestAttestationForm, MsgAttest, MsgReport — exactly the storage
prover workload. Mixed txs pay.

DeductFeeDecorator pipeline (same file, read 2026-12-29):
1. shouldBeFree (~:101-105): true only if EVERY msg is whitelisted.
2. feegrant first: UseGrantedFees runs with the DECLARED fee BEFORE the
   free gate -> allowance debited even for whitelisted msgs (filmed:
   allowance 100000 -> 95000, both balances 0).
3. fee payer/granter account must EXIST (GetAccount nil -> reject):
   free still requires an existing account (same account-rows
   phenomenon as the baked-genesis story).
4. The only free step: gate (~:136) `!fee.IsZero() && !shouldBeFree`
   skips the DeductFees bank send. Nothing else is skipped.
5. Tx events still carry the declared fee (fee events with no debit).

min-gas-prices: MempoolFeeDecorator (stock, CheckTx-only) requires the
declared fee to meet the node minimum and never consults the whitelist.
Dormant on this rig (minimum-gas-prices = ""); on a min-gas node a
zero-fee whitelisted tx fails CheckTx. "Free" = declared, not charged.

Consequences:
- A provider can prove with an EMPTY balance on the direct path
  (existing account; gate skips the only balance-touching call). Also
  true for fee 0 on this rig via the IsZero half of the gate.
  Source reading — one-tx probe still owed (13b).
- feegrant's role: paying fees for NON-whitelisted traffic from a
  funded granter; not needed for pure whitelisted proofs.
- Port trap (see Decisions): a v0.47 TxFeeChecker returning an empty
  fee calls UseGrantedFees with zero — differs from the fork for
  whitelisted-feegrant txs. Custom decorator ruling stands.

## Chain laws filmed 2026-12-29 (baseline, dev rig)
- Re-grant refused: MsgGrantAllowance over an existing grant ->
  code 18 "fee allowance already exists". Cure: revoke-then-grant
  (12_feegrant.sh auto-detects).
- Failed txs still pay: non-whitelisted failure (code 1111) is still
  charged; ante collects before execution.
- Debit-then-waive: whitelisted-via-feegrant debits the allowance by
  the declared fee and charges nobody.

## Script family state
- 00, 10, 11, 12, 13: gated (about + confirm), quiet failures
  (raw_log one-liner; full detail always in tx-work/), VERBOSE switch,
  run-all + summary verdict, records in records/.
- Next: 14_free.sh (rows 1-4, whitelisted quartet, direct),
  15_verdict.sh (matrix rollup), optional 13b broke-signer probe.

### The valoper false-cosplay trap (2026-12-30)

A consensus address (the hex, and valcons) and an operator address (valoper)
are different 20 bytes from different hash families: consensus =
RIPEMD160(SHA256(ed25519 pubkey)); operator = the operator's ACCOUNT address.
`keys parse` relabels bytes between bech32 prefixes but cannot convert hash
families - relabelling the consensus hex as valoper yields a well-formed
address that belongs to nobody (false cosplay; rig-disproved 2026-12-30).
Authoritative valoper route: match the consensus pubkey against the staking
validators set. Genuine relabel: account address <-> valoper (same bytes,
prefix checksum differs) - that one is safe.
