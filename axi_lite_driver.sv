`ifndef AXI_LITE_DRIVER_SV
`define AXI_LITE_DRIVER_SV

// Turns transaction objects into actual pin wiggles on the bus.
//
// The write and read channels run as two separate forked processes rather
// than one process doing everything in sequence, because that's how a real
// AXI master behaves - the write and read paths are electrically
// independent, and a master that serializes them internally (finish the
// write completely, only then start the read) isn't exercising the DUT's
// ability to arbitrate between simultaneous read and write activity, which
// is one of the more interesting things to get wrong in a slave
// implementation. So: two queues, two loops, running concurrently.
class axi_lite_driver #(int ADDR_WIDTH = 32, int DATA_WIDTH = 32);

    typedef axi_lite_txn#(ADDR_WIDTH, DATA_WIDTH) txn_t;

    virtual axi_lite_if#(ADDR_WIDTH, DATA_WIDTH).MASTER vif;
    mailbox #(txn_t) drv_mbx;
    mailbox #(txn_t) wr_done_mbx;   // completed writes go here for the env to fan out
    mailbox #(txn_t) rd_done_mbx;   // completed reads go here for the env to fan out
    string name = "DRIVER";
    int unsigned n_driven = 0;      // how many items have fully completed - tests poll this

    function new(virtual axi_lite_if#(ADDR_WIDTH, DATA_WIDTH).MASTER vif,
                 mailbox #(txn_t) drv_mbx,
                 mailbox #(txn_t) wr_done_mbx,
                 mailbox #(txn_t) rd_done_mbx);
        this.vif = vif;
        this.drv_mbx = drv_mbx;
        this.wr_done_mbx = wr_done_mbx;
        this.rd_done_mbx = rd_done_mbx;
    endfunction

    // Called once at the start of simulation, before reset drops. Nothing
    // clever here, just make sure we're not driving X onto the bus while
    // the DUT is coming out of reset - the interface assertions will flag
    // exactly that if we get it wrong, which is a good sanity check that
    // this task actually ran.
    task reset_signals();
        vif.mst_cb.AWVALID <= 1'b0;
        vif.mst_cb.AWADDR  <= '0;
        vif.mst_cb.AWPROT  <= '0;
        vif.mst_cb.WVALID  <= 1'b0;
        vif.mst_cb.WDATA   <= '0;
        vif.mst_cb.WSTRB   <= '0;
        vif.mst_cb.BREADY  <= 1'b0;
        vif.mst_cb.ARVALID <= 1'b0;
        vif.mst_cb.ARADDR  <= '0;
        vif.mst_cb.ARPROT  <= '0;
        vif.mst_cb.RREADY  <= 1'b0;
    endtask

    // Splits incoming items by direction into two independent queues so the
    // write and read loops below never have to know or care about each
    // other's pace.
    mailbox #(txn_t) wr_q = new();
    mailbox #(txn_t) rd_q = new();

    task run();
        fork
            dispatch();
            drive_write_ch();
            drive_read_ch();
        join_none
    endtask

    task dispatch();
        txn_t t;
        forever begin
            drv_mbx.get(t);
            t.t_issue = $time;
            if (t.dir == AXI_WRITE) wr_q.put(t);
            else                    rd_q.put(t);
        end
    endtask

    task drive_write_ch();
        txn_t t;
        forever begin
            wr_q.get(t);
            // AW and W are fired off in their own fork so their randomized
            // delays are genuinely independent - this is what actually
            // gives us coverage of "address arrives first", "data arrives
            // first" and "both arrive together" without having to write
            // three separate directed tests for it.
            fork
                begin : aw_phase
                    repeat (t.aw_delay) @(vif.mst_cb);
                    vif.mst_cb.AWADDR  <= t.addr;
                    vif.mst_cb.AWPROT  <= t.prot;
                    vif.mst_cb.AWVALID <= 1'b1;
                    // do/while here (not while/do) is deliberate: we always
                    // want to check AWREADY on the very next clocking-block
                    // sample after raising AWVALID, not skip straight to
                    // "wait one more cycle" - that's exactly the kind of
                    // off-by-one that causes a deadlock on a zero-wait-state
                    // slave, see the notes in sim/tb_flat_iverilog.sv for a
                    // real example of this biting me
                    do @(vif.mst_cb); while (!vif.mst_cb.AWREADY);
                    vif.mst_cb.AWVALID <= 1'b0;
                end
                begin : w_phase
                    repeat (t.w_delay) @(vif.mst_cb);
                    vif.mst_cb.WDATA  <= t.data;
                    vif.mst_cb.WSTRB  <= t.strb;
                    vif.mst_cb.WVALID <= 1'b1;
                    do @(vif.mst_cb); while (!vif.mst_cb.WREADY);
                    vif.mst_cb.WVALID <= 1'b0;
                end
            join
            if (t.ready_stall_b) repeat (t.resp_ready_delay) @(vif.mst_cb);
            vif.mst_cb.BREADY <= 1'b1;
            do @(vif.mst_cb); while (!vif.mst_cb.BVALID);
            t.resp = axi_resp_e'(vif.mst_cb.BRESP);
            t.t_complete = $time;
            vif.mst_cb.BREADY <= 1'b0;
            n_driven++;
            wr_done_mbx.put(t);
        end
    endtask

    task drive_read_ch();
        txn_t t;
        forever begin
            rd_q.get(t);
            repeat (t.ar_delay) @(vif.mst_cb);
            vif.mst_cb.ARADDR  <= t.addr;
            vif.mst_cb.ARPROT  <= t.prot;
            vif.mst_cb.ARVALID <= 1'b1;
            do @(vif.mst_cb); while (!vif.mst_cb.ARREADY);
            vif.mst_cb.ARVALID <= 1'b0;
            if (t.ready_stall_r) repeat (t.resp_ready_delay) @(vif.mst_cb);
            vif.mst_cb.RREADY <= 1'b1;
            do @(vif.mst_cb); while (!vif.mst_cb.RVALID);
            t.data = vif.mst_cb.RDATA;
            t.resp = axi_resp_e'(vif.mst_cb.RRESP);
            t.t_complete = $time;
            vif.mst_cb.RREADY <= 1'b0;
            n_driven++;
            rd_done_mbx.put(t);
        end
    endtask

endclass

`endif
