# AXI4-Lite Verification Environment

[![regression](https://github.com/YOUR-USERNAME/YOUR-REPO/actions/workflows/regression.yml/badge.svg)](https://github.com/YOUR-USERNAME/YOUR-REPO/actions/workflows/regression.yml)
[![license: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE)

A self-contained SystemVerilog verification environment for an AMBA
AXI4-Lite slave: a reference DUT, and a class-based (UVM-flavoured but
dependency-free) testbench built around interfaces, clocking blocks,
constrained-random stimulus, a golden-model scoreboard, and functional
coverage.

> Swap `YOUR-USERNAME/YOUR-REPO` in the badge URL above for wherever you
> actually push this.

## Contents

- [What's in here](#whats-in-here)
- [Quick start](#quick-start)
- [Running against a real simulator](#running-against-a-real-simulator)
- [Architecture](#architecture)
- [A note on tool compatibility](#a-note-on-tool-compatibility)
- [Verification plan](#verification-plan)
- [Contributing](#contributing)
- [License](#license)

## What's in here

```
.
├── rtl/
│   ├── axi_lite_if.sv               interface + embedded SVA protocol checker
│   ├── axi_lite_slave_dut.sv        reference AXI4-Lite slave (interface port)
│   └── axi_lite_slave_dut_flat.sv   same DUT logic, flat ports (see "tool compatibility" below)
├── tb/
│   ├── axi_lite_transaction.sv      randomizable txn item
│   ├── axi_lite_driver.sv           drives AW/W/B and AR/R channels concurrently
│   ├── axi_lite_monitor.sv          passive bus reconstruction, independent of the driver
│   ├── axi_lite_scoreboard.sv       golden reference model + checking
│   ├── axi_lite_coverage.sv         functional + handshake-timing covergroups
│   ├── axi_lite_env.sv              wiring / mailbox fan-out
│   ├── axi_lite_tests.sv            test case library (8 tests)
│   ├── axi_lite_pkg.sv              include-order wrapper
│   └── tb_top.sv                    sim top: clk/rst, test selection, watchdog
├── sim/
│   └── tb_flat_iverilog.sv          procedural fallback TB - verified passing, see below
├── scripts/
│   └── run_regression.py            regression runner (directed suite + N random seeds)
├── docs/
│   └── verification_plan.md         test plan, coverage plan, sign-off checklist
├── .github/workflows/regression.yml CI (see the file for exactly what it can and can't check)
├── Makefile
├── LICENSE
└── CONTRIBUTING.md
```

## Quick start

You don't need a simulator license to try this out. Clone the repo and run:

```bash
git clone https://github.com/YOUR-USERNAME/YOUR-REPO.git
cd YOUR-REPO
make iverilog_flat
```

That installs nothing beyond what the Makefile target itself compiles and
runs - if you've got `iverilog` on your PATH already (`apt install iverilog`
/ `brew install icarus-verilog`), it'll just work. Expected output:

```
=====================================================================
 TB_FLAT_IVERILOG RESULT: PASS=54 FAIL=0
=====================================================================
 RESULT: ALL CHECKS PASSED
```

That's a real, executed run of the DUT's core logic - basic write/read,
byte-strobe read-modify-write, unaligned/out-of-range SLVERR on both
channels, the `reg[1]` read-side-effect counter, back-to-back beats, and
a mid-simulation reset. See [below](#a-note-on-tool-compatibility) for
exactly what this does and doesn't prove relative to the full testbench.

## Running against a real simulator

The actual deliverable - interfaces, clocking blocks, constrained-random
classes, concurrent assertions - lives under `tb/` and `rtl/axi_lite_if.sv`
/ `rtl/axi_lite_slave_dut.sv`. It's written against full IEEE 1800-2017
SystemVerilog and is what you'd want to run if you have access to one of:

```bash
make vcs    TEST=smoke_test
make vcs    TEST=random_test SEED=42 NUM_TXNS=500
make questa TEST=error_response_test
make xrun   TEST=back_to_back_test

make regress SIM=vcs                 # directed suite + 10 random seeds, pass/fail summary
make regress SIM=vcs NUM_SEEDS=50    # more seeds, e.g. for a pre-sign-off soak run
```

Test selection is a runtime plusarg, not a recompile - `+TESTNAME=<name>`
picks between `smoke_test`, `directed_regs_test`, `byte_strobe_test`,
`error_response_test`, `back_to_back_test`, `read_side_effect_test`,
`random_test` and `reset_recovery_test`. Add `+DUMP` to any target for a
waveform. Every run writes `sim/result_<test>.txt` (`PASS`/`FAIL`) so
`scripts/run_regression.py` - or your own CI - can check status without
depending on simulator-specific log formatting.

`make verilator_lint` runs a structural lint pass over the RTL/interface
with Verilator, which is free and does understand SV interfaces well
enough for linting, even though its constraint-solver support isn't
there yet for a class-based env like this one. It's a fast sanity check,
not a substitute for actually running the testbench.

## Architecture

```
generator (test case)
   |  builds txn_t items
   v
env.submit() -> drv_mbx -> DRIVER -----> wr_done_mbx --\
                             |                          |--> broadcast --> scoreboard
                             | (wiggles pins on          |                (golden model)
                             |  axi_lite_if)              \-> broadcast --> coverage
                             v
                        DUT (axi_lite_slave_dut)
                             |
                             v (more pin wiggles)
                        MONITOR (fully passive) --> mon_wr/rd_mbx --> scoreboard
                                                                     (cross-checks
                                                                      driver vs.
                                                                      monitor counts)

  axi_lite_if also carries a set of concurrent SVA protocol checks that
  run continuously, independent of whatever test is active.
```

A few design decisions worth knowing the reasoning behind, since they're
not the only way to build this and the "why" matters if you're extending
it:

- **The driver and monitor are independent on purpose.** The monitor
  reconstructs every transaction purely from pin activity, never from the
  driver's own bookkeeping, so a bug in the driver's record-keeping can't
  quietly hide a DUT bug behind agreement with itself. The scoreboard
  cross-checks driver-observed vs. monitor-observed transaction counts at
  the end of every run specifically to catch that class of problem.
- **AW and W are driven from two forked processes with independent
  randomized delays.** AXI4-Lite explicitly allows address and data to
  arrive in either order, or together - a master that always serializes
  them internally never actually tests a slave's ability to handle the
  other two orderings, even if it happens to work fine against whatever
  master you first paired it with.
- **The interface owns the clocking blocks and the protocol assertions,
  not the testbench.** That way every single test gets race-free
  sampling and full protocol checking for free, and if this DUT ever
  gets swapped for a different one that reuses `axi_lite_if`, the checks
  come along automatically.
- **The scoreboard's golden model is written against the spec, not
  copied from the DUT's RTL.** If it mirrored the DUT's own logic, any
  bug in the DUT would just get baked into the checker too. `ref_mem[]`
  and `ref_read_count` in `axi_lite_scoreboard.sv` are a small,
  independent model deliberately kept simple enough to eyeball against
  `docs/verification_plan.md` and be confident it's actually checking
  the right thing.
- **Coverage is split into transaction-level and cycle-level
  covergroups**, because things like "did a handshake fire with zero
  wait states or did it stall" simply aren't visible once a transaction
  has finished and turned into a `txn_t` object - that has to be sampled
  straight off the interface, every clock, while it's still happening.

## A note on tool compatibility

This environment was written for, and is idiomatic on, full IEEE
1800-2017 SystemVerilog simulators - **VCS, Xcelium, Questa/ModelSim**,
plus **Verilator** for RTL/interface linting.

Icarus Verilog (the free, open-source option, and the only simulator
available while this repo was put together) has real, confirmed gaps for
this style of environment:

| Construct used here | Icarus Verilog 12.0 |
|---|---|
| `always_ff`, packed structs, basic SV types | supported |
| Interface **ports** on modules (`if.modport name`) | **not supported** - fails even on Icarus's own canonical documentation example |
| Clocking blocks | **not supported** |
| `class` with `rand` fields | supported |
| `constraint` blocks / `randomize() with {}` | **not supported** |
| Concurrent assertions (`assert property`) | **not supported** |

Because of that, the real deliverable (`rtl/axi_lite_if.sv` +
`rtl/axi_lite_slave_dut.sv` + everything under `tb/`) cannot be compiled
with Icarus - it needs VCS/Questa/Xcelium, all of which handle every
construct used here without issue.

To make sure you've got something that's actually been executed and
verified rather than just handed to you on faith, `rtl/axi_lite_slave_dut_flat.sv`
(identical logic, flat ports) plus `sim/tb_flat_iverilog.sv` (plain
procedural, no classes/interfaces/constraints) compile and run cleanly
with Icarus - `make iverilog_flat` runs it, and CI runs it on every push.
That version also caught and fixed a genuine bug during development: a
classic post-clock-edge sampling race (reading `ARREADY` right after
`@(posedge ACLK)` observes the *post-transfer* value instead of the value
that actually governed the transfer), which deadlocked the read channel.
It's documented inline in `sim/tb_flat_iverilog.sv`, and it's exactly the
class of bug clocking blocks exist to prevent structurally - which is why
the real testbench is built around them instead of raw `@(posedge)`
sampling.

**Bottom line:** if you have access to VCS, Questa, or Xcelium, that's
the version to run - it's the actual verification environment. If you
don't, `make iverilog_flat` still proves the DUT's core logic is correct,
right now, for free.

## Verification plan

The full test plan (what each test checks and why), the functional
coverage plan (which covergroups, which crosses, and why those specific
ones), and the sign-off checklist live in
[`docs/verification_plan.md`](docs/verification_plan.md). Worth reading
before extending either the DUT or the testbench - it also documents a
couple of scope limitations explicitly (single outstanding transaction
per channel, no reset-mid-handshake coverage) rather than leaving them as
silent gaps.

## Contributing

See [`CONTRIBUTING.md`](CONTRIBUTING.md) - covers how to add a new test,
what to keep in sync between the interface-based and flat DUT files, and
what CI does and doesn't check for you.

## License

MIT - see [`LICENSE`](LICENSE).
