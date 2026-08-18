# AXI4-Lite Custom IP & Verification Environment

A complete, self-contained AMBA AXI4-Lite slave IP, featuring full hardware integration for Xilinx Zynq-7000 SoCs and a class-based (UVM-flavoured but dependency-free) SystemVerilog verification environment. 

This repository covers the complete RTL-to-Bitstream pipeline: from interface-based and constrained-random simulation to physical IP packaging, Block Design integration with an ARM Cortex-A9 Processing System, and timing-closed bitstream generation.

## Contents

* [What's in here](#whats-in-here)
* [Zynq-7000 Hardware Integration](#zynq-7000-hardware-integration)
* [Quick Start: Simulation](#quick-start-simulation)
* [Running against a real simulator](#running-against-a-real-simulator)
* [Architecture](#architecture)
* [A note on tool compatibility](#a-note-on-tool-compatibility)
* [Verification plan](#verification-plan)

## What's in here

    .
    ├── axi_lite_if.sv               interface + embedded SVA protocol checker
    ├── axi_lite_slave_dut.sv        reference AXI4-Lite slave (interface port)
    ├── axi_lite_slave_dut_flat.sv   same DUT logic, flat ports (used for Vivado IP Packaging)
    ├── component.xml                Vivado IP definition file
    ├── Results/                     Hardware synthesis, layout, timing closure, power, and waveform screenshots
    ├── tb_flat_iverilog.sv          procedural fallback TB - verified passing in Vivado Xsim/Icarus
    ├── axi_lite_*                   Class-based TB environment (driver, monitor, scoreboard, coverage)
    ├── tb_top.sv                    sim top: clk/rst, test selection, watchdog
    ├── run_regression.py            regression runner (directed suite + N random seeds)
    ├── docs/
    │   └── verification_plan.md     test plan, coverage plan, sign-off checklist
    └── Makefile

## Zynq-7000 Hardware Integration

<img src="Results/block%20diagram.png" alt="Zynq-7000 Block Design" width="800"/>

This IP has been fully packaged and integrated into a Vivado Block Design targeting the `xc7020clg484-1` (ZedBoard) architecture. 

**Why `axi_lite_slave_dut_flat.sv`?**
Vivado’s IP Packager can struggle to infer AXI interfaces from SystemVerilog `interface` constructs. The `_flat` variant of the DUT breaks the ports out into standard AXI signals (`AWADDR`, `WVALID`, etc.), allowing Vivado to perfectly auto-infer the AXI4-Lite interface, clock, and active-low reset dependencies. 

**Implementation Details:**
1. **IP Packaging:** The flat RTL is packaged via Vivado into a custom User Repository, generating the `component.xml`.
2. **Block Design (PS-PL Integration):** The IP is instantiated alongside the Zynq7 Processing System and wired via an AXI Interconnect using Connection Automation.
3. **Memory Mapping:** The ARM processor accesses the custom slave registers via a 1GB address space allocation (Base Address: `0x4000_0000`).
4. **Timing & Bitstream:** The design successfully passes place-and-route with positive timing slack (WNS > 2.9 ns) and generates a complete bitstream (`.xsa` hardware handoff ready for Vitis / QEMU emulation). 
5. **Power Analysis:** Post-implementation power analysis reports a total on-chip power of 1.676 W (92% dynamic, 8% static), maintaining a safe junction temperature of 44.3°C.

<img src="Results/timing.png" alt="Implementation Timing Summary" width="800"/>
<br>
<img src="Results/power.png" alt="Implementation Power Summary" width="800"/>

*See the `Results/` directory for additional block diagrams, implemented device slices, power reports, and timing summaries.*

## Quick Start: Simulation

<img src="Results/simualtion.png" alt="AXI-Lite Simulation Waveform" width="800"/>

You can verify the core logic immediately without a heavy IDE or simulator license. 

**Via Vivado Xsim:**
Set `tb_flat_iverilog.sv` as the top module in your Simulation Sources and run a Behavioral Simulation. This will output waveforms confirming exact handshake timings, address decoding, and internal register state changes upon valid write transactions.

**Via Icarus Verilog:**
If you have `iverilog` on your PATH (e.g., `apt install iverilog`), run:
    make iverilog_flat

Expected output:
    =====================================================================
     TB_FLAT_IVERILOG RESULT: PASS=54 FAIL=0
    =====================================================================
     RESULT: ALL CHECKS PASSED

This tests basic write/read, byte-strobe read-modify-write, unaligned/out-of-range SLVERR on both channels, read-side-effect counters, back-to-back beats, and reset recovery. 

## Running against a real simulator

The full verification deliverable (interfaces, clocking blocks, constrained-random classes, concurrent assertions) is written against full IEEE 1800-2017 SystemVerilog. Run this via:

    make vcs    TEST=smoke_test
    make vcs    TEST=random_test SEED=42 NUM_TXNS=500
    make questa TEST=error_response_test
    make xrun   TEST=back_to_back_test

*Note: Test selection is a runtime plusarg (`+TESTNAME=<name>`), not a recompile.*

## Architecture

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

*   **Independent Monitor/Driver:** The monitor reconstructs transactions purely from pin activity. The scoreboard cross-checks driver-observed vs. monitor-observed counts to prevent a buggy driver from masking a DUT bug.
*   **Concurrent Channel Driving:** AW and W are driven from two forked processes with independent randomized delays, strictly testing the slave's ability to handle the AXI4-Lite allowance for address and data arriving in any order.
*   **Interface-Owned Protocol Checks:** `axi_lite_if` owns the clocking blocks and protocol assertions. Every test gets race-free sampling and SVA protocol checking for free.

## A note on tool compatibility

The class-based environment requires a full IEEE 1800-2017 SV simulator (VCS, Xcelium, Questa). Icarus Verilog does not support class randomization, clocking blocks, or concurrent assertions. 

The `_flat` fallback TB (`sim/tb_flat_iverilog.sv`) exists to prove the DUT logic functions correctly in open-source simulators. During development, this version successfully caught a classic post-clock-edge sampling race that deadlocked the read channel, emphasizing the necessity of clocking blocks in the primary testbench. 

## Verification plan

The full test plan, functional coverage plan (transaction-level and cycle-level crosses), and sign-off checklists are available in `docs/verification_plan.md`. This details explicit scope limitations (e.g., single outstanding transaction per channel) to ensure transparent verification bounds.
