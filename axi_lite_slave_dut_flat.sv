// axi_lite_slave_dut_flat.sv
//
// Same logic as rtl/axi_lite_slave_dut.sv, just with plain signal ports
// instead of going through axi_lite_if. It exists purely so there's
// something runnable on toolchains that don't support SystemVerilog
// interface ports - which, as it turns out, includes the Icarus Verilog
// build packaged for this environment (Icarus 12.0 fails to parse an
// interface-typed module port at all, confirmed against its own
// documentation example, so this isn't a workaround for anything specific
// to this codebase).
//
// This is not the file to read if you want to understand the design or
// extend it - that's rtl/axi_lite_slave_dut.sv, which is what a real
// simulator (VCS, Xcelium, Questa, or Verilator with UVM) will run the
// actual class-based testbench in tb/ against. If you ever change the
// register logic, change it there first and mirror the change here -
// this file only earns its keep by staying in lockstep.
`ifndef AXI_LITE_SLAVE_DUT_FLAT_SV
`define AXI_LITE_SLAVE_DUT_FLAT_SV

module axi_lite_slave_dut_flat #(
    parameter int ADDR_WIDTH = 32,
    parameter int DATA_WIDTH = 32,
    parameter int NUM_REGS   = 16
) (
    input  logic                  ACLK,
    input  logic                  ARESETn,

    input  logic [ADDR_WIDTH-1:0] AWADDR,
    input  logic [2:0]            AWPROT,
    input  logic                  AWVALID,
    output logic                  AWREADY,

    input  logic [DATA_WIDTH-1:0] WDATA,
    input  logic [DATA_WIDTH/8-1:0] WSTRB,
    input  logic                  WVALID,
    output logic                  WREADY,

    output logic [1:0]            BRESP,
    output logic                  BVALID,
    input  logic                  BREADY,

    input  logic [ADDR_WIDTH-1:0] ARADDR,
    input  logic [2:0]            ARPROT,
    input  logic                  ARVALID,
    output logic                  ARREADY,

    output logic [DATA_WIDTH-1:0] RDATA,
    output logic [1:0]            RRESP,
    output logic                  RVALID,
    input  logic                  RREADY
);

    localparam int STRB_WIDTH  = DATA_WIDTH/8;
    localparam int REG_ABITS   = $clog2(NUM_REGS);
    localparam int BYTE_ABITS  = $clog2(STRB_WIDTH);

    logic [DATA_WIDTH-1:0] mem [NUM_REGS];
    logic [31:0]           read_count;

    logic aw_ready_q, aw_captured;
    logic [ADDR_WIDTH-1:0] awaddr_q;

    always_ff @(posedge ACLK or negedge ARESETn) begin
        if (!ARESETn) begin
            aw_ready_q  <= 1'b0; aw_captured <= 1'b0; awaddr_q <= '0;
        end else begin
            if (AWVALID && AWREADY) begin
                awaddr_q <= AWADDR; aw_captured <= 1'b1; aw_ready_q <= 1'b0;
            end else if (!aw_captured) aw_ready_q <= 1'b1;
            if (write_commit) aw_captured <= 1'b0;
        end
    end
    assign AWREADY = aw_ready_q && !aw_captured;

    logic w_ready_q, w_captured;
    logic [DATA_WIDTH-1:0] wdata_q;
    logic [STRB_WIDTH-1:0] wstrb_q;

    always_ff @(posedge ACLK or negedge ARESETn) begin
        if (!ARESETn) begin
            w_ready_q <= 1'b0; w_captured <= 1'b0; wdata_q <= '0; wstrb_q <= '0;
        end else begin
            if (WVALID && WREADY) begin
                wdata_q <= WDATA; wstrb_q <= WSTRB; w_captured <= 1'b1; w_ready_q <= 1'b0;
            end else if (!w_captured) w_ready_q <= 1'b1;
            if (write_commit) w_captured <= 1'b0;
        end
    end
    assign WREADY = w_ready_q && !w_captured;

    logic write_commit;
    logic [ADDR_WIDTH-1:0] wr_addr_eff;
    logic wr_addr_ok, wr_align_ok;

    assign wr_addr_eff  = aw_captured ? awaddr_q : AWADDR;
    assign write_commit = aw_captured && w_captured && !BVALID;
    assign wr_align_ok  = (wr_addr_eff[BYTE_ABITS-1:0] == '0);
    assign wr_addr_ok   = (wr_addr_eff[ADDR_WIDTH-1:BYTE_ABITS+REG_ABITS] == '0);

    logic bvalid_q; logic [1:0] bresp_q;
    always_ff @(posedge ACLK or negedge ARESETn) begin
        if (!ARESETn) begin bvalid_q <= 1'b0; bresp_q <= 2'b00; end
        else begin
            if (write_commit) begin
                bvalid_q <= 1'b1;
                bresp_q  <= (wr_align_ok && wr_addr_ok) ? 2'b00 : 2'b10;
            end else if (BVALID && BREADY) bvalid_q <= 1'b0;
        end
    end
    assign BVALID = bvalid_q;
    assign BRESP  = bresp_q;

    integer bi;
    always_ff @(posedge ACLK) begin
        if (write_commit && wr_align_ok && wr_addr_ok) begin
            for (bi = 0; bi < STRB_WIDTH; bi = bi + 1)
                if (wstrb_q[bi])
                    mem[wr_addr_eff[BYTE_ABITS+REG_ABITS-1:BYTE_ABITS]][bi*8 +: 8] <= wdata_q[bi*8 +: 8];
        end
    end

    logic ar_ready_q, ar_captured;
    logic [ADDR_WIDTH-1:0] araddr_q;
    logic rd_align_ok, rd_addr_ok;

    always_ff @(posedge ACLK or negedge ARESETn) begin
        if (!ARESETn) begin
            ar_ready_q <= 1'b0; ar_captured <= 1'b0; araddr_q <= '0;
        end else begin
            if (ARVALID && ARREADY) begin
                araddr_q <= ARADDR; ar_captured <= 1'b1; ar_ready_q <= 1'b0;
            end else if (!ar_captured) ar_ready_q <= 1'b1;
            if (RVALID && RREADY) ar_captured <= 1'b0;
        end
    end
    assign ARREADY = ar_ready_q && !ar_captured;
    assign rd_align_ok = (araddr_q[BYTE_ABITS-1:0] == '0);
    assign rd_addr_ok  = (araddr_q[ADDR_WIDTH-1:BYTE_ABITS+REG_ABITS] == '0);

    logic rvalid_q; logic [DATA_WIDTH-1:0] rdata_q; logic [1:0] rresp_q;
    logic read_fire;
    assign read_fire = ar_captured && !rvalid_q;

    always_ff @(posedge ACLK or negedge ARESETn) begin
        if (!ARESETn) begin
            rvalid_q <= 1'b0; rdata_q <= '0; rresp_q <= 2'b00; read_count <= '0;
        end else begin
            if (read_fire) begin
                rvalid_q <= 1'b1;
                if (rd_align_ok && rd_addr_ok) begin
                    rresp_q <= 2'b00;
                    if (araddr_q[BYTE_ABITS+REG_ABITS-1:BYTE_ABITS] == 1) begin
                        rdata_q <= read_count; read_count <= read_count + 1;
                    end else begin
                        rdata_q <= mem[araddr_q[BYTE_ABITS+REG_ABITS-1:BYTE_ABITS]];
                    end
                end else begin
                    rresp_q <= 2'b10; rdata_q <= '0;
                end
            end else if (RVALID && RREADY) rvalid_q <= 1'b0;
        end
    end
    assign RVALID = rvalid_q;
    assign RDATA  = rdata_q;
    assign RRESP  = rresp_q;

    initial for (int i = 0; i < NUM_REGS; i++) mem[i] = '0;

endmodule : axi_lite_slave_dut_flat

`endif
