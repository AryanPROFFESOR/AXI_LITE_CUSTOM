`ifndef AXI_LITE_PKG_SV
`define AXI_LITE_PKG_SV

// Just a wrapper that pulls every class-based component into one package in
// the right dependency order (transaction before driver, driver before env,
// and so on - SystemVerilog needs each `include to come after the classes
// it depends on since there's no forward declaration for classes across
// files). Compiled once, imported with `import axi_lite_pkg::*;` from
// tb_top.sv.
//
// Kept as a package rather than binding these files loosely into $unit
// mostly for namespacing hygiene, but also because it's the natural
// on-ramp if this ever gets migrated into a real UVM environment later -
// the mapping is pretty mechanical: axi_lite_txn becomes a
// uvm_sequence_item, the driver/monitor become uvm_driver/uvm_monitor,
// the env becomes a uvm_env, and the test classes become uvm_test with
// the case-statement selection in tb_top.sv replaced by the UVM factory
// and +UVM_TESTNAME. None of that's needed for a DUT this size, but it's
// worth knowing the door's open if the project grows.
package axi_lite_pkg;

    `include "axi_lite_transaction.sv"
    `include "axi_lite_driver.sv"
    `include "axi_lite_monitor.sv"
    `include "axi_lite_scoreboard.sv"
    `include "axi_lite_coverage.sv"
    `include "axi_lite_env.sv"
    `include "axi_lite_tests.sv"

endpackage : axi_lite_pkg

`endif
