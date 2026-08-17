`ifndef AXI_LITE_MONITOR_SV
`define AXI_LITE_MONITOR_SV

// Passive bus watcher. Doesn't drive a single wire, only looks.
//
// The whole point of having this as a *separate* component from the driver
// (rather than just having the driver report what it thinks it sent) is
// that it gives us an independent second opinion. If the driver has a bug
// in its own bookkeeping - say it accidentally logs the wrong address for
// a transaction - a scoreboard that only trusts the driver's numbers would
// never catch that, because it's checking the driver's story against
// itself. By reconstructing transactions purely from what actually happened
// on the pins, the monitor can't inherit the driver's mistakes, and the
// env cross-checks driver-side vs monitor-side transaction counts at the
// end of every run specifically to catch that class of bug (see
// axi_lite_scoreboard.sv's report() function).
class axi_lite_monitor #(int ADDR_WIDTH = 32, int DATA_WIDTH = 32);

    typedef axi_lite_txn#(ADDR_WIDTH, DATA_WIDTH) txn_t;

    virtual axi_lite_if#(ADDR_WIDTH, DATA_WIDTH).MONITOR vif;
    mailbox #(txn_t) mon_wr_mbx;
    mailbox #(txn_t) mon_rd_mbx;
    int unsigned n_observed_wr = 0;
    int unsigned n_observed_rd = 0;

    function new(virtual axi_lite_if#(ADDR_WIDTH, DATA_WIDTH).MONITOR vif,
                 mailbox #(txn_t) mon_wr_mbx, mailbox #(txn_t) mon_rd_mbx);
        this.vif = vif;
        this.mon_wr_mbx = mon_wr_mbx;
        this.mon_rd_mbx = mon_rd_mbx;
    endfunction

    task run();
        fork
            watch_write();
            watch_read();
        join_none
    endtask

    // AW beats and W beats can land on completely different cycles (that's
    // the whole point of the decoupled channels), so we can't just pair
    // "the AW we just saw" with "the W we just saw" - we queue each side up
    // separately and pop off the front of each queue whenever a B beat
    // tells us a write has actually completed. First-in-first-out is the
    // right model here because the DUT only supports a single outstanding
    // write at a time, so there's never more than one entry sitting in
    // either queue in practice - but writing it as a queue rather than a
    // single scalar means this monitor would keep working correctly even
    // against a slave that supported deeper pipelining, which felt like
    // the more honest way to write a "monitor" rather than baking in an
    // assumption about this one DUT's internals.
    task watch_write();
        bit [ADDR_WIDTH-1:0] aw_q[$];
        bit [DATA_WIDTH-1:0] wd_q[$];
        bit [DATA_WIDTH/8-1:0] ws_q[$];
        fork
            forever begin
                @(vif.mon_cb);
                if (vif.mon_cb.AWVALID && vif.mon_cb.AWREADY) aw_q.push_back(vif.mon_cb.AWADDR);
            end
            forever begin
                @(vif.mon_cb);
                if (vif.mon_cb.WVALID && vif.mon_cb.WREADY) begin
                    wd_q.push_back(vif.mon_cb.WDATA);
                    ws_q.push_back(vif.mon_cb.WSTRB);
                end
            end
            forever begin
                txn_t t;
                @(vif.mon_cb);
                if (vif.mon_cb.BVALID && vif.mon_cb.BREADY) begin
                    t = new();
                    t.dir  = AXI_WRITE;
                    t.id   = n_observed_wr;
                    // defensive: if somehow a B beat shows up with nothing
                    // queued (shouldn't happen on a spec-compliant DUT, but
                    // this is exactly the kind of thing a monitor should
                    // notice rather than silently index off the end of an
                    // empty queue and crash the whole sim), tag the address
                    // as unknown rather than faking a value
                    if (aw_q.size() > 0) t.addr = aw_q.pop_front(); else t.addr = 'x;
                    if (wd_q.size() > 0) begin t.data = wd_q.pop_front(); t.strb = ws_q.pop_front(); end
                    t.resp = axi_resp_e'(vif.mon_cb.BRESP);
                    t.t_complete = $time;
                    n_observed_wr++;
                    mon_wr_mbx.put(t);
                end
            end
        join
    endtask

    task watch_read();
        bit [ADDR_WIDTH-1:0] ar_q[$];
        fork
            forever begin
                @(vif.mon_cb);
                if (vif.mon_cb.ARVALID && vif.mon_cb.ARREADY) ar_q.push_back(vif.mon_cb.ARADDR);
            end
            forever begin
                txn_t t;
                @(vif.mon_cb);
                if (vif.mon_cb.RVALID && vif.mon_cb.RREADY) begin
                    t = new();
                    t.dir = AXI_READ;
                    t.id  = n_observed_rd;
                    if (ar_q.size() > 0) t.addr = ar_q.pop_front(); else t.addr = 'x;
                    t.data = vif.mon_cb.RDATA;
                    t.resp = axi_resp_e'(vif.mon_cb.RRESP);
                    t.t_complete = $time;
                    n_observed_rd++;
                    mon_rd_mbx.put(t);
                end
            end
        join
    endtask

endclass

`endif
