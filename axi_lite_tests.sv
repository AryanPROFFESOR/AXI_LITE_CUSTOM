`ifndef AXI_LITE_TESTS_SV
`define AXI_LITE_TESTS_SV

// The actual test cases. Each one is a small class that extends the base
// below and fills in run_phase() with whatever sequence of writes/reads it
// wants to throw at the DUT. tb_top.sv picks which one to build at
// elaboration time based on a +TESTNAME plusarg, so adding a new test means
// adding a class here and one line in the case statement over there - no
// recompiling different top-level files for different tests.
class axi_lite_base_test #(int ADDR_WIDTH = 32, int DATA_WIDTH = 32, int NUM_REGS = 16);

    typedef axi_lite_txn#(ADDR_WIDTH, DATA_WIDTH) txn_t;
    typedef axi_lite_env#(ADDR_WIDTH, DATA_WIDTH, NUM_REGS) env_t;

    env_t env;
    virtual axi_lite_if#(ADDR_WIDTH, DATA_WIDTH).MASTER vif;
    int unsigned n_submitted = 0;
    string test_name = "base_test";

    function new(env_t env, virtual axi_lite_if#(ADDR_WIDTH, DATA_WIDTH).MASTER vif);
        this.env = env;
        this.vif = vif;
    endfunction

    // Small helpers so individual tests read like a list of intentions
    // ("write this, read that back") instead of being full of transaction-
    // object boilerplate every single line.
    task do_write(bit [ADDR_WIDTH-1:0] addr, bit [DATA_WIDTH-1:0] data,
                   bit [DATA_WIDTH/8-1:0] strb = '1,
                   int aw_delay = 0, int w_delay = 0);
        txn_t t = new();
        t.dir = AXI_WRITE; t.addr = addr; t.data = data; t.strb = strb;
        t.aw_delay = aw_delay; t.w_delay = w_delay; t.prot = 3'b000;
        t.id = n_submitted++;
        env.submit(t);
    endtask

    task do_read(bit [ADDR_WIDTH-1:0] addr, int ar_delay = 0);
        txn_t t = new();
        t.dir = AXI_READ; t.addr = addr; t.ar_delay = ar_delay; t.prot = 3'b000;
        t.id = n_submitted++;
        env.submit(t);
    endtask

    // Blocks until the driver reports it has finished everything we've
    // handed it so far, plus a handful of extra idle cycles so that
    // anything the scoreboard/coverage collector is still chewing on (they
    // run one clock-cycle behind the driver because of the mailbox
    // broadcast hop) has time to catch up before the test declares victory
    // and tb_top prints the final report.
    task wait_idle(int idle_cycles = 5);
        while (env.driver.n_driven < n_submitted) @(vif.mst_cb);
        repeat (idle_cycles) @(vif.mst_cb);
    endtask

    virtual task run_phase();
        $display("[TEST] base_test::run_phase - this is a stub, override it in a real test");
    endtask

    task run();
        $display("[TEST] starting %s", test_name);
        run_phase();
        wait_idle();
        $display("[TEST] %s done - %0d transactions submitted", test_name, n_submitted);
    endtask

endclass

// ---------------------------------------------------------------------
// smoke_test - the "did anything catch fire" test. Write one word,
// read it back. If this fails, don't bother running anything else until
// it's fixed.
// ---------------------------------------------------------------------
class smoke_test #(int ADDR_WIDTH = 32, int DATA_WIDTH = 32, int NUM_REGS = 16)
    extends axi_lite_base_test#(ADDR_WIDTH, DATA_WIDTH, NUM_REGS);

    function new(env_t env, virtual axi_lite_if#(ADDR_WIDTH, DATA_WIDTH).MASTER vif);
        super.new(env, vif);
        test_name = "smoke_test";
    endfunction

    task run_phase();
        do_write(0, 32'hDEAD_BEEF);
        do_read(0);
    endtask
endclass

// ---------------------------------------------------------------------
// directed_regs_test - touch every legal register once. reg[1] is skipped
// here on purpose since it isn't a normal read/write register (see the
// header comment in the DUT for why) - it gets its own dedicated test
// below instead of being shoehorned into this one.
// ---------------------------------------------------------------------
class directed_regs_test #(int ADDR_WIDTH = 32, int DATA_WIDTH = 32, int NUM_REGS = 16)
    extends axi_lite_base_test#(ADDR_WIDTH, DATA_WIDTH, NUM_REGS);

    function new(env_t env, virtual axi_lite_if#(ADDR_WIDTH, DATA_WIDTH).MASTER vif);
        super.new(env, vif);
        test_name = "directed_regs_test";
    endfunction

    task run_phase();
        for (int i = 0; i < NUM_REGS; i++) begin
            if (i != 1) begin
                do_write(i*4, 32'hA5A5_0000 | i);
                do_read(i*4);
            end
        end
    endtask
endclass

// ---------------------------------------------------------------------
// byte_strobe_test - poke each byte lane in isolation and make sure the
// other three lanes were genuinely left alone. This is the test that
// would catch a lazy DUT implementation that writes the full word
// regardless of WSTRB, which is a bug that's invisible if you only ever
// write full words in your tests.
// ---------------------------------------------------------------------
class byte_strobe_test #(int ADDR_WIDTH = 32, int DATA_WIDTH = 32, int NUM_REGS = 16)
    extends axi_lite_base_test#(ADDR_WIDTH, DATA_WIDTH, NUM_REGS);

    function new(env_t env, virtual axi_lite_if#(ADDR_WIDTH, DATA_WIDTH).MASTER vif);
        super.new(env, vif);
        test_name = "byte_strobe_test";
    endfunction

    task run_phase();
        do_write(8, 32'hFFFF_FFFF, 4'b1111); // seed the whole word first
        do_write(8, 32'h0000_00AA, 4'b0001); // byte 0 only
        do_read(8);
        do_write(8, 32'h0000_BB00, 4'b0010); // byte 1 only
        do_read(8);
        do_write(8, 32'h00CC_0000, 4'b0100); // byte 2 only
        do_read(8);
        do_write(8, 32'hDD00_0000, 4'b1000); // byte 3 only
        do_read(8);
        // and a couple of "two lanes at once" cases, since single-byte and
        // full-word are the easy cases and it's the in-between patterns
        // that tend to expose an off-by-one in a byte-enable mux
        do_write(8, 32'h1234_0000, 4'b1100);
        do_read(8);
        do_write(8, 32'h0000_5678, 4'b0011);
        do_read(8);
    endtask
endclass

// ---------------------------------------------------------------------
// error_response_test - every flavour of "this address is not okay":
// unaligned, one word past the top of the map, and the highest possible
// address in the whole 32-bit space (just to make sure the range check
// doesn't accidentally wrap around at the top of the address space,
// which is an easy off-by-one to introduce if the range comparison is
// written carelessly).
// ---------------------------------------------------------------------
class error_response_test #(int ADDR_WIDTH = 32, int DATA_WIDTH = 32, int NUM_REGS = 16)
    extends axi_lite_base_test#(ADDR_WIDTH, DATA_WIDTH, NUM_REGS);

    function new(env_t env, virtual axi_lite_if#(ADDR_WIDTH, DATA_WIDTH).MASTER vif);
        super.new(env, vif);
        test_name = "error_response_test";
    endfunction

    task run_phase();
        do_write(1, 32'hDEAD_0001);              // unaligned write
        do_read(2);                              // unaligned read
        do_write(NUM_REGS*4, 32'hDEAD_0002);      // one word past the top - write
        do_read(NUM_REGS*4 + 4);                  // one word past the top - read
        do_write((1<<ADDR_WIDTH)-4, 32'hFEED);    // very top of the address space
        do_read((1<<ADDR_WIDTH)-4);
        // and just to be thorough: a legal write right after a run of
        // illegal ones, to make sure a rejected transaction doesn't leave
        // the DUT's internal state wedged for the next one
        do_write(0, 32'hC0FF_EE00);
        do_read(0);
    endtask
endclass

// ---------------------------------------------------------------------
// back_to_back_test - zero-delay consecutive beats, plus a genuinely
// concurrent write+read fired in the same fork/join so they land on
// overlapping cycles. This is aimed squarely at the "does the slave
// arbitrate correctly when both channels want attention at once" question
// that a purely sequential test can never ask.
// ---------------------------------------------------------------------
class back_to_back_test #(int ADDR_WIDTH = 32, int DATA_WIDTH = 32, int NUM_REGS = 16)
    extends axi_lite_base_test#(ADDR_WIDTH, DATA_WIDTH, NUM_REGS);

    function new(env_t env, virtual axi_lite_if#(ADDR_WIDTH, DATA_WIDTH).MASTER vif);
        super.new(env, vif);
        test_name = "back_to_back_test";
    endfunction

    task run_phase();
        for (int i = 0; i < NUM_REGS; i++) begin
            if (i != 1) do_write(i*4, 32'hB2B0_0000 | i, '1, 0, 0);
        end
        for (int i = 0; i < NUM_REGS; i++) begin
            if (i != 1) do_read(i*4, 0);
        end
        // fire a write and a read at the same simulated instant
        fork
            do_write(0, 32'h1111_1111);
            do_read(4);
        join
    endtask
endclass

// ---------------------------------------------------------------------
// read_side_effect_test - reg[1] increments on every read, so this is
// really checking that the environment can handle a register whose value
// depends on how many times it's been read before, not just on what was
// last written to it. A scoreboard that only checks "did the data match
// what we last wrote" would false-pass this register forever, since
// nothing is ever written to it in the first place.
// ---------------------------------------------------------------------
class read_side_effect_test #(int ADDR_WIDTH = 32, int DATA_WIDTH = 32, int NUM_REGS = 16)
    extends axi_lite_base_test#(ADDR_WIDTH, DATA_WIDTH, NUM_REGS);

    function new(env_t env, virtual axi_lite_if#(ADDR_WIDTH, DATA_WIDTH).MASTER vif);
        super.new(env, vif);
        test_name = "read_side_effect_test";
    endfunction

    task run_phase();
        repeat (8) do_read(4); // reg index 1 lives at byte address 4
    endtask
endclass

// ---------------------------------------------------------------------
// random_test - constrained-random mixed traffic. This is the workhorse
// of the regression: run it across a bunch of different seeds and it'll
// eventually wander into combinations none of the directed tests thought
// of. Address is deliberately biased to spend most of its time in-range
// but land out-of-range often enough to keep exercising the error path
// too, rather than needing error_response_test to carry that weight alone.
// ---------------------------------------------------------------------
class random_test #(int ADDR_WIDTH = 32, int DATA_WIDTH = 32, int NUM_REGS = 16)
    extends axi_lite_base_test#(ADDR_WIDTH, DATA_WIDTH, NUM_REGS);

    int unsigned n_txns = 200;

    function new(env_t env, virtual axi_lite_if#(ADDR_WIDTH, DATA_WIDTH).MASTER vif);
        super.new(env, vif);
        test_name = "random_test";
    endfunction

    task run_phase();
        void'($value$plusargs("NUM_TXNS=%d", n_txns));
        for (int i = 0; i < n_txns; i++) begin
            txn_t t = new();
            if (!t.randomize() with {
                    addr < ((NUM_REGS+2)*4); // mostly in-range, a bit of headroom for the out-of-range cases
            }) begin
                $error("[TEST] randomize() failed on item %0d - solver couldn't satisfy the constraints, which shouldn't happen with this constraint set", i);
                continue;
            end
            t.id = n_submitted++;
            env.submit(t);
        end
    endtask
endclass

// ---------------------------------------------------------------------
// reset_recovery_test - do some normal traffic, let it fully drain, then
// ask tb_top to pulse a *mid-simulation* reset (not the initial power-on
// one) and make sure the DUT comes back up and accepts fresh transactions
// afterwards. This matters because plenty of designs pass on power-on
// reset alone and then fall over on a warm reset later, usually because
// some internal "I've captured something" flag was left out of the
// reset sensitivity list and doesn't actually clear.
//
// A couple of things worth calling out about how this is wired up:
//
//   1. vif.ARESETn can't be driven from here even if we wanted to - it's
//      declared as an input on the MASTER modport (rightly so; a bus
//      master doesn't own reset in a real system, whatever generates the
//      chip-level reset does), so tb_top exposes a small event-based
//      request/acknowledge pair instead and this test just asks nicely.
//
//   2. The pulse only happens once wait_idle() confirms nothing is still
//      in flight. Yanking reset out from under a driver task that's
//      mid-handshake would leave that forked process spinning on
//      "while (!AWREADY)" forever, since AWREADY is forced low for the
//      whole reset pulse - a real driver would need explicit abort
//      logic to handle that safely, which is more machinery than this
//      particular test needs in order to make its point. Testing what
//      happens to a transaction that's genuinely caught mid-flight by
//      reset is a legitimate thing to want to verify eventually, just
//      not a corner this test cuts responsibly today - noted here so
//      it doesn't get mistaken for an oversight.
// ---------------------------------------------------------------------
class reset_recovery_test #(int ADDR_WIDTH = 32, int DATA_WIDTH = 32, int NUM_REGS = 16)
    extends axi_lite_base_test#(ADDR_WIDTH, DATA_WIDTH, NUM_REGS);

    // wired up by tb_top right after construction, see the TESTNAME case
    // statement there
    event reset_req;
    event reset_done;

    function new(env_t env, virtual axi_lite_if#(ADDR_WIDTH, DATA_WIDTH).MASTER vif);
        super.new(env, vif);
        test_name = "reset_recovery_test";
    endfunction

    task run_phase();
        do_write(32'h4, 32'hDEAD_0BAD); // reg[1] is fine to write here, we
                                         // never read it back in this test
        do_read(0);
        wait_idle();

        $display("[TEST] %s: bus is idle, requesting a mid-sim reset pulse", test_name);
        ->reset_req;
        @(reset_done);
        $display("[TEST] %s: reset pulse complete, checking the DUT still works", test_name);

        do_write(0, 32'hCAFE_F00D);
        do_read(0);
    endtask
endclass


`endif
