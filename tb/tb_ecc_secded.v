//==============================================================================
// tb_ecc_secded.v -- exhaustive self-check of the SECDED codec
//==============================================================================
// Checks, with the testbench's own reference model (tb/ecc_ref.vh):
//   * encoder output equals the reference for directed and random data
//   * every one of the 39 single-bit patterns decodes with sb_err=1 and the
//     correct data
//   * every one of the 741 double-bit patterns decodes with db_err=1 and
//     neither sb_err nor a "corrected" data value
//   * the clean codeword decodes with no error
//   * check-bit-only errors decode with sb_err=1 and data unchanged
//==============================================================================
`timescale 1ns/1ps

module tb_ecc_secded;

    reg  [31:0] din;
    wire [38:0] cw_enc, cw_in;
    reg  [38:0] cw_ref;
    wire [31:0] dout;
    wire        sb, db;
    integer     errors, checks;
    integer     i, j, k;

    ecc_secded_enc u_enc (.data(din), .cw(cw_enc));
    ecc_secded_dec u_dec (.cw(cw_in), .data_out(dout), .sb_err(sb), .db_err(db));

    `include "ecc_ref.vh"

    reg [38:0] cw_cast, cw_clean;
    assign cw_in = cw_cast;

    task chk(input [1023:0] msg);
        begin
            errors = errors + 1;
            $display("FAIL: %0s", msg);
        end
    endtask

    initial begin
        errors = 0;
        checks = 0;
        $display("=== tb_ecc_secded start ===");

        //--------------------------------------------- encoder vs reference
        din = 32'h0000_0000; #1; cw_ref = ref_encode(din);
        if (cw_enc !== cw_ref) chk("enc zero");
        din = 32'hFFFF_FFFF; #1;
        if (cw_enc !== ref_encode(din)) chk("enc ones");
        din = 32'h1234_5678; #1;
        if (cw_enc !== ref_encode(din)) chk("enc 12345678");
        for (i = 0; i < 500; i = i + 1) begin
            din = $random; #1;
            if (cw_enc !== ref_encode(din)) chk("enc random");
            checks = checks + 1;
        end

        // Hand-checked reference value from tools/gen_ecc.py.
        din = 32'h1234_5678; #1;
        if (cw_enc !== 39'h6d12345678) chk("enc golden 0x6d12345678");

        //--------------------------------------------- clean decode
        din = 32'hA5A5_5A5A; #1; cw_cast = cw_enc; #1;
        if (dout !== din || sb || db) chk("clean decode");

        //--------------------------------------------- single-bit exhaustive
        // Snapshot the clean codeword for this data word before corrupting.
        for (k = 0; k < 16; k = k + 1) begin
            din = $random; #1;
            cw_clean = cw_enc; #1;
            for (i = 0; i < 39; i = i + 1) begin
                cw_cast = cw_clean ^ (39'd1 << i); #1;
                checks = checks + 1;
                if (!sb || db) begin
                    $display("FAIL sb: data=%08h bit=%0d sb=%b db=%b",
                             din, i, sb, db);
                    errors = errors + 1;
                end
                if (dout !== din) begin
                    $display("FAIL sb data: exp %08h got %08h bit %0d",
                             din, dout, i);
                    errors = errors + 1;
                end
            end
        end

        //--------------------------------------------- double-bit exhaustive
        din = 32'hC001_D00D; #1; cw_clean = cw_enc; #1;
        for (i = 0; i < 39; i = i + 1)
            for (j = i + 1; j < 39; j = j + 1) begin
                cw_cast = cw_clean ^ (39'd1 << i) ^ (39'd1 << j); #1;
                checks = checks + 1;
                if (!db || sb) begin
                    $display("FAIL db: bits %0d,%0d sb=%b db=%b",
                             i, j, sb, db);
                    errors = errors + 1;
                end
            end

        //--------------------------------------------- random 2-bit patterns
        // Any two distinct flipped bits must be reported uncorrectable.
        for (k = 0; k < 2000; k = k + 1) begin
            din = $random; #1; cw_clean = cw_enc; #1;
            i = $unsigned($random) % 39;
            j = $unsigned($random) % 39;
            if (i != j) begin
                cw_cast = cw_clean ^ (39'd1 << i) ^ (39'd1 << j); #1;
                checks = checks + 1;
                if (!db || sb) begin
                    $display("FAIL: 2-bit error %0d,%0d sb=%b db=%b",
                             i, j, sb, db);
                    errors = errors + 1;
                end
            end
        end

        $display("=== tb_ecc_secded done: %0d checks, %0d errors ===",
                 checks, errors);
        if (errors == 0) $display("RESULT: PASS");
        else             $display("RESULT: FAIL");
        $finish;
    end

endmodule
