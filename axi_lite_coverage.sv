`ifndef AXI_LITE_COVERAGE_SV
`define AXI_LITE_COVERAGE_SV

// Functional coverage, split into two covergroups because the two things
// worth measuring here operate on genuinely different timescales.
//
// cg_txn cares about *what* happened - which register, which response code,
// which byte lanes - and that's naturally a per-completed-transaction thing.
//
// cg_handshake cares about *how* it happened cycle by cycle - did the
// transfer fire with zero wait states, did the master or slave stall, did
// two channels fire in the same cycle - and none of that is visible if you
// only look at finished transactions, because a transaction that took five
// cycles to complete and one that fired instantly look identical by the
// time they're a txn_t object. So this one samples straight off the
// interface on every clock instead.
class axi_lite_coverage #(int ADDR_WIDTH = 32, int DATA_WIDTH = 32, int NUM_REGS = 16);

    typedef axi_lite_txn#(ADDR_WIDTH, DATA_WIDTH) txn_t;
    localparam int REG_ABITS  = $clog2(NUM_REGS);
    localparam int BYTE_ABITS = $clog2(DATA_WIDTH/8);

    virtual axi_lite_if#(ADDR_WIDTH, DATA_WIDTH).MONITOR vif;
    mailbox #(txn_t) wr_done_mbx;
    mailbox #(txn_t) rd_done_mbx;

    covergroup cg_txn with function sample(txn_t t);
        option.per_instance = 1;
        option.comment = "which registers get hit, with which response codes and strobe patterns";

        cp_dir: coverpoint t.dir;

        // only meaningful for a well-formed (aligned, in-range) address -
        // trying to bin an out-of-range address into "which register" would
        // just be noise, hence the iff guard
        cp_reg_idx: coverpoint (t.addr[BYTE_ABITS+REG_ABITS-1:BYTE_ABITS])
            iff (t.addr[ADDR_WIDTH-1:BYTE_ABITS+REG_ABITS] == '0 && t.addr[BYTE_ABITS-1:0] == '0) {
            bins reg_bin[] = {[0:NUM_REGS-1]};
        }

        cp_resp: coverpoint t.resp {
            bins okay   = {RESP_OKAY};
            bins slverr = {RESP_SLVERR};
            bins others = default;   // catches EXOKAY/DECERR if this DUT ever grows to emit them
        }

        cp_strb: coverpoint t.strb iff (t.dir == AXI_WRITE) {
            bins full_word     = {'1};
            bins single_byte[] = {8'b0001, 8'b0010, 8'b0100, 8'b1000};
            bins other_strobe  = default;  // any multi-byte, non-full pattern
        }

        cp_addr_align: coverpoint (t.addr[BYTE_ABITS-1:0] == 0) {
            bins aligned   = {1};
            bins unaligned = {0};
        }

        cp_addr_range: coverpoint (t.addr[ADDR_WIDTH-1:BYTE_ABITS+REG_ABITS] == 0) {
            bins in_range  = {1};
            bins out_range = {0};
        }

        // makes sure every response code shows up on both directions, not
        // just "we saw a SLVERR somewhere" without knowing if it was ever
        // on a read
        cx_dir_resp: cross cp_dir, cp_resp;

        // every register touched both ways
        cx_reg_dir: cross cp_reg_idx, cp_dir;

        // the actual thing we care about for the error path: did we see a
        // SLVERR for each of the four legality combinations (aligned/
        // unaligned crossed with in-range/out-of-range), not just "we saw
        // some SLVERRs" - out_range+unaligned is a corner a lot of test
        // plans forget to call out explicitly and it's exactly the kind of
        // combination cross coverage is good at catching a gap in
        cx_align_range_resp: cross cp_addr_align, cp_addr_range, cp_resp;
    endgroup

    // Cycle-accurate handshake coverage, sampled directly off the clocking
    // block every clock edge - this is what tells us whether random_test's
    // delay randomization is actually doing its job (hitting both
    // zero-wait and stalled cases on every channel) rather than just
    // hoping it does.
    covergroup cg_handshake @(vif.mon_cb);
        option.per_instance = 1;
        option.comment = "cycle-by-cycle handshake timing - stalls, zero-wait fires, concurrent channel activity";

        cp_aw_wait: coverpoint (vif.mon_cb.AWVALID && !vif.mon_cb.AWREADY) {
            bins fire_zero_wait = {0} iff (vif.mon_cb.AWVALID && vif.mon_cb.AWREADY);
            bins stalled        = {1};
        }
        cp_w_wait: coverpoint (vif.mon_cb.WVALID && !vif.mon_cb.WREADY) {
            bins fire_zero_wait = {0} iff (vif.mon_cb.WVALID && vif.mon_cb.WREADY);
            bins stalled        = {1};
        }
        cp_ar_wait: coverpoint (vif.mon_cb.ARVALID && !vif.mon_cb.ARREADY) {
            bins fire_zero_wait = {0} iff (vif.mon_cb.ARVALID && vif.mon_cb.ARREADY);
            bins stalled        = {1};
        }
        cp_r_wait: coverpoint (vif.mon_cb.RVALID && !vif.mon_cb.RREADY) {
            bins fire_zero_wait = {0} iff (vif.mon_cb.RVALID && vif.mon_cb.RREADY);
            bins stalled        = {1};
        }

        // did we ever see an AW handshake fire on a cycle where the W
        // handshake did NOT also fire - i.e. did we actually exercise
        // "address arrived, data is still pending" rather than always
        // getting lucky with both landing together
        cp_aw_before_w: coverpoint (vif.mon_cb.AWVALID && vif.mon_cb.AWREADY &&
                                     !(vif.mon_cb.WVALID && vif.mon_cb.WREADY)) {
            bins aw_leads = {1};
            bins other    = {0};
        }

        // the case most likely to expose a slave that only half-heartedly
        // arbitrates between its read and write paths: an AW fire and an
        // AR fire landing on literally the same clock edge
        cp_simultaneous_wr_rd: coverpoint ((vif.mon_cb.AWVALID && vif.mon_cb.AWREADY) &&
                                            (vif.mon_cb.ARVALID && vif.mon_cb.ARREADY)) {
            bins both_channels_active = {1};
            bins not_both             = {0};
        }
    endgroup

    function new(virtual axi_lite_if#(ADDR_WIDTH, DATA_WIDTH).MONITOR vif,
                 mailbox #(txn_t) wr_done_mbx, mailbox #(txn_t) rd_done_mbx);
        this.vif = vif;
        this.wr_done_mbx = wr_done_mbx;
        this.rd_done_mbx = rd_done_mbx;
        cg_txn = new();
        cg_handshake = new();
    endfunction

    task run();
        fork
            forever begin
                txn_t t;
                wr_done_mbx.get(t);
                cg_txn.sample(t);
            end
            forever begin
                txn_t t;
                rd_done_mbx.get(t);
                cg_txn.sample(t);
            end
        join_none
        // cg_handshake is @-triggered off the clocking block itself, so
        // there's no explicit sample() call needed for it - it's already
        // ticking away in the background from the moment this object was
        // constructed.
    endtask

    function void report();
        $display("=====================================================================");
        $display(" FUNCTIONAL COVERAGE SUMMARY");
        $display("  transaction-level coverage : %0.2f %%", cg_txn.get_coverage());
        $display("  handshake-timing coverage  : %0.2f %%", cg_handshake.get_coverage());
        $display("=====================================================================");
    endfunction

endclass

`endif
