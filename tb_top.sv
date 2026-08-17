// Simulation top level.
//
// Plusargs:
//   +TESTNAME=<name>          which test class to build (default: smoke_test)
//   +NUM_TXNS=<n>             random_test only - how many items to generate (default 200)
//   +SEED=<n>                 reseeds $urandom; also pass your simulator's own
//                              -sv_seed (VCS) / equivalent so the whole run,
//                              not just this one $urandom() call, is
//                              reproducible - this plusarg alone isn't
//                              enough on its own to fully pin down a run
//   +NO_AXI_LITE_ASSERT        compile-time define, not a runtime plusarg -
//                              turns off the interface's SVA checks
//   +WATCHDOG_CYCLES=<n>      how many idle clocks before we give up and
//                              call it a hang (default 20000)
//   +DUMP                     turn on waveform dumping
//
// Available test names: smoke_test, directed_regs_test, byte_strobe_test,
// error_response_test, back_to_back_test, read_side_effect_test,
// random_test, reset_recovery_test.
//
// After the test finishes we write sim/result_<test>.txt containing just
// the word PASS or FAIL - this is what scripts/run_regression.py greps for,
// rather than trying to parse simulator-specific log output, which differs
// enough between VCS/Questa/Xcelium that scraping it reliably is more
// trouble than it's worth.
`timescale 1ns/1ps

module tb_top;

    import axi_lite_pkg::*;

    localparam int ADDR_WIDTH = 32;
    localparam int DATA_WIDTH = 32;
    localparam int NUM_REGS   = 16;
    localparam real CLK_PERIOD_NS = 10.0;

    logic ACLK;
    logic ARESETn;

    initial ACLK = 1'b0;
    always #(CLK_PERIOD_NS/2.0) ACLK = ~ACLK;

    axi_lite_if #(ADDR_WIDTH, DATA_WIDTH) axi_if (.ACLK(ACLK), .ARESETn(ARESETn));

    axi_lite_slave_dut #(
        .ADDR_WIDTH(ADDR_WIDTH),
        .DATA_WIDTH(DATA_WIDTH),
        .NUM_REGS  (NUM_REGS)
    ) u_dut (
        .axi(axi_if.SLAVE_DUT)
    );

    // ---------------- power-on reset ----------------
    initial begin
        ARESETn = 1'b0;
        repeat (5) @(posedge ACLK);
        ARESETn = 1'b1;
        $display("[TB] power-on reset released at time %0t", $time);
    end

    // ---------------- mid-sim reset request, for reset_recovery_test ----------------
    // ARESETn is only ever driven from this one place - see the comment on
    // reset_recovery_test in axi_lite_tests.sv for why a test can't just
    // reach in and toggle it directly. Any test that wants a warm reset
    // triggers reset_req and waits on reset_done; this loop does the
    // actual signal wiggling and is careful to give the interface's own
    // "nothing should be VALID during reset" assertions time to prove
    // themselves rather than rushing through the pulse.
    event reset_req;
    event reset_done;
    localparam int MID_SIM_RESET_CYCLES = 4;

    initial begin
        forever begin
            @(reset_req);
            $display("[TB] mid-simulation reset pulse requested at time %0t", $time);
            ARESETn = 1'b0;
            repeat (MID_SIM_RESET_CYCLES) @(posedge ACLK);
            ARESETn = 1'b1;
            @(posedge ACLK);
            $display("[TB] mid-simulation reset pulse released at time %0t", $time);
            ->reset_done;
        end
    end

    // ---------------- test selection & execution ----------------
    string test_name;
    int    watchdog_cycles;
    int    seed_val;
    axi_lite_env #(ADDR_WIDTH, DATA_WIDTH, NUM_REGS) env;

    axi_lite_base_test #(ADDR_WIDTH, DATA_WIDTH, NUM_REGS) test_h;

    initial begin
        if (!$value$plusargs("TESTNAME=%s", test_name)) test_name = "smoke_test";
        if (!$value$plusargs("WATCHDOG_CYCLES=%d", watchdog_cycles)) watchdog_cycles = 20000;
        if ($value$plusargs("SEED=%d", seed_val)) void'($urandom(seed_val));

        wait (ARESETn === 1'b1);
        @(posedge ACLK);

        env = new(axi_if.MASTER, axi_if.MONITOR);
        env.run();

        // SystemVerilog wants a derived-type handle declared and
        // constructed before it can be assigned up to the base-class
        // handle test_h - can't call ChildClass::new(...) directly and
        // assign the result, that's not legal syntax for polymorphic
        // construction. A little more verbose than a factory pattern but
        // there's no UVM factory here to lean on and honestly for seven
        // test classes a case statement is easier to read than a
        // registration macro dance would be.
        case (test_name)
            "smoke_test": begin
                smoke_test#(ADDR_WIDTH,DATA_WIDTH,NUM_REGS) t = new(env, axi_if.MASTER);
                test_h = t;
            end
            "directed_regs_test": begin
                directed_regs_test#(ADDR_WIDTH,DATA_WIDTH,NUM_REGS) t = new(env, axi_if.MASTER);
                test_h = t;
            end
            "byte_strobe_test": begin
                byte_strobe_test#(ADDR_WIDTH,DATA_WIDTH,NUM_REGS) t = new(env, axi_if.MASTER);
                test_h = t;
            end
            "error_response_test": begin
                error_response_test#(ADDR_WIDTH,DATA_WIDTH,NUM_REGS) t = new(env, axi_if.MASTER);
                test_h = t;
            end
            "back_to_back_test": begin
                back_to_back_test#(ADDR_WIDTH,DATA_WIDTH,NUM_REGS) t = new(env, axi_if.MASTER);
                test_h = t;
            end
            "read_side_effect_test": begin
                read_side_effect_test#(ADDR_WIDTH,DATA_WIDTH,NUM_REGS) t = new(env, axi_if.MASTER);
                test_h = t;
            end
            "random_test": begin
                random_test#(ADDR_WIDTH,DATA_WIDTH,NUM_REGS) t = new(env, axi_if.MASTER);
                test_h = t;
            end
            "reset_recovery_test": begin
                reset_recovery_test#(ADDR_WIDTH,DATA_WIDTH,NUM_REGS) t = new(env, axi_if.MASTER);
                // this is the one test that needs a couple of extra wires
                // hooked up beyond what the base constructor takes
                t.reset_req  = reset_req;
                t.reset_done = reset_done;
                test_h = t;
            end
            default: begin
                $error("[TB] unknown TESTNAME '%s' - check the list in this file's header comment", test_name);
                $finish;
            end
        endcase

        test_h.run();

        // give the scoreboard/coverage mailboxes a few cycles to fully
        // drain before we ask them for a final report - they trail the
        // driver by one broadcast hop (see axi_lite_env.sv)
        repeat (10) @(posedge ACLK);

        env.report();
        write_result_file(env.scoreboard.n_fail == 0);
        $finish;
    end

    // ---------------- watchdog ----------------
    // If a test hangs (a mailbox nobody's draining, a forked process
    // stuck on a handshake that's never going to complete, etc.) we'd
    // otherwise just sit here until whoever's running the sim gets bored
    // and kills it. This bails out on its own after a configurable number
    // of idle clocks and still writes a FAIL result file, so a CI run
    // doesn't just time out silently with no useful record of what
    // happened.
    initial begin
        int cyc = 0;
        forever begin
            @(posedge ACLK);
            cyc++;
            if (cyc > watchdog_cycles) begin
                $error("[TB] watchdog fired after %0d idle cycles - test appears to be hung", watchdog_cycles);
                write_result_file(1'b0);
                $finish;
            end
        end
    end

    task automatic write_result_file(bit pass);
        int fh;
        string fname;
        fname = {"sim/result_", test_name, ".txt"};
        fh = $fopen(fname, "w");
        if (fh) begin
            $fwrite(fh, "%s\n", pass ? "PASS" : "FAIL");
            $fclose(fh);
        end else begin
            // not fatal - just means whoever's running this locally
            // didn't have a sim/ directory yet. Note it and move on
            // rather than crashing a run over a logging convenience.
            $display("[TB] warning: couldn't open %s for writing (does sim/ exist?)", fname);
        end
    endtask

    // ---------------- waveform dump ----------------
    initial begin
        if ($test$plusargs("DUMP")) begin
            $dumpfile({"sim/", test_name, ".vcd"});
            $dumpvars(0, tb_top);
        end
    end

endmodule : tb_top
