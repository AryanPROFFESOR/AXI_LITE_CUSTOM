# Makefile for the AXI4-Lite verification environment.
#
# The class-based testbench under tb/ (interfaces, clocking blocks,
# constrained-random, concurrent SVA) is written against full IEEE
# 1800-2017 SystemVerilog and targets real commercial simulators - vcs,
# questa and xrun below all fully support what's used here. verilator_lint
# is exactly what it says: a lint pass over the RTL/interface only, not a
# full simulation run, since Verilator's constraint-solving support isn't
# there yet for this style of environment.
#
# iverilog_flat is the odd one out on purpose: it runs a flattened-port,
# class-free rewrite of the same DUT logic (see rtl/axi_lite_slave_dut_flat.sv
# and sim/tb_flat_iverilog.sv) so there's something you can actually run for
# free, right now, without a simulator license. It is not a substitute for
# the real thing - see the README for exactly what it does and doesn't
# prove.
#
# Everything writes its pass/fail result to sim/result_<test>.txt as a
# single word (PASS or FAIL), which is what scripts/run_regression.py reads
# back rather than trying to scrape simulator-specific log formatting.
#
# Quick start:
#   make iverilog_flat                       # works out of the box, no license needed
#   make vcs TEST=random_test SEED=7          # needs a VCS install + license
#   make regress SIM=vcs                      # full suite across a real simulator

TEST            ?= smoke_test
SEED            ?= 1
NUM_TXNS        ?= 200
WATCHDOG_CYCLES ?= 20000
TOP             ?= tb_top

RTL_SRCS = rtl/axi_lite_if.sv rtl/axi_lite_slave_dut.sv
TB_PKG   = tb/axi_lite_pkg.sv
TB_TOP   = tb/tb_top.sv
INCDIR   = tb

PLUSARGS = +TESTNAME=$(TEST) +SEED=$(SEED) +NUM_TXNS=$(NUM_TXNS) +WATCHDOG_CYCLES=$(WATCHDOG_CYCLES)

# make sure sim/ exists before anything tries to write a log or result file
# into it - keeps a fresh git clone from failing on the very first run
$(shell mkdir -p sim)

# -------------------------------------------------------------------
# Synopsys VCS
# -------------------------------------------------------------------
.PHONY: vcs
vcs:
	vcs -full64 -sverilog -timescale=1ns/1ps -debug_access+all \
	    +incdir+$(INCDIR) \
	    $(RTL_SRCS) $(TB_PKG) $(TB_TOP) \
	    -o sim/simv -l sim/compile_$(TEST).log
	./sim/simv $(PLUSARGS) +DUMP -l sim/run_$(TEST).log

# -------------------------------------------------------------------
# Cadence Xcelium
# -------------------------------------------------------------------
.PHONY: xrun
xrun:
	xrun -sv -timescale 1ns/1ps -access +rwc \
	    -incdir $(INCDIR) \
	    $(RTL_SRCS) $(TB_PKG) $(TB_TOP) \
	    $(PLUSARGS) +DUMP \
	    -l sim/run_$(TEST).log

# -------------------------------------------------------------------
# Siemens Questa / ModelSim
# -------------------------------------------------------------------
.PHONY: questa
questa:
	vlib work
	vlog -sv +incdir+$(INCDIR) -timescale=1ns/1ps $(RTL_SRCS) $(TB_PKG) $(TB_TOP)
	vsim -c -do "run -all; quit" $(TOP) $(PLUSARGS) +DUMP \
	    -l sim/run_$(TEST).log

# -------------------------------------------------------------------
# Verilator - lint only. Constraint/randomize support for this style of
# class-based env isn't there yet in Verilator as of writing, so this is
# useful for catching RTL/interface structural issues fast in CI without
# needing a commercial license, but it does NOT replace an actual run of
# the testbench.
# -------------------------------------------------------------------
.PHONY: verilator_lint
verilator_lint:
	verilator --lint-only -sv -Wall \
	    -DNO_AXI_LITE_ASSERT \
	    +incdir+$(INCDIR) \
	    rtl/axi_lite_if.sv rtl/axi_lite_slave_dut.sv

# -------------------------------------------------------------------
# Icarus Verilog - the flattened, class-free fallback path. See the big
# comment block up top and the README for what this does and doesn't
# cover.
# -------------------------------------------------------------------
.PHONY: iverilog_flat
iverilog_flat:
	iverilog -g2012 -o sim/tb_flat.vvp \
	    rtl/axi_lite_slave_dut_flat.sv sim/tb_flat_iverilog.sv
	vvp sim/tb_flat.vvp

# -------------------------------------------------------------------
# Full regression. SIM picks which simulator make-target the Python runner
# invokes for each test/seed combination - defaults to vcs since that's
# the primary target, but this whole flow is simulator-agnostic as long as
# whatever you point it at also honours the TEST/SEED/NUM_TXNS variables
# and writes the result file.
# -------------------------------------------------------------------
SIM ?= vcs
NUM_SEEDS ?= 10
.PHONY: regress
regress:
	python3 scripts/run_regression.py --sim $(SIM) --num-random-seeds $(NUM_SEEDS)

# -------------------------------------------------------------------
# Housekeeping
# -------------------------------------------------------------------
.PHONY: clean
clean:
	rm -rf sim/*.vvp sim/*.vcd sim/*.log sim/simv sim/simv.daidir sim/csrc \
	       work transcript vsim.wlf sim/result_*.txt sim/regression_report.txt

.PHONY: help
help:
	@echo "AXI4-Lite testbench - available targets:"
	@echo "  make iverilog_flat            run the free/local sanity smoke test (no license needed)"
	@echo "  make vcs      TEST=<name>     run one test on VCS"
	@echo "  make questa   TEST=<name>     run one test on Questa/ModelSim"
	@echo "  make xrun     TEST=<name>     run one test on Xcelium"
	@echo "  make verilator_lint           lint the RTL/interface with Verilator"
	@echo "  make regress  SIM=<sim>       run the full directed + random-seed regression"
	@echo "  make clean                    remove build/sim artifacts"
	@echo ""
	@echo "Variables: TEST SEED NUM_TXNS WATCHDOG_CYCLES SIM NUM_SEEDS"
	@echo "Test names: smoke_test directed_regs_test byte_strobe_test error_response_test"
	@echo "            back_to_back_test read_side_effect_test random_test reset_recovery_test"
