`ifndef AXI_LITE_SCOREBOARD_SV
`define AXI_LITE_SCOREBOARD_SV

// The scoreboard is where we actually decide pass/fail. Everything else in
// this testbench (driver, monitor, coverage) exists to feed this class good
// data or to double-check it isn't being fooled.
//
// Important design choice: the "golden model" here is written against the
// *specification* of what this register file is supposed to do, not copied
// from the DUT's RTL. If I'd written the scoreboard by literally mirroring
// the DUT's always_ff blocks, then any bug in the DUT would just get copied
// into the checker too and we'd never catch it - the classic "verifying the
// bug against itself" trap. So ref_mem[] and ref_read_count below are their
// own independent little model, kept deliberately simple and readable so
// it's easy to convince yourself by eye that it matches the spec in
// docs/verification_plan.md.
class axi_lite_scoreboard #(int ADDR_WIDTH = 32, int DATA_WIDTH = 32, int NUM_REGS = 16);

    typedef axi_lite_txn#(ADDR_WIDTH, DATA_WIDTH) txn_t;
    localparam int STRB_WIDTH = DATA_WIDTH/8;
    localparam int REG_ABITS  = $clog2(NUM_REGS);
    localparam int BYTE_ABITS = $clog2(STRB_WIDTH);

    mailbox #(txn_t) wr_done_mbx;
    mailbox #(txn_t) rd_done_mbx;
    mailbox #(txn_t) mon_wr_mbx;
    mailbox #(txn_t) mon_rd_mbx;

    bit [DATA_WIDTH-1:0] ref_mem [NUM_REGS];
    int unsigned          ref_read_count = 0;

    // per-register hit counters, purely for the human reading the log at
    // the end of a run - not used for pass/fail, but "reg 7 was never
    // written in this run" is a much more useful thing to notice from a
    // one-line summary than from scrolling back through a wall of
    // transaction dumps
    int unsigned wr_hits [NUM_REGS];
    int unsigned rd_hits [NUM_REGS];

    int unsigned n_checked_wr = 0, n_checked_rd = 0;
    int unsigned n_pass = 0, n_fail = 0;

    function new(mailbox #(txn_t) wr_done_mbx, mailbox #(txn_t) rd_done_mbx,
                 mailbox #(txn_t) mon_wr_mbx,  mailbox #(txn_t) mon_rd_mbx);
        this.wr_done_mbx = wr_done_mbx;
        this.rd_done_mbx = rd_done_mbx;
        this.mon_wr_mbx  = mon_wr_mbx;
        this.mon_rd_mbx  = mon_rd_mbx;
        for (int i = 0; i < NUM_REGS; i++) begin
            ref_mem[i] = '0;
            wr_hits[i] = 0;
            rd_hits[i] = 0;
        end
    endfunction

    function bit addr_legal(bit [ADDR_WIDTH-1:0] addr);
        return (addr[BYTE_ABITS-1:0] == '0) &&
               (addr[ADDR_WIDTH-1:BYTE_ABITS+REG_ABITS] == '0);
    endfunction

    task run();
        fork
            check_writes();
            check_reads();
            drain_monitor_writes();
            drain_monitor_reads();
        join_none
    endtask

    task check_writes();
        txn_t t;
        forever begin
            wr_done_mbx.get(t);
            n_checked_wr++;
            if (!addr_legal(t.addr)) begin
                if (t.resp !== RESP_SLVERR) begin
                    n_fail++;
                    $error("[SCOREBOARD] write to 0x%0h should have come back SLVERR (bad address) but got %s instead",
                           t.addr, t.resp.name());
                end else begin
                    n_pass++;
                end
            end else begin
                int idx = t.addr[BYTE_ABITS+REG_ABITS-1:BYTE_ABITS];
                bit [DATA_WIDTH-1:0] exp = ref_mem[idx];
                for (int b = 0; b < STRB_WIDTH; b++)
                    if (t.strb[b]) exp[b*8 +: 8] = t.data[b*8 +: 8];
                if (t.resp !== RESP_OKAY) begin
                    n_fail++;
                    $error("[SCOREBOARD] write to reg%0d (0x%0h) should have been OKAY but got %s",
                           idx, t.addr, t.resp.name());
                end else begin
                    ref_mem[idx] = exp;
                    wr_hits[idx]++;
                    n_pass++;
                end
            end
        end
    endtask

    task check_reads();
        txn_t t;
        forever begin
            rd_done_mbx.get(t);
            n_checked_rd++;
            if (!addr_legal(t.addr)) begin
                if (t.resp !== RESP_SLVERR) begin
                    n_fail++;
                    $error("[SCOREBOARD] read from 0x%0h should have come back SLVERR (bad address) but got %s instead",
                           t.addr, t.resp.name());
                end else begin
                    n_pass++;
                end
            end else begin
                int idx = t.addr[BYTE_ABITS+REG_ABITS-1:BYTE_ABITS];
                bit [DATA_WIDTH-1:0] exp;
                // reg 1 is the odd one - see the DUT comment header for why.
                // The model has to bump its own counter in lockstep with
                // the DUT's, which is exactly the sort of thing that's easy
                // to get subtly wrong (off-by-one on which read gets which
                // value) if you're not careful about the order of
                // operations here.
                if (idx == 1) begin
                    exp = ref_read_count;
                    ref_read_count++;
                end else begin
                    exp = ref_mem[idx];
                end
                if (t.resp !== RESP_OKAY) begin
                    n_fail++;
                    $error("[SCOREBOARD] read from reg%0d (0x%0h) should have been OKAY but got %s",
                           idx, t.addr, t.resp.name());
                end else if (t.data !== exp) begin
                    n_fail++;
                    $error("[SCOREBOARD] read from reg%0d (0x%0h) returned the wrong data - expected 0x%0h, got 0x%0h",
                           idx, t.addr, exp, t.data);
                end else begin
                    rd_hits[idx]++;
                    n_pass++;
                end
            end
        end
    endtask

    // These two just drain the monitor's mailboxes into local queues so we
    // can compare counts against the driver's view once the test winds
    // down - see report() below. We're not doing item-by-item comparison
    // here (that would mean re-implementing most of the checking logic
    // twice) - a count mismatch is enough to tell us "something got
    // dropped or duplicated somewhere" and that's the failure mode we
    // actually care about catching from this cross-check.
    txn_t mon_wr_q[$];
    txn_t mon_rd_q[$];

    task drain_monitor_writes();
        txn_t t;
        forever begin
            mon_wr_mbx.get(t);
            mon_wr_q.push_back(t);
        end
    endtask

    task drain_monitor_reads();
        txn_t t;
        forever begin
            mon_rd_mbx.get(t);
            mon_rd_q.push_back(t);
        end
    endtask

    function void report();
        $display("=====================================================================");
        $display(" SCOREBOARD SUMMARY");
        $display("  writes checked : %0d", n_checked_wr);
        $display("  reads  checked : %0d", n_checked_rd);
        $display("  pass           : %0d", n_pass);
        $display("  fail           : %0d", n_fail);
        $display("  monitor saw %0d writes / %0d reads  (driver completed %0d / %0d)",
                  mon_wr_q.size(), mon_rd_q.size(), n_checked_wr, n_checked_rd);
        if (mon_wr_q.size() !== n_checked_wr || mon_rd_q.size() !== n_checked_rd) begin
            $error("[SCOREBOARD] driver and monitor disagree on how many transactions happened - something is being dropped or double-counted somewhere");
            n_fail++;
        end
        $display("  per-register hit counts (write/read):");
        for (int i = 0; i < NUM_REGS; i++) begin
            if (wr_hits[i] == 0 && rd_hits[i] == 0) continue;
            $display("    reg%0d : %0d writes, %0d reads", i, wr_hits[i], rd_hits[i]);
        end
        $display("=====================================================================");
        if (n_fail == 0) $display(" RESULT: ALL CHECKS PASSED");
        else              $display(" RESULT: %0d CHECK(S) FAILED", n_fail);
        $display("=====================================================================");
    endfunction

endclass

`endif
