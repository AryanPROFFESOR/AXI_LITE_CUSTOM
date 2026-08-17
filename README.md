# AXI4-Lite Custom IP & Verification Environment

A complete, self-contained AMBA AXI4-Lite slave IP, featuring full hardware integration for Xilinx Zynq-7000 SoCs and a class-based (UVM-flavoured but dependency-free) SystemVerilog verification environment.

This repository covers the complete RTL-to-Bitstream pipeline: from interface-based and constrained-random simulation to physical IP packaging, Block Design integration with an ARM Cortex-A9 Processing System, and timing-closed bitstream generation.

## Contents

* [What's in here](https://www.google.com/search?q=%23whats-in-here)
* [Zynq-7000 Hardware Integration](https://www.google.com/search?q=%23zynq-7000-hardware-integration)
* [Quick Start: Simulation](https://www.google.com/search?q=%23quick-start-simulation)
* [Running against a real simulator](https://www.google.com/search?q=%23running-against-a-real-simulator)
* [Architecture](https://www.google.com/search?q=%23architecture)
* [A note on tool compatibility](https://www.google.com/search?q=%23a-note-on-tool-compatibility)
* [Verification plan](https://www.google.com/search?q=%23verification-plan)

## What's in here

```text
.
├── axi_lite_if.sv               interface + embedded SVA protocol checker
├── axi_lite_slave_dut.sv        reference AXI4-Lite slave (interface port)
├── axi_lite_slave_dut_flat.sv   same DUT logic, flat ports (used for Vivado IP Packaging)
├── component.xml                Vivado IP definition file
├── Results/                     Hardware synthesis, layout, timing closure, and waveform screenshots
├── tb_flat_iverilog.sv          procedural fallback TB - verified passing in Vivado Xsim/Icarus
├── axi_lite_*                   Class-based TB environment (driver, monitor, scoreboard, coverage)
├── tb_top.sv                    sim top: clk/rst, test selection, watchdog
├── run_regression.py            regression runner (directed suite + N random seeds)
├── docs/
│   └── verification_plan.md     test plan, coverage plan, sign-off checklist
└── Makefile

```

## Zynq-7000 Hardware Integration

This IP has been fully packaged and integrated into a Vivado Block Design targeting the `xc7020clg484-1` (ZedBoard) architecture.

**Why `axi_lite_slave_dut_flat.sv`?**
Vivado’s IP Packager can struggle to infer AXI interfaces from SystemVerilog `interface` constructs. The `_flat` variant of the DUT breaks the ports out into standard AXI signals (`AWADDR`, `WVALID`, etc.), allowing Vivado to perfectly auto-infer the AXI4-Lite interface, clock, and active-low reset dependencies.

**Implementation Details:**

1. **IP Packaging:** The flat RTL is packaged via Vivado into a custom User Repository, generating the `component.xml`.
2. **Block Design (PS-PL Integration):** The IP is instantiated alongside the Zynq7 Processing System and wired via an AXI Interconnect using Connection Automation.
3. **Memory Mapping:** The ARM processor accesses the custom slave registers via a 1GB address space allocation (Base Address: `0x4000_0000`).
4. **Timing & Bitstream:** The design successfully passes place-and-route with positive timing slack (WNS > 2.9 ns) and generates a complete bitstream (`.xsa` hardware handoff ready for Vitis / QEMU emulation).

*See the `Results/` directory for block diagrams, implemented device slices, power reports, and timing summaries.*

## Quick Start: Simulation

You can verify the core logic immediately without a heavy IDE or simulator license.

**Via Vivado Xsim:**
Set `tb_flat_iverilog.sv` as the top module in your Simulation Sources and run a Behavioral Simulation. This will output waveforms confirming exact handshake timings, address decoding, and internal register state changes upon valid write transactions.

**Via Icarus Verilog:**
If you have `iverilog` on your PATH (e.g., `apt install iverilog`), run:

```bash
make iverilog_flat

```

Expected output:

```text
=====================================================================
 TB_FLAT_IVERILOG RESULT: PASS=54 FAIL=0
=====================================================================
 RESULT: ALL CHECKS PASSED

```

This tests basic write/read, byte-strobe read-modify-write, unaligned/out-of-range SLVERR on both channels, read-side-effect counters, back-to-back beats, and reset recovery.

## Running against a real simulator

The full verification deliverable (interfaces, clocking blocks, constrained-random classes, concurrent assertions) is written against full IEEE 1800-2017 SystemVerilog. Run this via:

```bash
make vcs    TEST=smoke_test
make vcs    TEST=random_test SEED=42 NUM_TXNS=500
make questa TEST=error_response_test
make xrun   TEST=back_to_back_test

```

*Note: Test selection is a runtime plusarg (`+TESTNAME=<name>`), not a recompile.*

## Architecture

```text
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

```

* **Independent Monitor/Driver:** The monitor reconstructs transactions purely from pin activity. The scoreboard cross-checks driver-observed vs. monitor-observed counts to prevent a buggy driver from masking a DUT bug.
* **Concurrent Channel Driving:** AW and W are driven from two forked processes with independent randomized delays, strictly testing the slave's ability to handle the AXI4-Lite allowance for address and data arriving in any order.
* **Interface-Owned Protocol Checks:** `axi_lite_if` owns the clocking blocks and protocol assertions. Every test gets race-free sampling and SVA protocol checking for free.

## A note on tool compatibility

The class-based environment requires a full IEEE 1800-2017 SV simulator (VCS, Xcelium, Questa). Icarus Verilog does not support class randomization, clocking blocks, or concurrent assertions.

The `_flat` fallback TB (`sim/tb_flat_iverilog.sv`) exists to prove the DUT logic functions correctly in open-source simulators. During development, this version successfully caught a classic post-clock-edge sampling race that deadlocked the read channel, emphasizing the necessity of clocking blocks in the primary testbench.

## Verification plan

The full test plan, functional coverage plan (transaction-level and cycle-level crosses), and sign-off checklists are available in `docs/verification_plan.md`. This details explicit scope limitations (e.g., single outstanding transaction per channel) to ensure transparent verification bounds.# AXI4-Lite Verification Environment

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
