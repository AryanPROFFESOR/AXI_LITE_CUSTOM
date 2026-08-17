`ifndef AXI_LITE_SLAVE_DUT_SV
`define AXI_LITE_SLAVE_DUT_SV

// Reference AXI4-Lite slave used to exercise the testbench.
//
// It's deliberately a bit more than a dumb register file, because a dumb
// register file doesn't actually stress a testbench very hard. What it does:
//
//   - NUM_REGS word-addressable registers, byte-strobed writes (real RMW,
//     not "write the whole word and ignore WSTRB" which is a shortcut a lot
//     of toy designs take and it hides bugs).
//   - AW and W channels are captured completely independently of each
//     other. AXI-Lite explicitly allows a master to send the address and
//     the data in either order, or at the same time, and a slave that only
//     works if they show up together is not spec-compliant even if it
//     happens to work with whatever master you tested it with first.
//   - Bad addresses (unaligned, or past the top of the register map) return
//     SLVERR instead of quietly doing something undefined.
//   - reg[1] is a little troublemaker on purpose: every read of it returns
//     an internal counter that increments each time, so the register isn't
//     idempotent. This exists purely to make sure the scoreboard and
//     coverage model can't get away with treating "read" as a side-effect-
//     free operation, because in real designs (status registers, FIFO
//     depth counters, interrupt-clear-on-read registers...) it very often
//     isn't.
//
// One thing to flag for anyone extending this: only one AW/W pair and one
// AR are ever "in flight" at a time, which is fine because AXI-Lite doesn't
// have an ID field to support more than one outstanding transaction per
// channel anyway - so this isn't a corner being cut, it's just what the
// spec allows.
module axi_lite_slave_dut #(
    parameter int ADDR_WIDTH = 32,
    parameter int DATA_WIDTH = 32,
    parameter int NUM_REGS   = 16          // must be a power of 2
) (
    axi_lite_if.SLAVE_DUT axi
);

    localparam int STRB_WIDTH  = DATA_WIDTH/8;
    localparam int REG_ABITS   = $clog2(NUM_REGS);
    localparam int BYTE_ABITS  = $clog2(STRB_WIDTH);

    logic [DATA_WIDTH-1:0] mem [NUM_REGS];
    logic [31:0]           read_count;      // backs the reg[1] side-effect behaviour

    // ---------------------------------------------------------------
    // Write address channel.
    //
    // aw_ready_q is high whenever we're willing to accept a new AWADDR,
    // which is any time we're not already sitting on one we haven't
    // consumed yet (aw_captured). The "consumed" event is write_commit,
    // defined further down once we know both halves (address + data) have
    // shown up.
    // ---------------------------------------------------------------
    logic aw_ready_q;
    logic [ADDR_WIDTH-1:0] awaddr_q;
    logic aw_captured;

    always_ff @(posedge axi.ACLK or negedge axi.ARESETn) begin
        if (!axi.ARESETn) begin
            aw_ready_q  <= 1'b0;
            aw_captured <= 1'b0;
            awaddr_q    <= '0;
        end else begin
            if (axi.AWVALID && axi.AWREADY) begin
                awaddr_q    <= axi.AWADDR;
                aw_captured <= 1'b1;
                aw_ready_q  <= 1'b0;
            end else if (!aw_captured) begin
                aw_ready_q <= 1'b1;
            end
            // once the write actually lands in mem[], free up the slot for
            // the next address
            if (write_commit) aw_captured <= 1'b0;
        end
    end
    assign axi.AWREADY = aw_ready_q && !aw_captured;

    // ---------------------------------------------------------------
    // Write data channel - mirror image of the AW logic above. Kept as a
    // near-duplicate on purpose rather than trying to be clever and share
    // logic between the two, because AW and W really are independent state
    // machines and forcing them to share code tends to just make the one
    // piece of shared logic harder to reason about for no real benefit.
    // ---------------------------------------------------------------
    logic w_ready_q;
    logic [DATA_WIDTH-1:0] wdata_q;
    logic [STRB_WIDTH-1:0] wstrb_q;
    logic w_captured;

    always_ff @(posedge axi.ACLK or negedge axi.ARESETn) begin
        if (!axi.ARESETn) begin
            w_ready_q  <= 1'b0;
            w_captured <= 1'b0;
            wdata_q    <= '0;
            wstrb_q    <= '0;
        end else begin
            if (axi.WVALID && axi.WREADY) begin
                wdata_q    <= axi.WDATA;
                wstrb_q    <= axi.WSTRB;
                w_captured <= 1'b1;
                w_ready_q  <= 1'b0;
            end else if (!w_captured) begin
                w_ready_q <= 1'b1;
            end
            if (write_commit) w_captured <= 1'b0;
        end
    end
    assign axi.WREADY = w_ready_q && !w_captured;

    // A write only actually happens once we're holding both an address and
    // its matching data, and we haven't already got a BVALID sitting
    // unacknowledged (single outstanding write, per the note up top).
    logic write_commit;
    logic [ADDR_WIDTH-1:0] wr_addr_eff;
    logic wr_addr_ok, wr_align_ok;

    assign wr_addr_eff = aw_captured ? awaddr_q : axi.AWADDR;
    assign write_commit = aw_captured && w_captured && !axi.BVALID;

    assign wr_align_ok = (wr_addr_eff[BYTE_ABITS-1:0] == '0);
    assign wr_addr_ok  = (wr_addr_eff[ADDR_WIDTH-1:BYTE_ABITS+REG_ABITS] == '0);

    logic bvalid_q;
    logic [1:0] bresp_q;

    always_ff @(posedge axi.ACLK or negedge axi.ARESETn) begin
        if (!axi.ARESETn) begin
            bvalid_q <= 1'b0;
            bresp_q  <= 2'b00;
        end else begin
            if (write_commit) begin
                bvalid_q <= 1'b1;
                // legal + aligned address gets OKAY, anything else is
                // SLVERR - we don't distinguish "unaligned" from
                // "out of range" in the response code because AXI doesn't
                // give us a way to (both just come back as SLVERR)
                bresp_q  <= (wr_align_ok && wr_addr_ok) ? 2'b00 : 2'b10;
            end else if (axi.BVALID && axi.BREADY) begin
                bvalid_q <= 1'b0;
            end
        end
    end
    assign axi.BVALID = bvalid_q;
    assign axi.BRESP  = bresp_q;

    // Actual register write, byte-strobed. Note this only fires on a
    // *legal* address - an out-of-range or unaligned write commits a
    // response (SLVERR) but never touches mem[], which is exactly the
    // behaviour the scoreboard's golden model expects.
    integer bi;
    always_ff @(posedge axi.ACLK) begin
        if (write_commit && wr_align_ok && wr_addr_ok) begin
            for (bi = 0; bi < STRB_WIDTH; bi = bi + 1) begin
                if (wstrb_q[bi])
                    mem[wr_addr_eff[BYTE_ABITS+REG_ABITS-1:BYTE_ABITS]][bi*8 +: 8] <=
                        wdata_q[bi*8 +: 8];
            end
        end
    end

    // ---------------------------------------------------------------
    // Read address / read data channels.
    // ---------------------------------------------------------------
    logic ar_ready_q;
    logic [ADDR_WIDTH-1:0] araddr_q;
    logic ar_captured;
    logic rd_align_ok, rd_addr_ok;

    always_ff @(posedge axi.ACLK or negedge axi.ARESETn) begin
        if (!axi.ARESETn) begin
            ar_ready_q  <= 1'b0;
            ar_captured <= 1'b0;
            araddr_q    <= '0;
        end else begin
            if (axi.ARVALID && axi.ARREADY) begin
                araddr_q    <= axi.ARADDR;
                ar_captured <= 1'b1;
                ar_ready_q  <= 1'b0;
            end else if (!ar_captured) begin
                ar_ready_q <= 1'b1;
            end
            // unlike the write side, the AR slot only frees up once the
            // master actually takes the read data (RVALID && RREADY) - we
            // can't accept the next address until this one's data has
            // actually been delivered, since we only keep one RDATA
            // register around
            if (axi.RVALID && axi.RREADY) ar_captured <= 1'b0;
        end
    end
    assign axi.ARREADY = ar_ready_q && !ar_captured;

    assign rd_align_ok = (araddr_q[BYTE_ABITS-1:0] == '0);
    assign rd_addr_ok  = (araddr_q[ADDR_WIDTH-1:BYTE_ABITS+REG_ABITS] == '0);

    logic rvalid_q;
    logic [DATA_WIDTH-1:0] rdata_q;
    logic [1:0] rresp_q;
    logic read_fire;
    assign read_fire = ar_captured && !rvalid_q;

    always_ff @(posedge axi.ACLK or negedge axi.ARESETn) begin
        if (!axi.ARESETn) begin
            rvalid_q   <= 1'b0;
            rdata_q    <= '0;
            rresp_q    <= 2'b00;
            read_count <= '0;
        end else begin
            if (read_fire) begin
                rvalid_q <= 1'b1;
                if (rd_align_ok && rd_addr_ok) begin
                    rresp_q <= 2'b00;
                    // reg index 1 is the odd one out - see the file header
                    // comment for why it behaves like this
                    if (araddr_q[BYTE_ABITS+REG_ABITS-1:BYTE_ABITS] == 1) begin
                        rdata_q    <= read_count;
                        read_count <= read_count + 1;
                    end else begin
                        rdata_q <= mem[araddr_q[BYTE_ABITS+REG_ABITS-1:BYTE_ABITS]];
                    end
                end else begin
                    rresp_q <= 2'b10; // SLVERR, same reasoning as the write side
                    rdata_q <= '0;
                end
            end else if (axi.RVALID && axi.RREADY) begin
                rvalid_q <= 1'b0;
            end
        end
    end
    assign axi.RVALID = rvalid_q;
    assign axi.RDATA  = rdata_q;
    assign axi.RRESP  = rresp_q;

    // Zero out the register file at time zero purely so simulation runs
    // are deterministic and don't start from X - real silicon obviously
    // doesn't reset SRAM contents like this, so if this DUT ever gets
    // swapped for a memory-backed implementation, expect the "everything
    // starts at zero" assumption baked into a couple of the directed tests
    // to need revisiting.
    initial begin
        for (int i = 0; i < NUM_REGS; i++) mem[i] = '0;
    end

endmodule : axi_lite_slave_dut

`endif // AXI_LITE_SLAVE_DUT_SV
