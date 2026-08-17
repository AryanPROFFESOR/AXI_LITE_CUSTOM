`ifndef AXI_LITE_TRANSACTION_SV
`define AXI_LITE_TRANSACTION_SV

// A single AXI-Lite transfer, either a write or a read, plus enough
// randomization knobs to make the "random_test" actually stress the DUT
// instead of just banging on it at full speed with zero variety, which
// tends to only find the bugs that live at the very edges anyway and misses
// everything in between.

typedef enum { AXI_WRITE, AXI_READ } axi_dir_e;

typedef enum bit [1:0] {
    RESP_OKAY   = 2'b00,
    RESP_EXOKAY = 2'b01,   // not really used by AXI-Lite slaves in practice,
                           // included so the enum covers the full response
                           // space and nothing decodes to a garbage name
    RESP_SLVERR = 2'b10,
    RESP_DECERR = 2'b11
} axi_resp_e;

class axi_lite_txn #(int ADDR_WIDTH = 32, int DATA_WIDTH = 32);
    localparam int STRB_WIDTH = DATA_WIDTH/8;

    rand axi_dir_e             dir;
    rand bit [ADDR_WIDTH-1:0]  addr;
    rand bit [DATA_WIDTH-1:0]  data;      // write payload in, read payload out
    rand bit [STRB_WIDTH-1:0]  strb;
    rand bit [2:0]             prot;

    // These delays are how many idle cycles the driver waits before raising
    // the corresponding VALID - i.e. they model the master taking its time
    // to get its act together, not the slave stalling. Slave-side stalling
    // (READY being held low) is entirely up to the DUT and isn't something
    // we control from here; slave-side backpressure on the *response*
    // channels (B/R) is modelled separately below via the ready_stall_*
    // fields, since holding BREADY/RREADY low is a legitimate thing for a
    // master to do and worth testing.
    rand int unsigned          aw_delay;
    rand int unsigned          w_delay;
    rand int unsigned          ar_delay;

    // Occasionally make the master itself slow to accept the response -
    // catches bugs where a slave assumes BREADY/RREADY will always be high
    // the instant it asserts VALID, which is a surprisingly common shortcut.
    rand bit                   ready_stall_b;
    rand bit                   ready_stall_r;
    rand int unsigned          resp_ready_delay;

    // filled in after the transfer completes, not randomized
    axi_resp_e                 resp;
    time                       t_issue;
    time                       t_complete;
    int unsigned                id;      // just a debug/log index, nothing functional

    constraint c_addr_range   { addr < (1 << ADDR_WIDTH); }

    // "soft" here means: use full-strobe by default, but let a directed
    // test (or an explicit override in random_test) freely pick a narrower
    // pattern without fighting the solver.
    constraint c_default_full_strb { soft strb == '1; }

    // Keep delays in a range that's long enough to be interesting but short
    // enough that a 200-transaction random run doesn't take forever to
    // simulate. If you're chasing a bug that only shows up with much longer
    // stalls, bump the upper bound here rather than adding a special case
    // elsewhere.
    constraint c_delay_reasonable {
        aw_delay          inside {[0:4]};
        w_delay           inside {[0:4]};
        ar_delay          inside {[0:4]};
        resp_ready_delay  inside {[0:3]};
    }

    // Most of the time the master should just be a good citizen and accept
    // responses immediately - stalling every single transaction would be
    // unrealistic and would also slow the DUT's own internal FSMs down to
    // the point where you're not really testing throughput at all. ~20%
    // stall rate felt like a reasonable "sometimes the CPU is busy" ratio
    // when this was tuned against a couple of real designs.
    constraint c_stall_rare {
        ready_stall_b dist { 0 := 8, 1 := 2 };
        ready_stall_r dist { 0 := 8, 1 := 2 };
    }

    constraint c_prot_default { soft prot == 3'b000; }

    function new(string name = "axi_lite_txn");
    endfunction

    function string convert2string();
        if (dir == AXI_WRITE)
            return $sformatf("WRITE id=%0d addr=0x%0h data=0x%0h strb=0b%0b prot=%0d -> resp=%s",
                              id, addr, data, strb, prot, resp.name());
        else
            return $sformatf("READ  id=%0d addr=0x%0h                       prot=%0d -> data=0x%0h resp=%s",
                              id, addr, prot, data, resp.name());
    endfunction

    // Used when we need to hand the same logical transaction to two
    // different consumers (scoreboard and coverage both want their own copy
    // off the same completed item - see axi_lite_env.sv for why) without
    // them stepping on each other's fields.
    function axi_lite_txn clone();
        axi_lite_txn t = new();
        t.dir = dir; t.addr = addr; t.data = data; t.strb = strb; t.prot = prot;
        t.aw_delay = aw_delay; t.w_delay = w_delay; t.ar_delay = ar_delay;
        t.ready_stall_b = ready_stall_b; t.ready_stall_r = ready_stall_r;
        t.resp_ready_delay = resp_ready_delay; t.id = id;
        t.resp = resp; t.t_issue = t_issue; t.t_complete = t_complete;
        return t;
    endfunction
endclass

`endif
