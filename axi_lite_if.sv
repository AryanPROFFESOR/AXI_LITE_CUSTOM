`ifndef AXI_LITE_IF_SV
`define AXI_LITE_IF_SV

// AXI4-Lite interface.
//
// This bundles up the five AXI-Lite channels (AW, W, B, AR, R) plus a couple
// of modports and a set of protocol checks bolted on as concurrent assertions.
// If you've worked with a real AXI bus before none of this will surprise you;
// if you haven't, the short version is: every channel is a VALID/READY
// handshake, a transfer happens on the clock edge where both are high, and
// the four rules that matter most are (1) once you raise VALID you can't drop
// it again until READY shows up, (2) you can't change what you're presenting
// on the bus while you're waiting on READY, (3) READY is allowed to depend on
// VALID but VALID is NOT allowed to wait on READY, and (4) nothing on the bus
// should ever be X or Z outside of reset. The assertions below check 1, 2 and
// 4 directly; rule 3 is a design-style rule that's hard to check purely from
// the interface (you'd need visibility into the driving logic), so we don't
// try to assert it here - it's called out in the verification plan instead.
//
// Why a clocking block? Because without one, any testbench code that reads a
// signal right after @(posedge ACLK) is racing the DUT's own always_ff
// updates for that exact same edge - depending on simulator event ordering
// you can end up reading the value from *before* the edge or *after* it, and
// that ambiguity is exactly the kind of bug that only shows up once in a
// while and eats a whole afternoon. Clocking blocks pin down the sampling
// skew so the testbench always sees a stable, race-free value. Learned this
// one the hard way on an earlier project, hence the paranoia.
interface axi_lite_if #(
    parameter int ADDR_WIDTH = 32,
    parameter int DATA_WIDTH = 32
) (
    input logic ACLK,
    input logic ARESETn
);

    localparam int STRB_WIDTH = DATA_WIDTH/8;

    // write address channel
    logic [ADDR_WIDTH-1:0] AWADDR;
    logic [2:0]            AWPROT;
    logic                  AWVALID;
    logic                  AWREADY;

    // write data channel
    logic [DATA_WIDTH-1:0] WDATA;
    logic [STRB_WIDTH-1:0] WSTRB;
    logic                  WVALID;
    logic                  WREADY;

    // write response channel
    logic [1:0]            BRESP;
    logic                  BVALID;
    logic                  BREADY;

    // read address channel
    logic [ADDR_WIDTH-1:0] ARADDR;
    logic [2:0]            ARPROT;
    logic                  ARVALID;
    logic                  ARREADY;

    // read data channel
    logic [DATA_WIDTH-1:0] RDATA;
    logic [1:0]            RRESP;
    logic                  RVALID;
    logic                  RREADY;

    // Master-side clocking block. #1step on inputs, #2ns skew on outputs -
    // the 2ns is arbitrary but comfortably inside a typical 10ns-period sim
    // clock and keeps waveform viewers from showing outputs changing right
    // on top of the clock edge, which is annoying to eyeball when debugging.
    // Tune it down if you're running much faster clocks.
    clocking mst_cb @(posedge ACLK);
        default input #1step output #2ns;
        output AWADDR, AWPROT, AWVALID;
        input  AWREADY;
        output WDATA, WSTRB, WVALID;
        input  WREADY;
        input  BRESP, BVALID;
        output BREADY;
        output ARADDR, ARPROT, ARVALID;
        input  ARREADY;
        input  RDATA, RRESP, RVALID;
        output RREADY;
    endclocking

    // Monitor is read-only, so no output skew needed - just sample
    // everything with the usual #1step.
    clocking mon_cb @(posedge ACLK);
        default input #1step;
        input AWADDR, AWPROT, AWVALID, AWREADY;
        input WDATA, WSTRB, WVALID, WREADY;
        input BRESP, BVALID, BREADY;
        input ARADDR, ARPROT, ARVALID, ARREADY;
        input RDATA, RRESP, RVALID, RREADY;
    endclocking

    modport MASTER (clocking mst_cb, input ACLK, ARESETn);
    modport MONITOR(clocking mon_cb, input ACLK, ARESETn);

    // Plain (non-clocking) modport for wiring the DUT itself. The DUT is
    // combinational/registered RTL, not a testbench process, so it doesn't
    // need or want clocking-block skew - it just drives/samples the raw
    // wires like any other synthesizable module would.
    modport SLAVE_DUT (
        input  AWADDR, AWPROT, AWVALID, output AWREADY,
        input  WDATA, WSTRB, WVALID,    output WREADY,
        output BRESP, BVALID,           input  BREADY,
        input  ARADDR, ARPROT, ARVALID, output ARREADY,
        output RDATA, RRESP, RVALID,    input  RREADY,
        input  ACLK, ARESETn
    );

    // --------------------------------------------------------------------
    // Protocol checkers.
    //
    // These are here rather than in the testbench because they're properties
    // of the *bus*, not of any one test - they should hold true no matter
    // what's driving the interface, so binding them into the interface means
    // every single test gets them for free without anybody having to
    // remember to instantiate a checker module. If you want to reuse this
    // interface somewhere that doesn't want the overhead (e.g. a synthesis
    // netlist that happens to instantiate the interface for some reason,
    // which shouldn't happen but just in case), compile with
    // +define+NO_AXI_LITE_ASSERT and this whole block disappears.
    //
    // A note for whoever debugs one of these firing: the assertion name in
    // the failure message tells you which rule broke and the $error text
    // tells you which signal - that should be enough to go straight to a
    // waveform without having to reread this file.
    // --------------------------------------------------------------------
`ifndef NO_AXI_LITE_ASSERT
    default disable iff (!ARESETn);

    // Rule: once a channel raises VALID, it must stay high until the
    // matching READY arrives. You are not allowed to get cold feet and
    // withdraw a request.
    property p_valid_stable_until_ready(valid, ready);
        @(posedge ACLK) (valid && !ready) |=> valid;
    endproperty

    a_awvalid_stable: assert property (p_valid_stable_until_ready(AWVALID, AWREADY))
        else $error("[AXI_LITE_PROTO] AWVALID dropped before AWREADY arrived - master gave up mid-handshake");
    a_wvalid_stable:  assert property (p_valid_stable_until_ready(WVALID, WREADY))
        else $error("[AXI_LITE_PROTO] WVALID dropped before WREADY arrived - master gave up mid-handshake");
    a_bvalid_stable:  assert property (p_valid_stable_until_ready(BVALID, BREADY))
        else $error("[AXI_LITE_PROTO] BVALID dropped before BREADY arrived - slave withdrew a response");
    a_arvalid_stable: assert property (p_valid_stable_until_ready(ARVALID, ARREADY))
        else $error("[AXI_LITE_PROTO] ARVALID dropped before ARREADY arrived - master gave up mid-handshake");
    a_rvalid_stable:  assert property (p_valid_stable_until_ready(RVALID, RREADY))
        else $error("[AXI_LITE_PROTO] RVALID dropped before RREADY arrived - slave withdrew read data");

    // Rule: whatever address/data/control you're presenting alongside a
    // pending VALID has to hold still. The receiver is allowed to sample it
    // any time it likes before READY fires, so if it changes underneath
    // them that's a real bug, not just sloppy but actually broken.
    property p_payload_stable(valid, ready, payload);
        @(posedge ACLK) (valid && !ready) |=> $stable(payload);
    endproperty

    a_awaddr_stable: assert property (p_payload_stable(AWVALID, AWREADY, AWADDR))
        else $error("[AXI_LITE_PROTO] AWADDR moved while AWVALID was pending and AWREADY was low");
    a_awprot_stable: assert property (p_payload_stable(AWVALID, AWREADY, AWPROT))
        else $error("[AXI_LITE_PROTO] AWPROT moved while AWVALID was pending and AWREADY was low");
    a_wdata_stable:  assert property (p_payload_stable(WVALID, WREADY, WDATA))
        else $error("[AXI_LITE_PROTO] WDATA moved while WVALID was pending and WREADY was low");
    a_wstrb_stable:  assert property (p_payload_stable(WVALID, WREADY, WSTRB))
        else $error("[AXI_LITE_PROTO] WSTRB moved while WVALID was pending and WREADY was low");
    a_araddr_stable: assert property (p_payload_stable(ARVALID, ARREADY, ARADDR))
        else $error("[AXI_LITE_PROTO] ARADDR moved while ARVALID was pending and ARREADY was low");
    a_rdata_stable:  assert property (p_payload_stable(RVALID, RREADY, RDATA))
        else $error("[AXI_LITE_PROTO] RDATA moved while RVALID was pending and RREADY was low");
    a_rresp_stable:  assert property (p_payload_stable(RVALID, RREADY, RRESP))
        else $error("[AXI_LITE_PROTO] RRESP moved while RVALID was pending and RREADY was low");
    a_bresp_stable:  assert property (p_payload_stable(BVALID, BREADY, BRESP))
        else $error("[AXI_LITE_PROTO] BRESP moved while BVALID was pending and BREADY was low");

    // Rule: no X/Z on the VALID lines once we're out of reset. An unknown
    // VALID is almost always a sign of an uninitialized register somewhere,
    // and it's the kind of bug that likes to hide until somebody runs the
    // design at a slightly different seed or corner and it suddenly matters.
    a_no_x_awvalid: assert property (@(posedge ACLK) !$isunknown(AWVALID))
        else $error("[AXI_LITE_PROTO] AWVALID is X/Z outside of reset");
    a_no_x_wvalid:  assert property (@(posedge ACLK) !$isunknown(WVALID))
        else $error("[AXI_LITE_PROTO] WVALID is X/Z outside of reset");
    a_no_x_bvalid:  assert property (@(posedge ACLK) !$isunknown(BVALID))
        else $error("[AXI_LITE_PROTO] BVALID is X/Z outside of reset");
    a_no_x_arvalid: assert property (@(posedge ACLK) !$isunknown(ARVALID))
        else $error("[AXI_LITE_PROTO] ARVALID is X/Z outside of reset");
    a_no_x_rvalid:  assert property (@(posedge ACLK) !$isunknown(RVALID))
        else $error("[AXI_LITE_PROTO] RVALID is X/Z outside of reset");

    // Same idea but for the payload - only checked while the corresponding
    // VALID is actually asserted, since nobody cares what garbage sits on
    // AWADDR while AWVALID is low.
    a_no_x_awaddr: assert property (@(posedge ACLK) AWVALID |-> !$isunknown(AWADDR))
        else $error("[AXI_LITE_PROTO] AWADDR is X/Z while AWVALID is high");
    a_no_x_araddr: assert property (@(posedge ACLK) ARVALID |-> !$isunknown(ARADDR))
        else $error("[AXI_LITE_PROTO] ARADDR is X/Z while ARVALID is high");
    a_no_x_wdata:  assert property (@(posedge ACLK) WVALID  |-> !$isunknown(WDATA))
        else $error("[AXI_LITE_PROTO] WDATA is X/Z while WVALID is high");

    // Rule: nothing should be requesting a transfer while we're still in
    // reset. This is the classic "did somebody forget to gate their output
    // enable with reset" bug.
    a_reset_awvalid: assert property (disable iff (1'b0) @(posedge ACLK) !ARESETn |-> !AWVALID)
        else $error("[AXI_LITE_PROTO] AWVALID is high during reset");
    a_reset_wvalid:  assert property (disable iff (1'b0) @(posedge ACLK) !ARESETn |-> !WVALID)
        else $error("[AXI_LITE_PROTO] WVALID is high during reset");
    a_reset_arvalid: assert property (disable iff (1'b0) @(posedge ACLK) !ARESETn |-> !ARVALID)
        else $error("[AXI_LITE_PROTO] ARVALID is high during reset");

    // Not much to check on the response encoding itself since all four
    // 2-bit values are technically legal per the spec (OKAY/EXOKAY/SLVERR/
    // DECERR, though AXI-Lite slaves basically never use EXOKAY) - this is
    // really just here as a placeholder / a spot to extend if a specific
    // DUT's spec says "we never issue DECERR" or similar, in which case you
    // can tighten the `inside` set below to catch a regression.
    a_bresp_legal: assert property (@(posedge ACLK) BVALID |-> BRESP inside {2'b00,2'b01,2'b10,2'b11})
        else $error("[AXI_LITE_PROTO] BRESP encoding is outside the legal 2-bit response space (should be impossible)");
    a_rresp_legal: assert property (@(posedge ACLK) RVALID |-> RRESP inside {2'b00,2'b01,2'b10,2'b11})
        else $error("[AXI_LITE_PROTO] RRESP encoding is outside the legal 2-bit response space (should be impossible)");

`endif // NO_AXI_LITE_ASSERT

endinterface : axi_lite_if

`endif // AXI_LITE_IF_SV
