// Plain, procedural, no-frills testbench for axi_lite_slave_dut_flat.
//
// This isn't the "real" testbench - that's everything under tb/, built
// around interfaces, clocking blocks and constrained-random classes the
// way you'd actually want to verify something in production. This file
// exists because the Icarus Verilog build available in this environment
// can't parse any of that (see the compatibility table in the top-level
// README for the specifics), and I'd rather hand over something that's
// actually been run and shown to pass than ask you to just trust that the
// class-based version is correct. So: same DUT logic, flat ports, plain
// tasks instead of classes, and it gets exercised the old-fashioned way -
// call a task, check the result, move on.
//
// Coverage-wise this hits: basic write/read-back, a full register sweep,
// byte-strobe read-modify-write across all four lanes (plus a couple of
// two-lane patterns), unaligned/out-of-range SLVERR on both channels,
// the reg[1] read-side-effect counter, a run of back-to-back zero-delay
// writes, and a mid-simulation reset pulse to make sure the DUT comes back
// up cleanly afterwards.
`timescale 1ns/1ps

module tb_flat_iverilog;

    localparam int ADDR_WIDTH = 32;
    localparam int DATA_WIDTH = 32;
    localparam int NUM_REGS   = 16;

    logic ACLK = 0;
    logic ARESETn;
    always #5 ACLK = ~ACLK;

    logic [ADDR_WIDTH-1:0]   AWADDR;
    logic [2:0]              AWPROT;
    logic                    AWVALID, AWREADY;
    logic [DATA_WIDTH-1:0]   WDATA;
    logic [DATA_WIDTH/8-1:0] WSTRB;
    logic                    WVALID, WREADY;
    logic [1:0]              BRESP;
    logic                    BVALID, BREADY;
    logic [ADDR_WIDTH-1:0]   ARADDR;
    logic [2:0]              ARPROT;
    logic                    ARVALID, ARREADY;
    logic [DATA_WIDTH-1:0]   RDATA;
    logic [1:0]              RRESP;
    logic                    RVALID, RREADY;

    int unsigned n_pass, n_fail;

    axi_lite_slave_dut_flat #(.ADDR_WIDTH(ADDR_WIDTH), .DATA_WIDTH(DATA_WIDTH), .NUM_REGS(NUM_REGS)) dut (.*);

    // Shadow-sampled ready/valid signals.
    //
    // Here's the bug I actually hit while writing this file, left in as a
    // comment because it's worth understanding rather than just copying:
    // reading AWREADY (or any DUT output) immediately after @(posedge ACLK)
    // races the DUT's own always_ff update for that same edge. Depending on
    // scheduling, you can end up reading the value from *after* the DUT's
    // NBA update rather than the value that was actually driving the
    // transfer decision at that edge - which meant my first version of the
    // read task deadlocked forever, because it kept seeing ARREADY already
    // low (post-transfer) and had no way to tell the difference between
    // "the transfer already happened" and "it hasn't happened yet". A
    // clocking block would normally solve this by sampling on defined skew;
    // without one, sampling into a shadow register at the negedge (safely
    // mid-cycle, after all combinational settling and well clear of the
    // next posedge) gives the same guarantee by hand.
    logic AWREADY_s, WREADY_s, ARREADY_s, BVALID_s, RVALID_s;
    always @(negedge ACLK) begin
        AWREADY_s <= AWREADY;
        WREADY_s  <= WREADY;
        ARREADY_s <= ARREADY;
        BVALID_s  <= BVALID;
        RVALID_s  <= RVALID;
    end

    initial begin
        n_pass = 0;
        n_fail = 0;
        ARESETn = 0; AWADDR=0; AWPROT=0; AWVALID=0; WDATA=0; WSTRB=0; WVALID=0;
        BREADY=0; ARADDR=0; ARPROT=0; ARVALID=0; RREADY=0;
        repeat (5) @(posedge ACLK);
        ARESETn = 1;
        @(posedge ACLK);
    end

    // ---------------- driver tasks ----------------
    task automatic axi_write(input [ADDR_WIDTH-1:0] addr, input [DATA_WIDTH-1:0] data,
                              input [DATA_WIDTH/8-1:0] strb, output [1:0] resp);
        fork
            begin
                AWADDR = addr; AWPROT = 3'b000; AWVALID = 1'b1;
                @(negedge ACLK);
                while (!AWREADY_s) @(negedge ACLK);
                @(posedge ACLK);
                AWVALID = 1'b0;
            end
            begin
                WDATA = data; WSTRB = strb; WVALID = 1'b1;
                @(negedge ACLK);
                while (!WREADY_s) @(negedge ACLK);
                @(posedge ACLK);
                WVALID = 1'b0;
            end
        join
        BREADY = 1'b1;
        @(negedge ACLK);
        while (!BVALID_s) @(negedge ACLK);
        resp = BRESP;
        @(posedge ACLK);
        BREADY = 1'b0;
    endtask

    task automatic axi_read(input [ADDR_WIDTH-1:0] addr, output [DATA_WIDTH-1:0] data, output [1:0] resp);
        ARADDR = addr; ARPROT = 3'b000; ARVALID = 1'b1;
        @(negedge ACLK);
        while (!ARREADY_s) @(negedge ACLK);
        @(posedge ACLK);
        ARVALID = 1'b0;
        RREADY = 1'b1;
        @(negedge ACLK);
        while (!RVALID_s) @(negedge ACLK);
        data = RDATA;
        resp = RRESP;
        @(posedge ACLK);
        RREADY = 1'b0;
    endtask

    task automatic check(input bit cond, input string msg);
        if (cond) begin
            n_pass++;
        end else begin
            n_fail++;
            $display("[FAIL] %s", msg);
        end
    endtask

    logic [DATA_WIDTH-1:0] rdata;
    logic [1:0] resp;

    initial begin
        wait (ARESETn === 1'b1);
        @(posedge ACLK);

        // ---- T1: basic write, then read it back ----
        axi_write(32'h0000_0000, 32'hDEAD_BEEF, 4'b1111, resp);
        check(resp == 2'b00, "T1: write reg0 expected OKAY");
        axi_read(32'h0000_0000, rdata, resp);
        check(resp == 2'b00 && rdata == 32'hDEAD_BEEF, "T1: read reg0 expected 0xDEADBEEF/OKAY");

        // ---- T2: every writable register (reg1 is the read-side-effect
        // one, it doesn't behave like a normal register so it gets its own
        // test below rather than being forced into this loop) ----
        for (int i = 0; i < NUM_REGS; i++) begin
            if (i != 1) begin
                axi_write(i*4, 32'hA5A5_0000 | i, 4'b1111, resp);
                check(resp == 2'b00, $sformatf("T2: write reg%0d expected OKAY", i));
                axi_read(i*4, rdata, resp);
                check(resp == 2'b00 && rdata == (32'hA5A5_0000 | i),
                      $sformatf("T2: read reg%0d expected 0xA5A5%04h", i, i));
            end
        end

        // ---- T3: byte-lane read-modify-write. Seed a known word, then
        // poke one lane at a time and confirm the other three didn't move.
        // Also throw in two two-lane patterns since single-byte and
        // full-word are the easy cases for a strobe mux to get right and
        // it's the in-between combinations that usually catch a bug. ----
        axi_write(32'h20, 32'hFFFF_FFFF, 4'b1111, resp);
        axi_write(32'h20, 32'h0000_00AA, 4'b0001, resp);
        axi_read(32'h20, rdata, resp);
        check(rdata == 32'hFFFF_FFAA, "T3: byte0-only write RMW mismatch");
        axi_write(32'h20, 32'h0000_BB00, 4'b0010, resp);
        axi_read(32'h20, rdata, resp);
        check(rdata == 32'hFFFF_BBAA, "T3: byte1-only write RMW mismatch");
        axi_write(32'h20, 32'h1234_0000, 4'b1100, resp);
        axi_read(32'h20, rdata, resp);
        check(rdata == 32'h1234_BBAA, "T3: top-half write RMW mismatch");
        axi_write(32'h20, 32'h0000_5678, 4'b0011, resp);
        axi_read(32'h20, rdata, resp);
        check(rdata == 32'h1234_5678, "T3: bottom-half write RMW mismatch");

        // ---- T4: bad addresses should come back SLVERR, both channels,
        // both flavours of "bad" (unaligned, and past the top of the map),
        // plus the very top address in the whole 32-bit space just to make
        // sure the range check doesn't accidentally wrap ----
        axi_write(32'h1, 32'hDEAD_0001, 4'b1111, resp);
        check(resp == 2'b10, "T4: unaligned write expected SLVERR");
        axi_read(32'h2, rdata, resp);
        check(resp == 2'b10, "T4: unaligned read expected SLVERR");
        axi_write(NUM_REGS*4, 32'hDEAD_0002, 4'b1111, resp);
        check(resp == 2'b10, "T4: out-of-range write expected SLVERR");
        axi_read(NUM_REGS*4, rdata, resp);
        check(resp == 2'b10, "T4: out-of-range read expected SLVERR");
        axi_write(32'hFFFF_FFFC, 32'hFEED_0000, 4'b1111, resp);
        check(resp == 2'b10, "T4: top-of-address-space write expected SLVERR");
        // and a legal access right after, to make sure a rejected
        // transaction doesn't leave the DUT wedged for the next one
        axi_write(32'h0, 32'hC0FF_EE00, 4'b1111, resp);
        check(resp == 2'b00, "T4: write right after an error burst should still be OKAY");

        // ---- T5: reg1 hands back a counter that increments on every
        // single read, so this is checking non-idempotent read behaviour
        // rather than "does the last write stick" ----
        begin
            logic [31:0] prev, cur;
            axi_read(32'h4, prev, resp);
            check(resp == 2'b00, "T5: reg1 read expected OKAY");
            for (int i = 0; i < 5; i++) begin
                axi_read(32'h4, cur, resp);
                check(cur == prev + 1, $sformatf("T5: reg1 increment mismatch iter %0d exp=%0d got=%0d", i, prev+1, cur));
                prev = cur;
            end
        end

        // ---- T6: a run of back-to-back zero-delay writes across
        // several distinct registers, no gaps between them ----
        for (int i = 0; i < 4; i++) begin
            axi_write(i*4, 32'hB2B0_0000 | i, 4'b1111, resp);
            check(resp == 2'b00, $sformatf("T6: back-to-back write %0d expected OKAY", i));
        end

        // ---- T7: mid-simulation reset. Confirm we're fully idle first -
        // this task doesn't have any abort-in-flight logic, so pulsing
        // reset with a transaction still mid-handshake would just hang
        // forever waiting on a READY that's now clamped low. Once things
        // are quiet, pulse reset and check the DUT comes back and takes a
        // fresh write/read cleanly rather than staying wedged in whatever
        // state it was in when reset hit. ----
        repeat (5) @(posedge ACLK);
        ARESETn = 0;
        repeat (4) @(posedge ACLK);
        ARESETn = 1;
        @(posedge ACLK);
        axi_write(32'h0, 32'h900D_B00D, 4'b1111, resp);
        check(resp == 2'b00, "T7: write after mid-sim reset expected OKAY");
        axi_read(32'h0, rdata, resp);
        check(resp == 2'b00 && rdata == 32'h900D_B00D, "T7: read-back after mid-sim reset mismatch");

        repeat (5) @(posedge ACLK);
        $display("=====================================================================");
        $display(" TB_FLAT_IVERILOG RESULT: PASS=%0d FAIL=%0d", n_pass, n_fail);
        $display("=====================================================================");
        if (n_fail == 0) $display(" RESULT: ALL CHECKS PASSED");
        else              $display(" RESULT: %0d CHECK(S) FAILED", n_fail);
        $finish;
    end

    // Same reasoning as the watchdog in tb_top.sv - if something above
    // deadlocks, don't just let the simulation run forever, bail out
    // loudly after a generous number of idle clocks.
    initial begin
        integer cyc = 0;
        forever begin
            @(posedge ACLK);
            cyc++;
            if (cyc > 8000) begin
                $display("[FAIL] WATCHDOG TIMEOUT - something above is stuck");
                $finish;
            end
        end
    end

endmodule
