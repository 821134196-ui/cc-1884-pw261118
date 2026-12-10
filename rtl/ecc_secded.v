//------------------------------------------------------------------------------
// ecc_secded.v -- SECDED (39,32) encoder and decoder
//------------------------------------------------------------------------------
// Codeword layout (39 bits):
//
//   [38]     overall parity (parity of the other 38 bits)
//   [37:32]  six check bits; check bit j sits at codeword bit 32+j, and its
//            error word has syndrome bit (5-j) set
//   [31:0]   data, bit 31 is the left-most data bit
//
// Data bit i (i=0..31) has the 6-bit column vector
//   3,5,6,7,9,10,11,12,13,14,15,17,18,19,20,21,22,23,24,25,26,27,28,29,
//   30,31,33,34,35,36,37,38
// i.e. every non-zero, non-power-of-two value below 64 in ascending order.
// Check matrix row j is the mask of data positions whose column has bit j.
//
// Classification:
//   syndrome == 0, overall parity even : no error
//   syndrome == 0, overall parity odd  : single-bit overall-parity error
//   syndrome != 0, overall parity odd  : single-bit data or check-bit error
//   syndrome != 0, overall parity even : double-bit error, UNCORRECTABLE
//
// tools/gen_ecc.py generated the constants and verified all 39 single-bit
// patterns (corrected) and all 741 double-bit patterns (detected) for the
// code; tools/gen_ecc.py also cross-checks the testbench reference model.
//------------------------------------------------------------------------------
`default_nettype none

module ecc_secded_enc (
    input  wire [31:0] data,
    output wire [38:0] cw
);
    localparam [31:0] M0 = 32'h56aaad5b;
    localparam [31:0] M1 = 32'h9b33366d;
    localparam [31:0] M2 = 32'he3c3c78e;
    localparam [31:0] M3 = 32'h03fc07f0;
    localparam [31:0] M4 = 32'h03fff800;
    localparam [31:0] M5 = 32'hfc000000;

    // cb[j] is check row j and is stored in codeword bit (32+j).
    wire [5:0] cb;
    assign cb[0] = ^(data & M0);
    assign cb[1] = ^(data & M1);
    assign cb[2] = ^(data & M2);
    assign cb[3] = ^(data & M3);
    assign cb[4] = ^(data & M4);
    assign cb[5] = ^(data & M5);
    wire       op = ^data ^ ^cb;

    assign cw = { op, cb[5], cb[4], cb[3], cb[2], cb[1], cb[0], data };
endmodule

module ecc_secded_dec (
    input  wire [38:0] cw,
    output wire [31:0] data_out,   // corrected; valid only when db_err == 0
    output wire        sb_err,     // single-bit (correctable) error seen
    output wire        db_err      // double-bit (uncorrectable) error seen
);
    localparam [31:0] M0 = 32'h56aaad5b;
    localparam [31:0] M1 = 32'h9b33366d;
    localparam [31:0] M2 = 32'he3c3c78e;
    localparam [31:0] M3 = 32'h03fc07f0;
    localparam [31:0] M4 = 32'h03fff800;
    localparam [31:0] M5 = 32'hfc000000;

    wire [31:0] d  = cw[31:0];
    wire [5:0]  cb = cw[37:32];

    // Syndrome bit j is check row j XOR stored check bit j (codeword bit 32+j),
    // so a flipped data bit i gives syndrome = its column value (see table).
    wire [5:0] syndrome;
    assign syndrome[0] = ^(d & M0) ^ cb[0];
    assign syndrome[1] = ^(d & M1) ^ cb[1];
    assign syndrome[2] = ^(d & M2) ^ cb[2];
    assign syndrome[3] = ^(d & M3) ^ cb[3];
    assign syndrome[4] = ^(d & M4) ^ cb[4];
    assign syndrome[5] = ^(d & M5) ^ cb[5];
    wire syndrome_overall = ^cw;               // odd => odd number of flips
    wire nonzero = |syndrome;

    wire is_db = nonzero & ~syndrome_overall;
    wire is_sb = (nonzero & syndrome_overall) | (~nonzero & syndrome_overall);

    wire is_check_syn = (syndrome == 6'd1) | (syndrome == 6'd2) |
                        (syndrome == 6'd4) | (syndrome == 6'd8) |
                        (syndrome == 6'd16) | (syndrome == 6'd32);
    wire fix_data = is_sb & nonzero & ~is_check_syn;

    reg [31:0] flip;
    always @* begin
        case (syndrome)
            6'd3:    flip = 32'h00000001;
            6'd5:    flip = 32'h00000002;
            6'd6:    flip = 32'h00000004;
            6'd7:    flip = 32'h00000008;
            6'd9:    flip = 32'h00000010;
            6'd10:   flip = 32'h00000020;
            6'd11:   flip = 32'h00000040;
            6'd12:   flip = 32'h00000080;
            6'd13:   flip = 32'h00000100;
            6'd14:   flip = 32'h00000200;
            6'd15:   flip = 32'h00000400;
            6'd17:   flip = 32'h00000800;
            6'd18:   flip = 32'h00001000;
            6'd19:   flip = 32'h00002000;
            6'd20:   flip = 32'h00004000;
            6'd21:   flip = 32'h00008000;
            6'd22:   flip = 32'h00010000;
            6'd23:   flip = 32'h00020000;
            6'd24:   flip = 32'h00040000;
            6'd25:   flip = 32'h00080000;
            6'd26:   flip = 32'h00100000;
            6'd27:   flip = 32'h00200000;
            6'd28:   flip = 32'h00400000;
            6'd29:   flip = 32'h00800000;
            6'd30:   flip = 32'h01000000;
            6'd31:   flip = 32'h02000000;
            6'd33:   flip = 32'h04000000;
            6'd34:   flip = 32'h08000000;
            6'd35:   flip = 32'h10000000;
            6'd36:   flip = 32'h20000000;
            6'd37:   flip = 32'h40000000;
            6'd38:   flip = 32'h80000000;
            default: flip = 32'h00000000;
        endcase
    end

    assign data_out = d ^ (fix_data ? flip : 32'h00000000);
    assign sb_err   = is_sb;
    assign db_err   = is_db;
endmodule

`default_nettype wire
