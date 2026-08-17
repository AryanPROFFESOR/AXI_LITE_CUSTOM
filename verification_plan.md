# AXI4-Lite Verification Plan

## 1. DUT under test

`axi_lite_slave_dut` — an AMBA AXI4-Lite (IHI0022D) compliant slave exposing
`NUM_REGS` (default 16) word-addressable, byte-strobed registers.

- `reg[0]`, `reg[2..NUM_REGS-1]`: plain read/write, byte-strobe honored on write.
- `reg[1]`: read-side-effect register — value returned increments on every read
  (models a status/FIFO-count style register; exists specifically to force
  the environment to handle non-idempotent reads correctly).
- Any unaligned address (`addr[1:0] != 0`) or address at/above
  `NUM_REGS*4` -> `SLVERR` on the relevant channel (B or R), no register
  side effect.
- Single outstanding transaction per channel (AXI4-Lite requirement — no
  ID field, so no reordering is possible/expected).

## 2. Verification goals

1. Protocol compliance against IHI0022D (handshake stability, no
   VALID-on-READY dependency, signal stability while stalled, legal
   response encodings).
2. Functional correctness of the register file, byte-strobe RMW behavior,
   and the read-side-effect register.
3. Correct error responses on unaligned/out-of-range access on both
   read and write paths.
4. Robustness under all AW/W arrival orderings (AW-first, W-first,
   simultaneous) and under master/slave-side backpressure on every channel.
5. No dropped, duplicated, or misattributed transactions — verified by
   cross-checking two independent observation paths (driver completion vs.
   passive monitor).

## 3. Test plan

| # | Test (class in `axi_lite_tests.sv`) | Intent | Key checks |
|---|---|---|---|
| 1 | `smoke_test` | Bring-up sanity | Single write + read-back completes with OKAY |
| 2 | `directed_regs_test` | Address decode sweep | Every valid register write/read-back returns correct data + OKAY |
| 3 | `byte_strobe_test` | Byte-lane RMW | Each of the 4 byte lanes written independently; unwritten lanes preserved |
| 4 | `error_response_test` | Error path | Unaligned write/read, out-of-range write/read, far-out-of-range write all return SLVERR, no register side effect |
| 5 | `back_to_back_test` | Pipelining / throughput | Zero-delay consecutive beats across all registers; simultaneous AW+AR fire in the same cycle window |
| 6 | `read_side_effect_test` | Stateful register semantics | 8 consecutive reads of `reg[1]` return a strictly incrementing sequence |
| 7 | `reset_recovery_test` | Warm-reset behaviour | Normal traffic, drain to idle, pulse a mid-simulation reset via `tb_top`'s event-based reset request, confirm the DUT accepts and correctly completes fresh transactions afterward |
| 8 | `random_test` | Constrained-random regression | Mixed read/write, randomized addr (incl. ~15% out-of-range), randomized delays on every channel, randomized `BREADY`/`RREADY` stalling; run across ≥10 seeds in CI |

Random-test constraints (see `axi_lite_transaction.sv`):
- `aw_delay`, `w_delay`, `ar_delay` ∈ [0,4] cycles — covers zero-wait and
  multi-cycle-stalled address/data phases.
- `resp_ready_delay` ∈ [0,3], gated by `ready_stall_b`/`ready_stall_r`
  (~20% of transactions) — covers master-side backpressure on B/R.
- `strb` defaults to full-word (`soft` constraint) but is free to randomize
  to any byte pattern when explicitly overridden (as in `byte_strobe_test`)
  or left to randomize in `random_test`.

## 4. Checking strategy

- **Scoreboard (golden reference model).** Maintains its own `ref_mem[]`
  and `ref_read_count`, mirroring the DUT's documented behavior exactly
  (not its RTL implementation). Every completed write updates the model;
  every completed read predicts expected data/response *before* comparing
  against what the driver observed. A mismatch is a `$error` with full
  transaction context (address, expected vs. actual).
- **Dual observation cross-check.** The monitor independently reconstructs
  every write and read purely from pin activity. At end of test, the
  scoreboard compares monitor-observed vs. driver-observed transaction
  counts; any discrepancy (dropped or duplicated beat, or a monitor/driver
  disagreement on response code) is flagged as a scoreboard failure, not
  just a silent count mismatch.
- **Protocol assertions (SVA, in `axi_lite_if.sv`).** Independent of the
  scoreboard; catch protocol violations even in tests that don't specifically
  target them: VALID-stable-until-READY, payload-stable-while-stalled, no
  X/Z on control/payload while valid, legal response encodings, and
  reset behavior. These run for every test automatically since they're bound
  into the interface, not the environment.

## 5. Functional coverage plan

`axi_lite_coverage.sv` defines two covergroups:

**`cg_txn`** (sampled per completed transaction):
- `cp_dir`: write vs. read.
- `cp_reg_idx`: every legal register index individually (bins `[0:NUM_REGS-1]`).
- `cp_resp`: OKAY / SLVERR / other.
- `cp_strb`: full-word, each single-byte lane, and "other" (multi-byte
  non-full patterns).
- `cp_addr_align` × `cp_addr_range`: aligned/unaligned crossed with
  in-range/out-of-range.
- Crosses: dir×resp (confirms every response code seen on both channels),
  reg_idx×dir (every register exercised both ways), and
  align×range×resp (confirms the DUT's error decode logic is exercised
  in all four legality combinations, not just "some errors happened").

**`cg_handshake`** (sampled every clock edge directly off the interface):
- Zero-wait-state fire vs. stalled, independently for AW, W, AR, R.
- AW-leads-W ordering indicator.
- Simultaneous AW-fire and AR-fire in the same cycle (concurrent channel
  activity — the case most likely to expose slave-side channel arbitration
  bugs).

**Coverage closure criterion:** ≥95% on `cg_txn` and ≥90% on `cg_handshake`
after the full directed suite plus 10 `random_test` seeds at
`NUM_TXNS=500`; any uncovered bin at that point is triaged (either add a
directed test or explain why the bin is unreachable/not applicable).

## 6. Sign-off checklist

- [ ] All directed tests (1–7) PASS with zero scoreboard failures.
- [ ] `random_test` PASS across ≥20 distinct seeds, `NUM_TXNS≥500` each,
      zero scoreboard failures, zero SVA failures.
- [ ] Driver-observed vs. monitor-observed transaction counts match on
      every run (no silent drops).
- [ ] Coverage closure criteria in §5 met, or every gap has a written
      waiver.
- [ ] No `$error`/`$fatal` from the SVA checker across the full regression.
- [ ] Regression (`scripts/run_regression.py`) exits 0.

## 7. Known scope limitations (by design, documented rather than silently
     assumed)

- Single outstanding transaction per channel only — matches the AXI4-Lite
  spec (no transaction ID field exists to support reordering); not a gap.
- `PROT` bits are driven and captured but the reference DUT does not
  implement access-permission enforcement (no secure/privileged partition
  in the register map) — coverage on `prot` values exists at the interface
  level (assertions check they're never X) but there's no *functional*
  cross of prot × access-outcome, since the DUT doesn't branch on it. If a
  real target DUT does enforce `PROT`, add that cross and directed tests
  for the privilege-violation path before sign-off.
- No low-power (CACTIVE/CSYSREQ) or QoS extensions modeled — out of scope
  for AXI4-**Lite** (those are full-AXI concepts).
- `reset_recovery_test` only pulses reset once the bus is confirmed idle
  (see the comment on that class in `axi_lite_tests.sv`). It does **not**
  cover a reset asserted mid-handshake, because the driver has no abort
  logic today and a forked driver process stuck waiting on a `*READY`
  that reset has forced low would simply hang rather than recover. That's
  a real gap, not a nitpick — if the target DUT needs to guarantee clean
  behaviour under an arbitrarily-timed reset (most do), add abort
  handling to `axi_lite_driver.sv` and a matching mid-handshake reset test
  before treating reset coverage as complete.


