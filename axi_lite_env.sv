`ifndef AXI_LITE_ENV_SV
`define AXI_LITE_ENV_SV

// Glue class. Owns the mailboxes, builds the driver/monitor/scoreboard/
// coverage objects, and wires them together.
//
// The one bit of this that isn't completely obvious: the driver only
// produces ONE stream of "this write/read just completed" events, but both
// the scoreboard and the coverage collector need to see every single one of
// them. A mailbox is a single-consumer queue - whichever of the two calls
// .get() first steals the item, and the other one silently never sees it.
// First time I wired this up without thinking about it, the coverage
// numbers looked suspiciously low and it took a bit to realize the
// scoreboard and coverage collector were racing each other for the same
// mailbox and roughly splitting the transactions between them. The fix is
// the little broadcast_wr/broadcast_rd tasks below: the driver only ever
// talks to wr_done_mbx/rd_done_mbx, and this class fans each item out as
// two independent clones, one for the scoreboard's mailbox and one for
// coverage's. Not the most elegant pattern in the world but it's obvious
// what it's doing when you read it, which counts for a lot at 2am when a
// regression is red and you're trying to figure out why.
class axi_lite_env #(int ADDR_WIDTH = 32, int DATA_WIDTH = 32, int NUM_REGS = 16);

    typedef axi_lite_txn#(ADDR_WIDTH, DATA_WIDTH) txn_t;

    virtual axi_lite_if#(ADDR_WIDTH, DATA_WIDTH).MASTER  m_vif;
    virtual axi_lite_if#(ADDR_WIDTH, DATA_WIDTH).MONITOR mon_vif;

    mailbox #(txn_t) drv_mbx     = new();
    mailbox #(txn_t) wr_done_mbx = new();  // driver -> broadcaster
    mailbox #(txn_t) rd_done_mbx = new();
    mailbox #(txn_t) sb_wr_mbx   = new();  // broadcaster -> scoreboard
    mailbox #(txn_t) sb_rd_mbx   = new();
    mailbox #(txn_t) cov_wr_mbx  = new();  // broadcaster -> coverage
    mailbox #(txn_t) cov_rd_mbx  = new();
    mailbox #(txn_t) mon_wr_mbx  = new();  // monitor -> scoreboard directly, single consumer, no fan-out needed
    mailbox #(txn_t) mon_rd_mbx  = new();

    axi_lite_driver     #(ADDR_WIDTH, DATA_WIDTH)            driver;
    axi_lite_monitor     #(ADDR_WIDTH, DATA_WIDTH)            monitor;
    axi_lite_scoreboard  #(ADDR_WIDTH, DATA_WIDTH, NUM_REGS)  scoreboard;
    axi_lite_coverage    #(ADDR_WIDTH, DATA_WIDTH, NUM_REGS)  coverage;

    function new(virtual axi_lite_if#(ADDR_WIDTH, DATA_WIDTH).MASTER m_vif,
                 virtual axi_lite_if#(ADDR_WIDTH, DATA_WIDTH).MONITOR mon_vif);
        this.m_vif   = m_vif;
        this.mon_vif = mon_vif;
        driver     = new(m_vif, drv_mbx, wr_done_mbx, rd_done_mbx);
        monitor    = new(mon_vif, mon_wr_mbx, mon_rd_mbx);
        scoreboard = new(sb_wr_mbx, sb_rd_mbx, mon_wr_mbx, mon_rd_mbx);
        coverage   = new(mon_vif, cov_wr_mbx, cov_rd_mbx);
    endfunction

    task broadcast_wr();
        txn_t t;
        forever begin
            wr_done_mbx.get(t);
            sb_wr_mbx.put(t.clone());
            cov_wr_mbx.put(t.clone());
        end
    endtask

    task broadcast_rd();
        txn_t t;
        forever begin
            rd_done_mbx.get(t);
            sb_rd_mbx.put(t.clone());
            cov_rd_mbx.put(t.clone());
        end
    endtask

    task run();
        driver.reset_signals();
        fork
            driver.run();
            monitor.run();
            scoreboard.run();
            coverage.run();
            broadcast_wr();
            broadcast_rd();
        join_none
    endtask

    // The tests never touch drv_mbx directly - they go through here. Not
    // because there's any deep principle at stake, just keeps
    // axi_lite_tests.sv from needing to know the mailbox exists at all.
    task submit(txn_t t);
        drv_mbx.put(t);
    endtask

    function void report();
        scoreboard.report();
        coverage.report();
    endfunction

endclass

`endif
