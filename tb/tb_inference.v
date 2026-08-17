`timescale 1ns / 1ps
//=============================================================================
// Testbench : tb_inference
//
// Streams the full held-out test set through the inference engine, compares
// every prediction against the one-hot ground truth, and reports:
//   * classification accuracy over the whole test set
//   * measured latency in clock cycles (start -> done)
//   * a per-class confusion summary
//
// Works unchanged for behavioural RTL and for a post-synthesis gate-level
// netlist (compile the netlist plus the library instead of rtl/inference.v).
//
// Data files expected in the simulation working directory:
//   images_data.txt  1593 lines x 256 chars, pixel 1 leftmost
//   labels_data.txt  1593 lines x  10 chars, class 0 leftmost (one-hot)
//   w12/w23/b12/b23_fixed_binary.txt
//
// NOTE ON THE TEST SPLIT
//   TEST_LO/TEST_HI must index the SAME held-out rows that MATLAB used.
//   Regenerate the vectors with matlab/gen_hw_vectors.m, which exports from
//   the randomised ordering (semeion_data_randomized.mat) so that rows
//   1100..1592 here are exactly the 493 images MATLAB scored.  Exporting from
//   the raw semeion.csv instead would test on digit-sorted rows that overlap
//   the training set and the accuracy would be meaningless.
//=============================================================================

module tb_inference;

    //-------------------------------------------------------------------------
    parameter integer N_IMG    = 1593;  // total rows in the data files
    parameter integer TEST_LO  = 1100;  // first test row (0-based)
    parameter integer TEST_HI  = 1592;  // last  test row (0-based)
    parameter integer CLK_NS   = 10;    // 100 MHz nominal
    // Weight serialisation order (see the header of rtl/inference.v).
    // These MUST match the RTL default of 1 (row-major) for the supplied
    // weight files; overriding them to 0 selects column-major and drops
    // accuracy to chance, which is how the ordering was determined.
    parameter integer W12_ROW_MAJOR = 1;
    parameter integer W23_ROW_MAJOR = 1;
    //-------------------------------------------------------------------------

    reg          clk = 1'b0;
    reg          rst_n = 1'b0;
    reg          start = 1'b0;
    reg  [255:0] image = 256'd0;
    wire [3:0]   digit;
    wire         done;
    wire         busy;

    // Device under test
    inference #(
        .W12_ROW_MAJOR (W12_ROW_MAJOR),
        .W23_ROW_MAJOR (W23_ROW_MAJOR)
    ) dut (
        .clk   (clk),
        .rst_n (rst_n),
        .start (start),
        .image (image),
        .digit (digit),
        .done  (done),
        .busy  (busy)
    );

    always #(CLK_NS/2) clk = ~clk;

    //-------------------------------------------------------------------------
    // Test vectors
    //-------------------------------------------------------------------------
    reg [255:0] img_mem [0:N_IMG-1];
    reg [9:0]   lbl_mem [0:N_IMG-1];

    integer n_total, n_correct, k, d;
    integer cyc_start, cyc_done, lat_min, lat_max, lat_sum, lat;
    integer cycle_count;
    integer per_class_total [0:9];
    integer per_class_hit   [0:9];
    integer truth, pred;
    real    accuracy;

    // free-running cycle counter used for latency measurement
    always @(posedge clk) cycle_count = cycle_count + 1;

    //-------------------------------------------------------------------------
    // One-hot -> integer.  Class 0 is written leftmost, so $readmemb places it
    // in bit 9:  class = 9 - bit_position.
    //-------------------------------------------------------------------------
    function [3:0] onehot_to_int;
        input [9:0] oh;
        integer b;
        begin
            onehot_to_int = 4'd0;
            for (b = 0; b < 10; b = b + 1)
                if (oh[b]) onehot_to_int = 9 - b;
        end
    endfunction

    //-------------------------------------------------------------------------
    task run_one(input integer row);
        begin
            image = img_mem[row];
            @(negedge clk);
            start = 1'b1;
            cyc_start = cycle_count;
            @(negedge clk);
            start = 1'b0;
            wait (done === 1'b1);
            cyc_done = cycle_count;
        end
    endtask

    //-------------------------------------------------------------------------
    initial begin
        cycle_count = 0;
        n_total = 0; n_correct = 0; lat_sum = 0;
        lat_min = 1000000; lat_max = 0;
        for (k = 0; k < 10; k = k + 1) begin
            per_class_total[k] = 0;
            per_class_hit[k]   = 0;
        end

        $readmemb("images_data.txt", img_mem);
        $readmemb("labels_data.txt", lbl_mem);

        // reset
        rst_n = 1'b0;
        repeat (5) @(posedge clk);
        rst_n = 1'b1;
        repeat (2) @(posedge clk);

        $display("========================================================");
        $display(" Semeion inference engine - full test-set run");
        $display(" Test rows            : %0d .. %0d", TEST_LO, TEST_HI);
        $display(" Clock period         : %0d ns (%0.1f MHz)",
                 CLK_NS, 1000.0/CLK_NS);
        $display("========================================================");

        for (k = TEST_LO; k <= TEST_HI; k = k + 1) begin
            run_one(k);

            truth = onehot_to_int(lbl_mem[k]);
            pred  = digit;
            lat   = cyc_done - cyc_start;

            n_total = n_total + 1;
            per_class_total[truth] = per_class_total[truth] + 1;
            if (pred == truth) begin
                n_correct = n_correct + 1;
                per_class_hit[truth] = per_class_hit[truth] + 1;
            end

            lat_sum = lat_sum + lat;
            if (lat < lat_min) lat_min = lat;
            if (lat > lat_max) lat_max = lat;

            // print the first ten so the log shows individual results
            if (k < TEST_LO + 10)
                $display("  img %4d : predicted %0d  truth %0d  %s  (%0d cycles)",
                         k, pred, truth, (pred==truth) ? "OK " : "MISS", lat);

            @(posedge clk);
        end

        $display("--------------------------------------------------------");
        $display(" Per-class accuracy");
        for (d = 0; d < 10; d = d + 1) begin
            if (per_class_total[d] > 0)
                $display("   digit %0d : %3d / %3d  = %6.2f %%", d,
                         per_class_hit[d], per_class_total[d],
                         100.0*per_class_hit[d]/per_class_total[d]);
        end

        accuracy = 100.0 * n_correct / n_total;
        $display("--------------------------------------------------------");
        $display(" Correct              : %0d / %0d", n_correct, n_total);
        $display(" TEST ACCURACY        : %0.2f %%", accuracy);
        $display(" Latency  min/avg/max : %0d / %0d / %0d cycles",
                 lat_min, lat_sum/n_total, lat_max);
        $display(" Latency (avg)        : %0.1f ns @ %0d ns period",
                 1.0*lat_sum/n_total*CLK_NS, CLK_NS);
        $display(" Throughput           : %0.1f classifications/s",
                 1.0e9 / (1.0*lat_sum/n_total*CLK_NS));
        $display("========================================================");

        if (n_correct == 0)
            $display(" *** FAIL: zero correct predictions - check that the weight and data files are in the sim directory.");

        $finish;
    end

    // safety net so a broken handshake cannot hang the regression
    initial begin
        #(CLK_NS * 1000 * 1000);
        $display(" *** TIMEOUT - simulation did not finish");
        $finish;
    end

endmodule
