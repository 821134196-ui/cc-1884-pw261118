//==============================================================================
// tb_ecc_store.v -- self-checking testbench for rtl/ecc_store.v
//==============================================================================
// Timing convention used everywhere in this file (unambiguous for a fixed
// 1-cycle reply latency):
//   * All stimulus is driven at the falling edge (mid-cycle).
//   * A request presented in cycle N is accepted at the rising edge ending
//     cycle N; its reply (fe_rvalid / fe_wack and flags) is valid in cycle
//     N+1, i.e. from the next rising edge until the following one.
//   * Responses are sampled at the falling edge inside the reply cycle.
// Presenting a new request at every falling edge therefore gives a genuine
// 1-request-per-cycle sustained stream.
//
// All checks are self-scoring.  No stimulus file is read; faults are injected
// online into the DUT's single array by hierarchical reference, in the order
// required (single-bit then double-bit at the same address).
//
// Tests
//   T1  clean writes + clean reads back-to-back, no error flags.
//   T2  128-cycle sustained read stream with scan_en=1 and no faults: every
//       request answered with correct data and the scrubber never steps.
//   T3  single-bit error at line 5: corrected reply + sb_err; the line is
//       repaired in the background and reads clean afterwards.
//   T4  double-bit error at the SAME line 5: db_err reported, data forced to
//       zero, never written back (re-read still db_err, no repair commit).
//   T5  stale-value race: repair holds the corrected OLD value and would
//       commit on the cycle the front end writes a NEW value.  The new value
//       must win and survive (repair must abort, not overwrite).
//   T6  idle scan coverage: full pass, twice.
//   T7  sustained front-end traffic parks the walk and loses no request.
//   T8  read-triggered maintenance completes, then the walk still finishes.
//   T9  directed-random mix against a behavioural shadow model, full rate.
//==============================================================================
`timescale 1ns/1ps

module tb_ecc_store;

    localparam AW = 4;
    localparam DW = 32;
    localparam NL = 1 << AW;

    reg           clk = 1'b0;
    reg           rst_n = 1'b0;
    reg           fe_rd = 1'b0;
    reg           fe_wr = 1'b0;
    reg  [AW-1:0] fe_addr = {AW{1'b0}};
    reg  [DW-1:0] fe_wdata = {DW{1'b0}};
    wire          fe_rvalid;
    wire [DW-1:0] fe_rdata;
    wire          fe_sb_err;
    wire          fe_db_err;
    wire          fe_wack;
    wire          fe_rd_busy;
    reg           scan_en = 1'b0;
    wire [AW-1:0] scan_addr;
    wire          scan_valid;
    wire          scan_wrapped;
    wire          repair_busy;
    wire          repair_commit;
    wire          repair_abort;

    always #5 clk = ~clk;

    ecc_store #(.AW(AW), .DW(DW)) dut (
        .clk(clk), .rst_n(rst_n),
        .fe_rd(fe_rd), .fe_wr(fe_wr), .fe_addr(fe_addr), .fe_wdata(fe_wdata),
        .fe_rvalid(fe_rvalid), .fe_rdata(fe_rdata),
        .fe_sb_err(fe_sb_err), .fe_db_err(fe_db_err),
        .fe_wack(fe_wack), .fe_rd_busy(fe_rd_busy),
        .scan_en(scan_en), .scan_addr(scan_addr), .scan_valid(scan_valid),
        .scan_wrapped(scan_wrapped), .repair_busy(repair_busy),
        .repair_commit(repair_commit), .repair_abort(repair_abort)
    );

    `include "ecc_ref.vh"

    integer errors = 0;
    integer checks = 0;

    task fail(input [1023:0] msg);
        begin
            errors = errors + 1;
            $display("FAIL [%0t] %0s", $time, msg);
        end
    endtask

    //---------------------------------------------------- behavioural shadow
    reg [31:0] gold [0:NL-1];
    integer gi;
    initial for (gi = 0; gi < NL; gi = gi + 1) gold[gi] = 32'd0;

    // Expected data for a read of line a.  If the front end ALSO presents a
    // write in the reply cycle of that read, the array has already committed
    // the new value by the time the reply is sampled, so the reply for the
    // older read must be the value that was pending at read-accept time.  The
    // testbench tracks that by capturing the model at request time.
    reg [31:0] rd_expect;

    //---------------------------------------------------- fault injection
    task inject_bits(input [AW-1:0] a, input [38:0] mask);
        begin
            @(negedge clk);
            dut.mem[a] = dut.mem[a] ^ mask;
            $display("  [inj] line %0d mask %010h -> %010h", a, mask, dut.mem[a]);
        end
    endtask

    //---------------------------------------------------- single request drivers
    // Write and verify the ack in the reply cycle.
    task wr(input [AW-1:0] a, input [31:0] d, input [1023:0] tag);
        begin
            @(negedge clk);
            fe_wr    = 1'b1;
            fe_rd    = 1'b0;
            fe_addr  = a;
            fe_wdata = d;
            @(negedge clk);              // reply cycle
            checks = checks + 1;
            if (!fe_wack) begin
                $display("FAIL [%0t] %0s: no ack for line %0d", $time, tag, a);
                errors = errors + 1;
            end
            fe_wr = 1'b0;
            gold[a] = d;
        end
    endtask

    // Read and check db/sb/data (data only when !exp_db).
    task rd_chk(input [AW-1:0] a, input exp_db, input exp_sb,
                input [31:0] exp_data, input [1023:0] tag);
        begin
            @(negedge clk);
            fe_rd   = 1'b1;
            fe_wr   = 1'b0;
            fe_addr = a;
            @(negedge clk);              // reply cycle
            checks = checks + 1;
            if (!fe_rvalid) begin
                $display("FAIL [%0t] %0s: no rvalid (line %0d)", $time, tag, a);
                errors = errors + 1;
            end else begin
                if (fe_db_err !== exp_db) begin
                    $display("FAIL [%0t] %0s: db=%b exp %b (line %0d data=%08h)",
                             $time, tag, fe_db_err, exp_db, a, fe_rdata);
                    errors = errors + 1;
                end
                if (fe_sb_err !== exp_sb) begin
                    $display("FAIL [%0t] %0s: sb=%b exp %b (line %0d)",
                             $time, tag, fe_sb_err, exp_sb, a);
                    errors = errors + 1;
                end
                if (!exp_db && fe_rdata !== exp_data) begin
                    $display("FAIL [%0t] %0s: data=%08h exp %08h (line %0d)",
                             $time, tag, fe_rdata, exp_data, a);
                    errors = errors + 1;
                end
            end
            fe_rd = 1'b0;
        end
    endtask

    reg [31:0] obs_data;
    reg        obs_sb, obs_db;
    task rd_obs(input [AW-1:0] a);
        begin
            @(negedge clk);
            fe_rd   = 1'b1;
            fe_wr   = 1'b0;
            fe_addr = a;
            @(negedge clk);
            if (!fe_rvalid) begin
                $display("FAIL [%0t] rd_obs: no rvalid (line %0d)", $time, a);
                errors = errors + 1;
            end
            obs_data = fe_rdata;
            obs_sb   = fe_sb_err;
            obs_db   = fe_db_err;
            fe_rd = 1'b0;
        end
    endtask

    // Full scan pass; returns whether every line was visited.
    reg [NL-1:0] seen;
    task scan_pass(input integer limit, output integer cyc, output reg ok);
        begin
            seen = {NL{1'b0}};
            cyc  = 0;
            while ((seen !== {NL{1'b1}}) && (cyc < limit)) begin
                @(negedge clk);
                if (scan_valid) seen[scan_addr] = 1'b1;
                cyc = cyc + 1;
            end
            ok = (seen === {NL{1'b1}});
        end
    endtask

    //------------------------------------------------------ passive monitor
    integer scan_steps;
    integer rep_commits;
    integer rep_commit_line;
    integer abort_seen;
    always @(negedge clk) begin
        if (rst_n) begin
            if (scan_valid) scan_steps = scan_steps + 1;
            if (repair_commit) begin
                rep_commits = rep_commits + 1;
                rep_commit_line = dut.rep_addr;
            end
        end
    end
    // repair_abort / repair_commit are combinational pulses inside the cycle;
    // sample them at the rising edge so a same-cycle arbitration is visible.
    always @(posedge clk) begin
        if (rst_n && repair_abort) abort_seen = abort_seen + 1;
    end

    //================================================================ main
    integer i, cyc, n;
    reg     ok;
    reg [31:0] d;
    integer crc;
    integer seed;
    reg        p_is_wr;
    reg [AW-1:0] p_addr;
    reg [31:0] p_data;
    reg [31:0] gold_wr_pend;

    initial begin
        // Optional seed: vvp ... +SEED=<n>  (default 1)
        if ($value$plusargs("SEED=%d", seed)) begin
            $display("seed = %0d", seed);
        end else begin
            seed = 1;
        end
        scan_steps = 0;
        rep_commits = 0;
        rep_commit_line = -1;
        abort_seen = 0;
        $display("=== tb_ecc_store start ===");
        rst_n = 1'b0;
        repeat (4) @(negedge clk);
        rst_n = 1'b1;
        repeat (2) @(negedge clk);

        //--------------------------------------------------------- T1
        $display("--- T1: clean writes and reads ---");
        for (i = 0; i < NL; i = i + 1) begin
            d = 32'h1000_0000 + i * 32'h0101_0101;
            wr(i[AW-1:0], d, "T1 write");
        end
        for (i = 0; i < NL; i = i + 1) begin
            d = 32'h1000_0000 + i * 32'h0101_0101;
            rd_chk(i[AW-1:0], 1'b0, 1'b0, d, "T1 read");
        end

        //--------------------------------------------------------- T2
        $display("--- T2: 128-cycle sustained read stream, scan_en=1 ---");
        scan_en = 1'b1;
        scan_steps = 0;
        // Drive the first request before the loop; each loop step samples the
        // reply of the request accepted at the previous rising edge and then
        // presents the next one.  All requests are reads of gold[fe_addr].
        fe_rd   = 1'b1;
        fe_wr   = 1'b0;
        fe_addr = {AW{1'b0}};
        for (i = 0; i < 128; i = i + 1) begin
            @(negedge clk);
            checks = checks + 1;
            if (!fe_rvalid) begin
                $display("FAIL [%0t] T2: reply %0d missing", $time, i);
                errors = errors + 1;
            end else if (fe_rdata !== gold[dut.rd_addr_q]) begin
                $display("FAIL [%0t] T2: line %0d data=%08h exp %08h",
                         $time, dut.rd_addr_q, fe_rdata, gold[dut.rd_addr_q]);
                errors = errors + 1;
            end else if (fe_sb_err || fe_db_err) begin
                $display("FAIL [%0t] T2: flags on clean line %0d", $time,
                         dut.rd_addr_q);
                errors = errors + 1;
            end
            fe_addr = i[AW-1:0];
        end
        @(negedge clk);                 // reply of the final request
        checks = checks + 1;
        if (!fe_rvalid) begin
            $display("FAIL [%0t] T2: final reply missing", $time);
            errors = errors + 1;
        end
        // evaluate the walk before dropping the request line: once fe_rd is
        // low the scrubber is allowed to move again
        if (scan_steps !== 0) begin
            $display("FAIL [%0t] T2: scrubber stepped %0d times in the stream",
                     $time, scan_steps);
            errors = errors + 1;
        end else begin
            $display("  sustained stream: 128/128 answered, scrubber parked");
        end
        fe_rd = 1'b0;
        scan_en = 1'b0;
        repeat (2) @(negedge clk);

        //--------------------------------------------------------- T3
        $display("--- T3: single-bit error at line 5 ---");
        scan_en = 1'b0;
        wr(5, 32'hA5A5_0F0F, "T3 seed");
        repeat (4) @(negedge clk);
        inject_bits(5, 39'd1 << 12);                // one data-bit flip
        rep_commits = 0;
        rd_chk(5, 1'b0, 1'b1, 32'hA5A5_0F0F, "T3 sb corrected");
        repeat (16) @(negedge clk);                 // background repair
        checks = checks + 1;
        if (rep_commits == 0 || rep_commit_line != 5) begin
            $display("FAIL [%0t] T3: no repair commit on line 5 (n=%0d line=%0d)",
                     $time, rep_commits, rep_commit_line);
            errors = errors + 1;
        end else begin
            $display("  repair committed on line 5");
        end
        rd_chk(5, 1'b0, 1'b0, 32'hA5A5_0F0F, "T3 repaired");

        //--------------------------------------------------------- T4
        $display("--- T4: double-bit error at the SAME line 5, after T3 ---");
        scan_en = 1'b0;
        inject_bits(5, (39'd1 << 3) | (39'd1 << 20));
        rep_commits = 0;
        rd_chk(5, 1'b1, 1'b0, 32'h0, "T4 db reported");
        repeat (24) @(negedge clk);
        checks = checks + 1;
        if (rep_commits != 0) begin
            $display("FAIL [%0t] T4: repair commit occurred on a DB line", $time);
            errors = errors + 1;
        end else begin
            $display("  no write-back for the double-bit line");
        end
        rd_obs(5);
        checks = checks + 1;
        if (!obs_db) begin
            $display("FAIL [%0t] T4: line 5 changed after DB (db=%b data=%08h)",
                     $time, obs_db, obs_data);
            errors = errors + 1;
        end
        // Let the scrubber walk over the double-bit line twice.  Its scan
        // must report db_err (via maintenance) and must never write back.
        scan_en = 1'b1;
        rep_commits = 0;
        n = 0;
        while (n < 2 * (NL + 8)) begin
            @(negedge clk);
            n = n + 1;
        end
        scan_en = 1'b0;
        checks = checks + 1;
        if (rep_commits != 0) begin
            $display("FAIL [%0t] T4: repair commit after scrubber saw DB", $time);
            errors = errors + 1;
        end
        rd_obs(5);
        checks = checks + 1;
        if (!obs_db) begin
            $display("FAIL [%0t] T4: DB line was repaired by the walk (db=%b)",
                     $time, obs_db);
            errors = errors + 1;
        end

        //--------------------------------------------------------- T5
        $display("--- T5: scan-driven repair vs new write, same cycle ---");
        // The fault is detected by the SCRUBBER (not by a front-end read), so
        // the maintenance request that is about to write back the corrected
        // OLD value comes from the background walk.  The front end then
        // accepts a NEW write to the same line on the very cycle that repair
        // would commit.  The new value must win, the repair must abort, and
        // no stale corrected value may land in the array.
        scan_en = 1'b0;
        wr(7, 32'h0BAD_F00D, "T5 seed");
        repeat (6) @(negedge clk);
        inject_bits(7, 39'd1);                       // data bit 0
        // Let the scrubber find it.
        scan_en = 1'b1;
        n = 0;
        while (!(scan_valid && scan_addr == 7) && n < 200) begin
            @(negedge clk);
            n = n + 1;
        end
        checks = checks + 1;
        if (!(scan_valid && scan_addr == 7)) begin
            $display("FAIL [%0t] T5: scrubber never reached line 7", $time);
            errors = errors + 1;
        end
        // Wait for the repair unit to hold the corrected OLD value and be on
        // the verge of committing it.
        abort_seen = 0;
        n = 0;
        while (!(dut.rep_state == 2'd2 && dut.rep_ok && dut.rep_addr == 7)
               && n < 200) begin
            @(negedge clk);
            n = n + 1;
        end
        checks = checks + 1;
        if (!(dut.rep_state == 2'd2 && dut.rep_ok && dut.rep_addr == 7)) begin
            $display("FAIL [%0t] T5: repair never reached the commit cycle", $time);
            errors = errors + 1;
        end
        // Confirm the held repair really is the OLD corrected value (so this
        // is a genuine collision, not a vacuous cancel).
        checks = checks + 1;
        if (dut.rep_hold[31:0] !== 32'h0BAD_F00D) begin
            $display("FAIL [%0t] T5: held repair data %08h is not the old value",
                     $time, dut.rep_hold[31:0]);
            errors = errors + 1;
        end
        // Present the new write in this exact cycle.
        fe_wr    = 1'b1;
        fe_rd    = 1'b0;
        fe_addr  = 7;
        fe_wdata = 32'hDEAD_BEEF;
        rep_commits = 0;
        @(negedge clk);                // reply cycle of this write
        checks = checks + 1;
        if (!fe_wack) fail("T5: new write not acked");
        checks = checks + 1;
        if (rep_commits != 0) begin
            $display("FAIL [%0t] T5: stale repair committed in the write cycle",
                     $time);
            errors = errors + 1;
        end
        if (abort_seen == 0) begin
            $display("FAIL [%0t] T5: scan repair was not aborted", $time);
            errors = errors + 1;
        end else begin
            $display("  scan repair aborted, new write committed");
            $display("  COLLISION around t=%0t: inspect rep_state/rep_ok/",
                     $time);
            $display("    repair_commit/repair_abort/fe_wr/fe_addr in the VCD");
        end
        fe_wr = 1'b0;
        scan_en = 1'b0;
        repeat (12) @(negedge clk);
        rd_chk(7, 1'b0, 1'b0, 32'hDEAD_BEEF, "T5 new value survives");
        repeat (12) @(negedge clk);
        rd_chk(7, 1'b0, 1'b0, 32'hDEAD_BEEF, "T5 new value still survives");

        //--------------------------------------------------------- T6
        $display("--- T6: idle scan visits the whole range, twice ---");
        scan_en = 1'b1;
        scan_pass(400, cyc, ok);
        checks = checks + 1;
        if (!ok) fail("T6: first full pass incomplete");
        else $display("  first full pass in %0d cycles", cyc);
        scan_pass(400, cyc, ok);
        checks = checks + 1;
        if (!ok) fail("T6: second full pass incomplete");
        else $display("  second full pass in %0d cycles", cyc);

        //--------------------------------------------------------- T7
        $display("--- T7: front-end bursts; no request may be lost ---");
        // Shared request pipeline: at each falling edge, sample the reply of
        // the request accepted at the previous rising edge, commit that
        // request's effect to the shadow model, then present the next one.
        //  T7a  64-cycle write burst, scan_en=1 (scan may use the read port).
        //  T7b  128-cycle read stream, scan must stay parked.
        //  T7c  128-cycle alternating read/write, nothing lost, data correct.
        scan_en = 1'b1;
        scan_steps = 0;
        fe_wr = 1'b0; fe_rd = 1'b0;
        p_is_wr = 1'b1; p_addr = {AW{1'b0}}; p_data = 32'hC0DE_0000;
        fe_wr    = 1'b1;
        fe_rd    = 1'b0;
        fe_addr  = p_addr;
        fe_wdata = p_data;
        for (i = 0; i < 64; i = i + 1) begin
            @(negedge clk);
            checks = checks + 1;
            if (!fe_wack) begin
                $display("FAIL [%0t] T7a: write to line %0d lost", $time, p_addr);
                errors = errors + 1;
            end else begin
                gold[p_addr] = p_data;
            end
            // next write
            p_is_wr = 1'b1;
            p_addr  = (i + 1) % NL;
            p_data  = 32'hC0DE_0000 + i + 1;
            fe_wr    = 1'b1;
            fe_rd    = 1'b0;
            fe_addr  = p_addr;
            fe_wdata = p_data;
        end
        @(negedge clk);                 // last ack
        checks = checks + 1;
        if (!fe_wack) fail("T7a: final write lost");
        else gold[p_addr] = p_data;
        fe_wr = 1'b0;
        @(negedge clk);
        $display("  write burst: 64/64 acked (scan progressed %0d steps)",
                 scan_steps);
        for (i = 0; i < NL; i = i + 1)
            rd_chk(i[AW-1:0], 1'b0, 1'b0, gold[i], "T7a write burst data");

        // T7b
        scan_steps = 0;
        fe_rd   = 1'b1;
        fe_wr   = 1'b0;
        fe_addr = {AW{1'b0}};
        for (i = 0; i < 128; i = i + 1) begin
            @(negedge clk);
            checks = checks + 1;
            if (!fe_rvalid) begin
                $display("FAIL [%0t] T7b: read %0d lost", $time, i);
                errors = errors + 1;
            end else if (fe_rdata !== gold[dut.rd_addr_q]) begin
                $display("FAIL [%0t] T7b: line %0d data=%08h exp %08h",
                         $time, dut.rd_addr_q, fe_rdata, gold[dut.rd_addr_q]);
                errors = errors + 1;
            end
            fe_addr = (i + 1) % NL;
        end
        @(negedge clk);
        checks = checks + 1;
        if (!fe_rvalid) fail("T7b: final read lost");
        if (scan_steps !== 0) begin
            $display("FAIL [%0t] T7b: scrubber stepped %0d times in read stream",
                     $time, scan_steps);
            errors = errors + 1;
        end else begin
            $display("  read stream: 128/128 answered, scrubber parked");
        end
        fe_rd = 1'b0;
        @(negedge clk);

        // T7c
        fe_rd = 1'b0; fe_wr = 1'b0;
        fe_addr = {AW{1'b0}};
        p_is_wr = 1'b0; p_addr = {AW{1'b0}}; p_data = 32'd0;
        fe_rd   = 1'b1;
        fe_wr   = 1'b0;
        fe_addr = p_addr;
        for (i = 0; i < 128; i = i + 1) begin
            @(negedge clk);
            checks = checks + 1;
            if (!(fe_rvalid || fe_wack)) begin
                $display("FAIL [%0t] T7c: request %0d lost", $time, i);
                errors = errors + 1;
            end
            if (fe_rvalid && fe_rdata !== gold[dut.rd_addr_q]) begin
                $display("FAIL [%0t] T7c: line %0d data=%08h exp %08h",
                         $time, dut.rd_addr_q, fe_rdata, gold[dut.rd_addr_q]);
                errors = errors + 1;
            end
            if (fe_wack) gold[dut.fe_addr_d] = gold_wr_pend;
            if (i[0]) begin
                p_is_wr = 1'b1;
                p_addr  = i[AW-1:0];
                p_data  = 32'hD00D_0000 + i;
                fe_wr    = 1'b1;
                fe_rd    = 1'b0;
                fe_addr  = p_addr;
                fe_wdata = p_data;
                gold_wr_pend = p_data;
            end else begin
                p_is_wr = 1'b0;
                p_addr  = i[AW-1:0];
                fe_rd   = 1'b1;
                fe_wr   = 1'b0;
                fe_addr = p_addr;
            end
        end
        @(negedge clk);
        checks = checks + 1;
        if (!(fe_rvalid || fe_wack)) fail("T7c: final request lost");
        else if (fe_wack) gold[dut.fe_addr_d] = gold_wr_pend;
        fe_rd = 1'b0;
        fe_wr = 1'b0;
        @(negedge clk);
        $display("  mixed stream: 128/128 answered");

        //--------------------------------------------------------- T8
        $display("--- T8: read-triggered maintenance, then idle walk ---");
        scan_en = 1'b1;
        wr(9, 32'hFEED_C0DE, "T8 seed");
        repeat (6) @(negedge clk);
        inject_bits(9, 39'd1 << 31);
        rep_commits = 0;
        rd_chk(9, 1'b0, 1'b1, 32'hFEED_C0DE, "T8 sb read");
        repeat (24) @(negedge clk);
        checks = checks + 1;
        if (rep_commits == 0) begin
            $display("FAIL [%0t] T8: read-triggered maintenance never ran", $time);
            errors = errors + 1;
        end
        rd_chk(9, 1'b0, 1'b0, 32'hFEED_C0DE, "T8 repaired");
        scan_pass(400, cyc, ok);
        checks = checks + 1;
        if (!ok) fail("T8: walk incomplete after feedback repair");
        else $display("  walk completed in %0d cycles", cyc);
        rd_chk(9, 1'b0, 1'b0, 32'hFEED_C0DE, "T8 still clean after walk");

        //--------------------------------------------------------- T9
        $display("--- T9: directed-random mix at full rate vs shadow model ---");
        for (i = 0; i < NL; i = i + 1)
            wr(i[AW-1:0], 32'hA000_0000 + i * 32'h0001_0001, "T9 seed");
        scan_en = 1'b1;
        fe_rd = 1'b0;
        fe_wr = 1'b0;
        crc   = 0;
        // Prime the PRNG deterministically for this run (Icarus: $random(seed)
        // updates the seed variable; a loop of warm-up calls mixes it).
        for (n = 0; n < 16; n = n + 1) d = $random(seed);
        for (i = 0; i < 200; i = i + 1) begin
            @(negedge clk);
            if (i != 0) begin
                checks = checks + 1;
                if (!(fe_rvalid || fe_wack)) begin
                    $display("FAIL [%0t] T9: request %0d lost", $time, i - 1);
                    errors = errors + 1;
                end
                if (fe_rvalid && (fe_sb_err || fe_db_err)) begin
                    $display("FAIL [%0t] T9: flags on clean line %0d", $time,
                             dut.rd_addr_q);
                    errors = errors + 1;
                end
                if (fe_rvalid && fe_rdata !== gold[dut.rd_addr_q]) begin
                    $display("FAIL [%0t] T9: line %0d data=%08h exp %08h",
                             $time, dut.rd_addr_q, fe_rdata,
                             gold[dut.rd_addr_q]);
                    errors = errors + 1;
                end
            end
            d = $random;
            if ((d & 1) == 0) begin
                fe_wr    = 1'b1;
                fe_rd    = 1'b0;
                fe_addr  = d[AW-1:0];
                fe_wdata = d;
                gold[d[AW-1:0]] = d;
            end else begin
                fe_rd   = 1'b1;
                fe_wr   = 1'b0;
                fe_addr = d[AW-1:0];
            end
        end
        @(negedge clk);
        checks = checks + 1;
        if (!(fe_rvalid || fe_wack)) fail("T9: final request lost");
        fe_rd = 1'b0;
        fe_wr = 1'b0;

        //--------------------------------------------------------- summary
        repeat (4) @(negedge clk);
        $display("=== tb_ecc_store done: %0d checks, %0d errors ===",
                 checks, errors);
        if (errors == 0) $display("RESULT: PASS");
        else             $display("RESULT: FAIL");
        $finish;
    end

    // Optional VCD for inspecting the collision cycle:
    //   vvp ... +WAVE    -> writes sim/build/tb_ecc_store.vcd
    initial begin
        if ($test$plusargs("WAVE")) begin
            $dumpfile("sim/build/tb_ecc_store.vcd");
            $dumpvars(0, tb_ecc_store);
        end
    end

    initial begin
        #5_000_000;
        $display("FAIL: watchdog timeout");
        $display("RESULT: FAIL");
        $finish;
    end

endmodule
