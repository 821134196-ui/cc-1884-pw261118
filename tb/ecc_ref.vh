// Reference SECDED model shared by the testbench.  Bit-exact with rtl/ecc_secded.v
// and verified independently by tools/gen_ecc.py.
`ifndef ECC_REF_VH
`define ECC_REF_VH

function [38:0] ref_encode(input [31:0] d);
    reg [5:0] cb;
    begin
        cb[0] = ^(d & 32'h56aaad5b);
        cb[1] = ^(d & 32'h9b33366d);
        cb[2] = ^(d & 32'he3c3c78e);
        cb[3] = ^(d & 32'h03fc07f0);
        cb[4] = ^(d & 32'h03fff800);
        cb[5] = ^(d & 32'hfc000000);
        ref_encode = { (^d) ^ (^cb), cb[5], cb[4], cb[3], cb[2], cb[1], cb[0], d };
    end
endfunction

// returns {data_out[31:0], db_err, sb_err}
function [33:0] ref_decode(input [38:0] cw);
    reg [5:0]  syn;
    reg [31:0] d, flip;
    reg        ov, nz, db, sb, chk;
    integer    i;
    begin
        d   = cw[31:0];
        ov  = ^cw;
        syn[0] = ^(d & 32'h56aaad5b) ^ cw[32];
        syn[1] = ^(d & 32'h9b33366d) ^ cw[33];
        syn[2] = ^(d & 32'he3c3c78e) ^ cw[34];
        syn[3] = ^(d & 32'h03fc07f0) ^ cw[35];
        syn[4] = ^(d & 32'h03fff800) ^ cw[36];
        syn[5] = ^(d & 32'hfc000000) ^ cw[37];
        nz  = |syn;
        db  = nz & ~ov;
        sb  = (nz & ov) | (~nz & ov);
        chk = (syn == 6'd1) | (syn == 6'd2) | (syn == 6'd4) |
              (syn == 6'd8) | (syn == 6'd16) | (syn == 6'd32);
        flip = 32'd0;
        for (i = 0; i < 32; i = i + 1)
            if (syn == ref_col(i)) flip = flip | (32'd1 << i);
        if (sb && nz && !chk) d = d ^ flip;
        ref_decode = {d, db, sb};
    end
endfunction

function [5:0] ref_col(input integer i);
    begin
        case (i)
            0:  ref_col = 6'd3;   1:  ref_col = 6'd5;   2:  ref_col = 6'd6;
            3:  ref_col = 6'd7;   4:  ref_col = 6'd9;   5:  ref_col = 6'd10;
            6:  ref_col = 6'd11;  7:  ref_col = 6'd12;  8:  ref_col = 6'd13;
            9:  ref_col = 6'd14;  10: ref_col = 6'd15;  11: ref_col = 6'd17;
            12: ref_col = 6'd18;  13: ref_col = 6'd19;  14: ref_col = 6'd20;
            15: ref_col = 6'd21;  16: ref_col = 6'd22;  17: ref_col = 6'd23;
            18: ref_col = 6'd24;  19: ref_col = 6'd25;  20: ref_col = 6'd26;
            21: ref_col = 6'd27;  22: ref_col = 6'd28;  23: ref_col = 6'd29;
            24: ref_col = 6'd30;  25: ref_col = 6'd31;  26: ref_col = 6'd33;
            27: ref_col = 6'd34;  28: ref_col = 6'd35;  29: ref_col = 6'd36;
            30: ref_col = 6'd37;  31: ref_col = 6'd38;
            default: ref_col = 6'd0;
        endcase
    end
endfunction

`endif
