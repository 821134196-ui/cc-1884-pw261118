//------------------------------------------------------------------------------
// ecc_store.v -- one ECC-protected store, front-end port + background scrubber
//------------------------------------------------------------------------------
// Storage
//   A single 16 x 39 codeword array (mem) plus a 16-bit pending-repair vector.
//   No shadow copy.  The array has one write port and one registered read
//   port (address in cycle N -> data in cycle N+1).
//
// Front end
//   fe_rd / fe_wr : one request per cycle (never both).  Every presented
//                   request is accepted; background work never back-pressures
//                   or drops it.  Back-to-back requests sustain 1/cycle.
//   fe_rvalid     : reply for the read accepted in the previous cycle.
//   fe_rdata      : corrected data; forced to zero when fe_db_err is set.
//   fe_sb_err     : the read saw a single-bit error (data was corrected).
//   fe_db_err     : the read saw a double-bit error (data NOT correctable).
//   fe_wack       : the write accepted in the previous cycle committed.
//   fe_rd_busy    : advisory, high in the reply cycle of a read.
//
// Scrubber
//   scan_en       : walk enable (level).
//   scan_valid    : a scan read of scan_addr was issued this cycle.
//   scan_addr     : line being walked.
//   scan_wrapped  : one-cycle pulse on the step that reads line 15.
//   A scan step needs the registered read port, so it is issued only in a
//   cycle with no front-end read and no repair cycle.  A front-end write does
//   not block it (separate write port).  Sustained front-end reads park the
//   walk (allowed); any idle run lets it advance, and 16+ idle cycles finish
//   a full pass.
//
// Repair / write-back (the collision case)
//   * A single-bit error seen by a front-end read OR by a scrubber read sets
//     pend[line].  A dedicated repair FSM then reads the line, corrects and
//     re-encodes it, holds that fresh codeword, and writes it back.
//   * Stale-value guard, two independent mechanisms:
//       (a) the held codeword is tagged with the raw line contents it was
//           derived from (rep_raw).  At commit the array is re-read and
//           compared; any change commits nothing (rep_stale);
//       (b) the write port is arbitrated front-end-first in the commit cycle,
//           and a front-end write to the repair target aborts the hold
//           (rep_kill / repair_abort).
//     The directed test forces the scrubber-driven repair to be committing
//     on the exact cycle a new write to the same line is accepted; the new
//     value always wins and the stale corrected value is never written.
//   * Double-bit errors are reported and are NEVER written back.  A line that
//     was queued by a single-bit hit and is double-bit at commit time drops
//     its pending bit and is left untouched (the re-read comparison plus the
//     re-decode both block the write).
//
// Latches
//   Every combinational block fully assigns its outputs.  The always @* blocks
//   are the pending set/clear decode, the lowest-set-line priority encoder and
//   the repair-target re-decode; none can latch.  Checked by yosys in syn/
//   (select -assert-none t:$dlatch).
//------------------------------------------------------------------------------
`default_nettype none

module ecc_store #(
    parameter AW = 4,
    parameter DW = 32
) (
    input  wire          clk,
    input  wire          rst_n,

    // front-end port
    input  wire          fe_rd,
    input  wire          fe_wr,
    input  wire [AW-1:0] fe_addr,
    input  wire [DW-1:0] fe_wdata,
    output wire          fe_rvalid,
    output wire [DW-1:0] fe_rdata,
    output wire          fe_sb_err,
    output wire          fe_db_err,
    output wire          fe_wack,
    output wire          fe_rd_busy,

    // background scrubber / repair status
    input  wire          scan_en,
    output wire [AW-1:0] scan_addr,
    output wire          scan_valid,
    output wire          scan_wrapped,
    output wire          repair_busy,
    output wire          repair_commit,
    output wire          repair_abort
);

    localparam NL = (1 << AW);

    //================================================================== storage
    reg [38:0]   mem [0:NL-1];
    reg [NL-1:0] pend;

    // Array contents start as valid codewords for data 0.  The pending vector
    // is reset synchronously by rst_n only (no initial driver on a flop).
    integer i;
    initial begin
        for (i = 0; i < NL; i = i + 1) mem[i] = 39'd0;
    end

    //=============================================================== encoders
    wire [38:0] fe_cw_new;
    ecc_secded_enc u_fe_enc (
        .data(fe_wdata),
        .cw  (fe_cw_new)
    );

    //=========================================================== repair state
    localparam S_IDLE   = 2'd0;
    localparam S_REP_RD = 2'd1;   // registered read of the repair target
    localparam S_REP_WR = 2'd2;   // held codeword waiting for the write port

    reg  [1:0]    rep_state;
    reg  [AW-1:0] rep_addr;
    reg  [38:0]   rep_hold;      // corrected, freshly encoded codeword
    reg  [38:0]   rep_raw;       // raw codeword as read; stale-value guard
    reg           rep_ok;

    wire wb_req = |pend;

    // Lowest set pending line.
    reg  [AW-1:0] wb_addr_r;
    integer k;
    always @* begin
        wb_addr_r = {AW{1'b0}};
        for (k = NL-1; k >= 0; k = k - 1)
            if (pend[k]) wb_addr_r = k[AW-1:0];
    end
    wire [AW-1:0] wb_addr = wb_addr_r;

    // A repair read is issued only if the chosen line is not written by the
    // front end this cycle (that write supersedes the repair).
    wire rep_issue  = (rep_state == S_IDLE) && wb_req && !fe_rd &&
                      !(fe_wr && (fe_addr == wb_addr));
    wire scan_issue = scan_en && !fe_rd && !rep_issue && (rep_state == S_IDLE);

    //======================================================== shared read port
    wire [AW-1:0] rd_addr = fe_rd     ? fe_addr  :
                            rep_issue ? wb_addr  :
                                        scan_addr;
    wire          rd_en   = fe_rd | rep_issue | scan_issue;

    reg  [38:0]   rd_data;
    reg           rd_valid;
    reg           rd_is_fe, rd_is_rep, rd_is_scan;
    reg  [AW-1:0] rd_addr_q;

    always @(posedge clk) begin
        if (rd_en) begin
            rd_data    <= mem[rd_addr];
            rd_is_fe   <= fe_rd;
            rd_is_rep  <= rep_issue;
            rd_is_scan <= scan_issue;
            rd_addr_q  <= rd_addr;
        end
        rd_valid <= rd_en;
    end

    wire [31:0] dec_data;
    wire        dec_sb, dec_db;
    ecc_secded_dec u_rd_dec (
        .cw      (rd_data),
        .data_out(dec_data),
        .sb_err  (dec_sb),
        .db_err  (dec_db)
    );
    wire [38:0] dec_cw_fresh;
    ecc_secded_enc u_rd_enc (
        .data(dec_data),
        .cw  (dec_cw_fresh)
    );

    //=========================================================== scan pointer
    reg  [AW-1:0] scan_ptr;
    assign scan_addr    = scan_ptr;
    assign scan_valid   = scan_issue;
    assign scan_wrapped = scan_issue && (scan_ptr == NL-1);

    //====================================================== repair write port
    // The commit is guarded against BOTH failure modes at once:
    //   stale value : mem[rep_addr] no longer equals the raw codeword the
    //                 repair read (the front end wrote the line in between).
    //                 Compare the array slice to the captured raw value; any
    //                 change invalidates the held repair.  A front-end write
    //                 in the commit cycle itself is arbitrated front-end-first.
    //   double-bit  : the current array line now decodes as uncorrectable.
    wire [38:0] rchk_q = mem[rep_addr];
    wire        rchk_db;
    ecc_secded_dec u_chk_dec (
        .cw     (rchk_q),
        .data_out(),
        .sb_err (),
        .db_err (rchk_db)
    );
    wire rep_stale = (rchk_q !== rep_raw);

    wire rep_wr_req = (rep_state == S_REP_WR) && rep_ok && !rep_stale &&
                      !rchk_db && !fe_wr;   // never write a double-bit line
    wire wr_fe_sel  = fe_wr;
    wire wr_en      = fe_wr | rep_wr_req;
    wire [AW-1:0] wr_addr = wr_fe_sel ? fe_addr : rep_addr;
    wire [38:0]   wr_data = wr_fe_sel ? fe_cw_new : rep_hold;

    wire rep_commit = rep_wr_req && !fe_wr && !rchk_db;
    wire rep_abort  = (rep_state == S_REP_WR) &&
                      ((fe_wr && (fe_addr == rep_addr)) ||
                       (!fe_wr && (rchk_db || rep_stale)));

    assign repair_busy   = (rep_state != S_IDLE);
    assign repair_commit = rep_commit;
    assign repair_abort  = rep_abort;

    always @(posedge clk) begin
        if (wr_en)
            mem[wr_addr] <= wr_data;
    end

    //========================================================= pending vector
    // A write to a line in the same cycle its error report is consumed means
    // the observation is already superseded; do not queue a repair for it.
    wire fe_wr_same_line  = fe_wr   && (fe_addr   == rd_addr_q);
    wire fe_wr_same_line_d = fe_wr_d && (fe_addr_d == rd_addr_q);

    reg [NL-1:0] pset, pclr;
    always @* begin
        pset = {NL{1'b0}};
        pclr = {NL{1'b0}};
        if (rd_valid && rd_is_fe   && dec_sb && !fe_wr_same_line)
            pset[rd_addr_q] = 1'b1;
        if (rd_valid && rd_is_scan && dec_sb && !fe_wr_same_line &&
            !fe_wr_same_line_d)
            pset[rd_addr_q] = 1'b1;
        if (fe_wr)                            pclr[fe_addr]    = 1'b1;
        if (rd_valid && rd_is_fe   && dec_db) pclr[rd_addr_q] = 1'b1;
        if (rd_valid && rd_is_scan && dec_db) pclr[rd_addr_q] = 1'b1;
        if (rd_valid && rd_is_rep  && dec_db) pclr[rd_addr_q] = 1'b1;
        if (rep_commit)                       pclr[rep_addr]   = 1'b1;
    end
    always @(posedge clk) begin
        if (!rst_n) pend <= {NL{1'b0}};
        else        pend <= (pend | pset) & ~pclr;
    end

    //===================================================== front-end replies
    // The reply is combinational from the registered read observation, so a
    // request presented at cycle N is answered during cycle N+1 (one request
    // per cycle sustained).  A double-bit reply forces data to zero because
    // the stored data word cannot be trusted.
    reg          fe_wr_d;
    reg [AW-1:0] fe_addr_d;

    assign fe_wack    = fe_wr_d;
    assign fe_rd_busy = rd_valid && rd_is_fe;
    assign fe_rvalid  = rd_valid && rd_is_fe;
    assign fe_rdata   = (rd_valid && rd_is_fe && dec_db) ? {DW{1'b0}} : dec_data;
    assign fe_sb_err  = rd_valid && rd_is_fe && dec_sb;
    assign fe_db_err  = rd_valid && rd_is_fe && dec_db;

    always @(posedge clk) begin
        if (!rst_n) begin
            fe_wr_d   <= 1'b0;
            fe_addr_d <= {AW{1'b0}};
        end else begin
            fe_wr_d   <= fe_wr;
            fe_addr_d <= fe_addr;
        end
    end

    //------------------------------------------------------ repair FSM
    // A front-end write to the repair target after the repair read makes the
    // held codeword stale.  rep_stale (array != raw) catches any such write
    // that committed in an earlier cycle; rep_kill catches one presented in
    // the current cycle.  Either way the hold is dropped, never written.
    wire rep_kill = (fe_wr && (fe_addr == rep_addr)) ||
                    (fe_wr_d && (fe_addr_d == rep_addr));

    always @(posedge clk) begin
        if (!rst_n) begin
            rep_state <= S_IDLE;
            rep_addr  <= {AW{1'b0}};
            rep_hold  <= 39'd0;
            rep_raw   <= 39'd0;
            rep_ok    <= 1'b0;
            scan_ptr  <= {AW{1'b0}};
        end else begin
            if (rd_valid && rd_is_scan)
                scan_ptr <= (rd_addr_q == NL-1) ? {AW{1'b0}} : rd_addr_q + 1'b1;

            case (rep_state)
                S_IDLE: begin
                    if (rep_issue) begin
                        rep_addr  <= wb_addr;
                        rep_state <= S_REP_RD;
                        rep_ok    <= 1'b1;
                    end
                end
                S_REP_RD: begin
                    if (rd_valid && rd_is_rep) begin
                        if (dec_db || rep_kill) begin
                            rep_ok    <= 1'b0;
                            rep_state <= S_IDLE;
                        end else begin
                            rep_hold  <= dec_cw_fresh;
                            rep_raw   <= rd_data;
                            rep_ok    <= 1'b1;
                            rep_state <= S_REP_WR;
                        end
                    end else if (rep_kill) begin
                        rep_ok    <= 1'b0;
                        rep_state <= S_IDLE;
                    end
                end
                S_REP_WR: begin
                    if (!rep_ok) begin
                        rep_state <= S_IDLE;
                    end else if (fe_wr && (fe_addr == rep_addr)) begin
                        // front end takes the port for the repair target:
                        // abandon the held value, never write it
                        rep_ok    <= 1'b0;
                        rep_state <= S_IDLE;
                    end else if (fe_wr) begin
                        // port busy with another line: keep the hold and retry;
                        // the stale tag is rechecked on every retry cycle
                        rep_state <= S_REP_WR;
                    end else if (rchk_db || rep_stale) begin
                        rep_ok    <= 1'b0;
                        rep_state <= S_IDLE;
                    end else begin
                        // committed: the write below takes the fresh codeword
                        rep_ok    <= 1'b0;
                        rep_state <= S_IDLE;
                    end
                end
                default: rep_state <= S_IDLE;
            endcase
        end
    end

endmodule

`default_nettype wire
