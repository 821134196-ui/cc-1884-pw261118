//------------------------------------------------------------------------------
// top_ecc_mem.v -- synthesizable top for the delivered front-end + scrubber
//------------------------------------------------------------------------------
// Thin wrapper so synthesis and the Windows scripts have a single top.  The
// default 16x32 configuration is used; all behaviour lives in ecc_store.
//------------------------------------------------------------------------------
`default_nettype none

module top_ecc_mem (
    input  wire        clk,
    input  wire        rst_n,
    input  wire        fe_rd,
    input  wire        fe_wr,
    input  wire [3:0]  fe_addr,
    input  wire [31:0] fe_wdata,
    output wire        fe_rvalid,
    output wire [31:0] fe_rdata,
    output wire        fe_sb_err,
    output wire        fe_db_err,
    output wire        fe_wack,
    output wire        fe_rd_busy,
    input  wire        scan_en,
    output wire [3:0]  scan_addr,
    output wire        scan_valid,
    output wire        scan_wrapped,
    output wire        repair_busy,
    output wire        repair_commit,
    output wire        repair_abort
);

    ecc_store #(.AW(4), .DW(32)) u_store (
        .clk          (clk),
        .rst_n        (rst_n),
        .fe_rd        (fe_rd),
        .fe_wr        (fe_wr),
        .fe_addr      (fe_addr),
        .fe_wdata     (fe_wdata),
        .fe_rvalid    (fe_rvalid),
        .fe_rdata     (fe_rdata),
        .fe_sb_err    (fe_sb_err),
        .fe_db_err    (fe_db_err),
        .fe_wack      (fe_wack),
        .fe_rd_busy   (fe_rd_busy),
        .scan_en      (scan_en),
        .scan_addr    (scan_addr),
        .scan_valid   (scan_valid),
        .scan_wrapped (scan_wrapped),
        .repair_busy  (repair_busy),
        .repair_commit(repair_commit),
        .repair_abort (repair_abort)
    );

endmodule

`default_nettype wire
