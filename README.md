# ```markdown

# \# AXI4-Lite Custom IP \& Verification Environment

# 

# A complete, self-contained AMBA AXI4-Lite slave IP, featuring full hardware integration for Xilinx Zynq-7000 SoCs and a class-based (UVM-flavoured but dependency-free) SystemVerilog verification environment. 

# 

# This repository covers the complete RTL-to-Bitstream pipeline: from interface-based and constrained-random simulation to physical IP packaging, Block Design integration with an ARM Cortex-A9 Processing System, and timing-closed bitstream generation.

# 

# \## Contents

# 

# \* \[What's in here](#whats-in-here)

# \* \[Zynq-7000 Hardware Integration](#zynq-7000-hardware-integration)

# \* \[Quick Start: Simulation](#quick-start-simulation)

# \* \[Running against a real simulator](#running-against-a-real-simulator)

# \* \[Architecture](#architecture)

# \* \[A note on tool compatibility](#a-note-on-tool-compatibility)

# \* \[Verification plan](#verification-plan)

# 

# \## What's in here

# 

# ```text

# .

# ├── axi\_lite\_if.sv               interface + embedded SVA protocol checker

# ├── axi\_lite\_slave\_dut.sv        reference AXI4-Lite slave (interface port)

# ├── axi\_lite\_slave\_dut\_flat.sv   same DUT logic, flat ports (used for Vivado IP Packaging)

# ├── component.xml                Vivado IP definition file

# ├── Results/                     Hardware synthesis, layout, timing closure, and waveform screenshots

# ├── tb\_flat\_iverilog.sv          procedural fallback TB - verified passing in Vivado Xsim/Icarus

# ├── axi\_lite\_\*                   Class-based TB environment (driver, monitor, scoreboard, coverage)

# ├── tb\_top.sv                    sim top: clk/rst, test selection, watchdog

# ├── run\_regression.py            regression runner (directed suite + N random seeds)

# ├── docs/

# │   └── verification\_plan.md     test plan, coverage plan, sign-off checklist

# └── Makefile

# 

# ```

# 

# \## Zynq-7000 Hardware Integration

# 

# This IP has been fully packaged and integrated into a Vivado Block Design targeting the `xc7020clg484-1` (ZedBoard) architecture.

# 

# \*\*Why `axi\_lite\_slave\_dut\_flat.sv`?\*\*

# Vivado’s IP Packager can struggle to infer AXI interfaces from SystemVerilog `interface` constructs. The `\_flat` variant of the DUT breaks the ports out into standard AXI signals (`AWADDR`, `WVALID`, etc.), allowing Vivado to perfectly auto-infer the AXI4-Lite interface, clock, and active-low reset dependencies.

# 

# \*\*Implementation Details:\*\*

# 

# 1\. \*\*IP Packaging:\*\* The flat RTL is packaged via Vivado into a custom User Repository, generating the `component.xml`.

# 2\. \*\*Block Design (PS-PL Integration):\*\* The IP is instantiated alongside the Zynq7 Processing System and wired via an AXI Interconnect using Connection Automation.

# 3\. \*\*Memory Mapping:\*\* The ARM processor accesses the custom slave registers via a 1GB address space allocation (Base Address: `0x4000\_0000`).

# 4\. \*\*Timing \& Bitstream:\*\* The design successfully passes place-and-route with positive timing slack (WNS > 2.9 ns) and generates a complete bitstream (`.xsa` hardware handoff ready for Vitis / QEMU emulation).

# 

# \*See the `Results/` directory for additional block diagrams, implemented device slices, power reports, and timing summaries.\*

# 

# \## Quick Start: Simulation

# 

# You can verify the core logic immediately without a heavy IDE or simulator license.

# 

# \*\*Via Vivado Xsim:\*\*

# Set `tb\_flat\_iverilog.sv` as the top module in your Simulation Sources and run a Behavioral Simulation. This will output waveforms confirming exact handshake timings, address decoding, and internal register state changes upon valid write transactions.

# 

# \*\*Via Icarus Verilog:\*\*

# If you have `iverilog` on your PATH (e.g., `apt install iverilog`), run:

# 

# ```bash

# make iverilog\_flat

# 

# ```

# 

# Expected output:

# 

# ```text

# =====================================================================

# &#x20;TB\_FLAT\_IVERILOG RESULT: PASS=54 FAIL=0

# =====================================================================

# &#x20;RESULT: ALL CHECKS PASSED

# 

# ```

# 

# This tests basic write/read, byte-strobe read-modify-write, unaligned/out-of-range SLVERR on both channels, read-side-effect counters, back-to-back beats, and reset recovery.

# 

# \## Running against a real simulator

# 

# The full verification deliverable (interfaces, clocking blocks, constrained-random classes, concurrent assertions) is written against full IEEE 1800-2017 SystemVerilog. Run this via:

# 

# ```bash

# make vcs    TEST=smoke\_test

# make vcs    TEST=random\_test SEED=42 NUM\_TXNS=500

# make questa TEST=error\_response\_test

# make xrun   TEST=back\_to\_back\_test

# 

# ```

# 

# \*Note: Test selection is a runtime plusarg (`+TESTNAME=<name>`), not a recompile.\*

# 

# \## Architecture

# 

# ```text

# generator (test case)

# &#x20;  |  builds txn\_t items

# &#x20;  v

# env.submit() -> drv\_mbx -> DRIVER -----> wr\_done\_mbx --\\

# &#x20;                            |                          |--> broadcast --> scoreboard

# &#x20;                            | (wiggles pins on          |                (golden model)

# &#x20;                            |  axi\_lite\_if)              \\-> broadcast --> coverage

# &#x20;                            v

# &#x20;                       DUT (axi\_lite\_slave\_dut)

# &#x20;                            |

# &#x20;                            v (more pin wiggles)

# &#x20;                       MONITOR (fully passive) --> mon\_wr/rd\_mbx --> scoreboard

# &#x20;                                                                    (cross-checks

# &#x20;                                                                     driver vs.

# &#x20;                                                                     monitor counts)

# 

# ```

# 

# \* \*\*Independent Monitor/Driver:\*\* The monitor reconstructs transactions purely from pin activity. The scoreboard cross-checks driver-observed vs. monitor-observed counts to prevent a buggy driver from masking a DUT bug.

# \* \*\*Concurrent Channel Driving:\*\* AW and W are driven from two forked processes with independent randomized delays, strictly testing the slave's ability to handle the AXI4-Lite allowance for address and data arriving in any order.

# \* \*\*Interface-Owned Protocol Checks:\*\* `axi\_lite\_if` owns the clocking blocks and protocol assertions. Every test gets race-free sampling and SVA protocol checking for free.

# 

# \## A note on tool compatibility

# 

# The class-based environment requires a full IEEE 1800-2017 SV simulator (VCS, Xcelium, Questa). Icarus Verilog does not support class randomization, clocking blocks, or concurrent assertions.

# 

# The `\_flat` fallback TB (`sim/tb\_flat\_iverilog.sv`) exists to prove the DUT logic functions correctly in open-source simulators. During development, this version successfully caught a classic post-clock-edge sampling race that deadlocked the read channel, emphasizing the necessity of clocking blocks in the primary testbench.

# 

# \## Verification plan

# 

# The full test plan, functional coverage plan (transaction-level and cycle-level crosses), and sign-off checklists are available in `docs/verification\_plan.md`. This details explicit scope limitations (e.g., single outstanding transaction per channel) to ensure transparent verification bounds.

# 

# ```

# 

# ``````markdown

# \# AXI4-Lite Custom IP \& Verification Environment

# 

# A complete, self-contained AMBA AXI4-Lite slave IP, featuring full hardware integration for Xilinx Zynq-7000 SoCs and a class-based (UVM-flavoured but dependency-free) SystemVerilog verification environment. 

# 

# This repository covers the complete RTL-to-Bitstream pipeline: from interface-based and constrained-random simulation to physical IP packaging, Block Design integration with an ARM Cortex-A9 Processing System, and timing-closed bitstream generation.

# 

# \## Contents

# 

# \* \[What's in here](#whats-in-here)

# \* \[Zynq-7000 Hardware Integration](#zynq-7000-hardware-integration)

# \* \[Quick Start: Simulation](#quick-start-simulation)

# \* \[Running against a real simulator](#running-against-a-real-simulator)

# \* \[Architecture](#architecture)

# \* \[A note on tool compatibility](#a-note-on-tool-compatibility)

# \* \[Verification plan](#verification-plan)

# 

# \## What's in here

# 

# ```text

# .

# ├── axi\_lite\_if.sv               interface + embedded SVA protocol checker

# ├── axi\_lite\_slave\_dut.sv        reference AXI4-Lite slave (interface port)

# ├── axi\_lite\_slave\_dut\_flat.sv   same DUT logic, flat ports (used for Vivado IP Packaging)

# ├── component.xml                Vivado IP definition file

# ├── Results/                     Hardware synthesis, layout, timing closure, and waveform screenshots

# ├── tb\_flat\_iverilog.sv          procedural fallback TB - verified passing in Vivado Xsim/Icarus

# ├── axi\_lite\_\*                   Class-based TB environment (driver, monitor, scoreboard, coverage)

# ├── tb\_top.sv                    sim top: clk/rst, test selection, watchdog

# ├── run\_regression.py            regression runner (directed suite + N random seeds)

# ├── docs/

# │   └── verification\_plan.md     test plan, coverage plan, sign-off checklist

# └── Makefile

# 

# ```

# 

# \## Zynq-7000 Hardware Integration

# 

# This IP has been fully packaged and integrated into a Vivado Block Design targeting the `xc7020clg484-1` (ZedBoard) architecture.

# 

# \*\*Why `axi\_lite\_slave\_dut\_flat.sv`?\*\*

# Vivado’s IP Packager can struggle to infer AXI interfaces from SystemVerilog `interface` constructs. The `\_flat` variant of the DUT breaks the ports out into standard AXI signals (`AWADDR`, `WVALID`, etc.), allowing Vivado to perfectly auto-infer the AXI4-Lite interface, clock, and active-low reset dependencies.

# 

# \*\*Implementation Details:\*\*

# 

# 1\. \*\*IP Packaging:\*\* The flat RTL is packaged via Vivado into a custom User Repository, generating the `component.xml`.

# 2\. \*\*Block Design (PS-PL Integration):\*\* The IP is instantiated alongside the Zynq7 Processing System and wired via an AXI Interconnect using Connection Automation.

# 3\. \*\*Memory Mapping:\*\* The ARM processor accesses the custom slave registers via a 1GB address space allocation (Base Address: `0x4000\_0000`).

# 4\. \*\*Timing \& Bitstream:\*\* The design successfully passes place-and-route with positive timing slack (WNS > 2.9 ns) and generates a complete bitstream (`.xsa` hardware handoff ready for Vitis / QEMU emulation).

# 

# \*See the `Results/` directory for additional block diagrams, implemented device slices, power reports, and timing summaries.\*

# 

# \## Quick Start: Simulation

# 

# You can verify the core logic immediately without a heavy IDE or simulator license.

# 

# \*\*Via Vivado Xsim:\*\*

# Set `tb\_flat\_iverilog.sv` as the top module in your Simulation Sources and run a Behavioral Simulation. This will output waveforms confirming exact handshake timings, address decoding, and internal register state changes upon valid write transactions.

# 

# \*\*Via Icarus Verilog:\*\*

# If you have `iverilog` on your PATH (e.g., `apt install iverilog`), run:

# 

# ```bash

# make iverilog\_flat

# 

# ```

# 

# Expected output:

# 

# ```text

# =====================================================================

# &#x20;TB\_FLAT\_IVERILOG RESULT: PASS=54 FAIL=0

# =====================================================================

# &#x20;RESULT: ALL CHECKS PASSED

# 

# ```

# 

# This tests basic write/read, byte-strobe read-modify-write, unaligned/out-of-range SLVERR on both channels, read-side-effect counters, back-to-back beats, and reset recovery.

# 

# \## Running against a real simulator

# 

# The full verification deliverable (interfaces, clocking blocks, constrained-random classes, concurrent assertions) is written against full IEEE 1800-2017 SystemVerilog. Run this via:

# 

# ```bash

# make vcs    TEST=smoke\_test

# make vcs    TEST=random\_test SEED=42 NUM\_TXNS=500

# make questa TEST=error\_response\_test

# make xrun   TEST=back\_to\_back\_test

# 

# ```

# 

# \*Note: Test selection is a runtime plusarg (`+TESTNAME=<name>`), not a recompile.\*

# 

# \## Architecture

# 

# ```text

# generator (test case)

# &#x20;  |  builds txn\_t items

# &#x20;  v

# env.submit() -> drv\_mbx -> DRIVER -----> wr\_done\_mbx --\\

# &#x20;                            |                          |--> broadcast --> scoreboard

# &#x20;                            | (wiggles pins on          |                (golden model)

# &#x20;                            |  axi\_lite\_if)              \\-> broadcast --> coverage

# &#x20;                            v

# &#x20;                       DUT (axi\_lite\_slave\_dut)

# &#x20;                            |

# &#x20;                            v (more pin wiggles)

# &#x20;                       MONITOR (fully passive) --> mon\_wr/rd\_mbx --> scoreboard

# &#x20;                                                                    (cross-checks

# &#x20;                                                                     driver vs.

# &#x20;                                                                     monitor counts)

# 

# ```

# 

# \* \*\*Independent Monitor/Driver:\*\* The monitor reconstructs transactions purely from pin activity. The scoreboard cross-checks driver-observed vs. monitor-observed counts to prevent a buggy driver from masking a DUT bug.

# \* \*\*Concurrent Channel Driving:\*\* AW and W are driven from two forked processes with independent randomized delays, strictly testing the slave's ability to handle the AXI4-Lite allowance for address and data arriving in any order.

# \* \*\*Interface-Owned Protocol Checks:\*\* `axi\_lite\_if` owns the clocking blocks and protocol assertions. Every test gets race-free sampling and SVA protocol checking for free.

# 

# \## A note on tool compatibility

# 

# The class-based environment requires a full IEEE 1800-2017 SV simulator (VCS, Xcelium, Questa). Icarus Verilog does not support class randomization, clocking blocks, or concurrent assertions.

# 

# The `\_flat` fallback TB (`sim/tb\_flat\_iverilog.sv`) exists to prove the DUT logic functions correctly in open-source simulators. During development, this version successfully caught a classic post-clock-edge sampling race that deadlocked the read channel, emphasizing the necessity of clocking blocks in the primary testbench.

# 

# \## Verification plan

# 

# The full test plan, functional coverage plan (transaction-level and cycle-level crosses), and sign-off checklists are available in `docs/verification\_plan.md`. This details explicit scope limitations (e.g., single outstanding transaction per channel) to ensure transparent verification bounds.

# 

# ```

# 

# ```

