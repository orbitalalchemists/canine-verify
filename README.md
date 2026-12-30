# canine-verify

Band-structured verification kit for a Jackal canine-chain testnet, by
Orbital Alchemists. Read-only discovery plus real-transaction fee proofs,
run from your own rig against a node you control — built to answer
"is the testnet healthy, and is the fee machinery behaving?" with evidence
files, not screenshots.

## How it works

Bands are numbered with gaps (00, 10, 20...) so new bands slot in without
renaming. Each script:

- prints **what it does** and asks for confirmation before anything happens
- sources shared helpers from lib/lib.sh
- reads rig specifics from its **CONFIG header**, overridable by an
  untracked config.env in the band directory (see config.env.example)
- writes evidence to records/ (append-only, one file per run), scratch
  to tx-work/, and discovered facts to state/env.sh

Scripts that discover a fact write it to the band's state/env.sh; later
scripts cross-check live data against it and warn on mismatch. Stale state
never wins — live derivation is always the truth.

## Bands

- 00_discovery/ — binary version, node status, keyring + balances — proven
- 10_verify_fees/ — keys, funding, feegrant, fee controls, the fee-free
  whitelist, band verdict — proven

10_verify_fees/90_verdict.sh is a read-only aggregator: it scans records/,
takes the newest signed record per script, and prints the band table plus
an OVERALL verdict. No chain access, free, idempotent.

Planned: a provider band (storage provider online, real uploads) and a
governance band (vote, halt, swap, restart rehearsal).

## Quick start

    git clone https://github.com/orbitalalchemists/canine-verify.git
    cd canine-verify/00_discovery
    cp ../config.env.example config.env    # edit for your rig
    ./10_binary_and_node.sh                # read-only, safe anywhere

Notes before you broadcast anything:

- 10_verify_fees needs the fee-band tx templates on your rig
  (TEMPLATE_DIR); they are not part of this repo yet.
- Broadcasting scripts are **not idempotent** — every run is a new
  transaction. Amounts are deliberately tiny testnet sums (thousands of
  ujkl; 1 JKL = 1,000,000 ujkl) on a chain you own.
- Keep real keys out of test rigs. Use a scratch keyring
  (--keyring-backend test) and faucet-funded test accounts only.

## Evidence law

- records/ — append-only run evidence; the verdict scripts read these.
- tx-work/ — per-run scratch, overwritten each run.
- state/ — machine-readable facts for cross-checking.
- config.env — your rig's overrides; never committed.

All of the above are gitignored: the repo ships source, your rigs hold the
evidence.

## Lineage

Proven on Sich's devrig against jackal-testnet-1
(canined v5.1.2 baseline): fee-free whitelist behaviour matches the fork's
x/auth/ante/fee.go read from source — see NOTES.md for the mechanism.
