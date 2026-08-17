`timescale 1ns / 1ps
//=============================================================================
// Module      : basys3_top
// Board       : Digilent Basys 3  (Artix-7  xc7a35tcpg236-1)
//
// Demonstration wrapper around the inference engine.
//
//   The engine itself takes a 256-bit image bus, which cannot be brought out
//   to pins.  This wrapper stores the Semeion dataset in on-chip ROM, selects
//   an image with the slide switches, runs a classification and shows the
//   result on the seven-segment display.
//
// Controls
//   sw[10:0]  image index 0..1592
//   sw[15]    0 = manual mode, 1 = auto-sweep the whole dataset
//   btnC      start a classification (manual mode)
//   btnU      reset
//
// Display -- manual mode        an3   an2   an1   an0
//                               idx_h idx_l truth pred
//
// Display -- auto-sweep mode    running count of correct classifications,
//                               in hex across all four digits.  A complete
//                               sweep should settle at 0x5E4 = 1508 correct
//                               out of 1593, which is the 94.66 % measured in
//                               RTL simulation.
//
// LEDs
//   led[0]    busy
//   led[1]    last prediction matched the label
//   led[15]   auto-sweep finished
//=============================================================================

module basys3_top #(
    parameter integer N_IMG = 1593
)(
    input  wire        clk,          // 100 MHz, pin W5
    input  wire [15:0] sw,
    input  wire        btnC,
    input  wire        btnU,
    output reg  [15:0] led,
    output reg  [6:0]  seg,
    output wire        dp,
    output reg  [3:0]  an
);

    //-------------------------------------------------------------------------
    // Dataset ROMs.  Vivado infers block RAM from these; 1593 x 256 bits is
    // ~408 kbit, about 22 % of the 35T's 1800 kbit of BRAM.
    //-------------------------------------------------------------------------
    (* rom_style = "block" *) reg [255:0] img_rom [0:N_IMG-1];
    (* rom_style = "block" *) reg [9:0]   lbl_rom [0:N_IMG-1];

    initial begin
        $readmemb("images_data.txt", img_rom);
        $readmemb("labels_data.txt", lbl_rom);
    end

    //-------------------------------------------------------------------------
    // Core clock: 100 MHz / 2 = 50 MHz
    //
    // The engine closes at 98.1 MHz (post-route WNS -0.194 ns, 8 failing
    // endpoints against the board's 100 MHz oscillator). Vivado will still
    // emit a bitstream with setup violations, so running the core directly
    // from clk would produce a demonstration that appears to work but is not
    // timing-clean. Halving the clock gives ~10 ns of slack and costs only
    // throughput: 290 cycles at 50 MHz is 5.8 us per classification, still
    // ~172 000 classifications/s.
    //-------------------------------------------------------------------------
    reg clk_div = 1'b0;
    always @(posedge clk) clk_div <= ~clk_div;

    wire clk_core;
    BUFG u_bufg_core (.I(clk_div), .O(clk_core));

    //-------------------------------------------------------------------------
    // Reset and button conditioning
    //-------------------------------------------------------------------------
    reg [2:0] rst_sync;
    always @(posedge clk_core) rst_sync <= {rst_sync[1:0], btnU};
    wire rst_n = ~rst_sync[2];

    // ~10 ms debounce on btnC, then a one-cycle rising-edge pulse
    reg [19:0] db_cnt;
    reg        btn_db, btn_db_q;
    always @(posedge clk_core) begin
        if (!rst_n) begin
            db_cnt <= 20'd0; btn_db <= 1'b0; btn_db_q <= 1'b0;
        end else begin
            if (btnC != btn_db) begin
                db_cnt <= db_cnt + 20'd1;
                if (db_cnt == 20'd999_999) begin
                    btn_db <= btnC;
                    db_cnt <= 20'd0;
                end
            end else begin
                db_cnt <= 20'd0;
            end
            btn_db_q <= btn_db;
        end
    end
    wire btn_rise = btn_db & ~btn_db_q;

    //-------------------------------------------------------------------------
    // Image index / sequencing
    //-------------------------------------------------------------------------
    wire        auto_mode = sw[15];

    reg  [10:0] idx;
    reg  [10:0] correct_cnt;
    reg         sweep_done;
    reg         start;

    wire [3:0]  pred;
    wire        done, busy;

    reg  [255:0] image_r;
    reg  [9:0]   label_r;

    // one-hot label -> integer (class 0 is written leftmost, so it lands in
    // bit 9 after $readmemb: class = 9 - bit position)
    function [3:0] onehot_to_int;
        input [9:0] oh;
        integer b;
        begin
            onehot_to_int = 4'd0;
            for (b = 0; b < 10; b = b + 1)
                if (oh[b]) onehot_to_int = 9 - b;
        end
    endfunction

    wire [3:0] truth = onehot_to_int(label_r);
    reg  [3:0] pred_r;
    reg        match_r;

    localparam [1:0] M_IDLE = 2'd0, M_FETCH = 2'd1, M_RUN = 2'd2, M_NEXT = 2'd3;
    reg [1:0] mstate;

    always @(posedge clk_core) begin
        if (!rst_n) begin
            mstate      <= M_IDLE;
            idx         <= 11'd0;
            correct_cnt <= 11'd0;
            sweep_done  <= 1'b0;
            start       <= 1'b0;
            pred_r      <= 4'd0;
            match_r     <= 1'b0;
        end else begin
            start <= 1'b0;

            case (mstate)

            M_IDLE: begin
                if (auto_mode && !sweep_done) begin
                    idx    <= 11'd0;
                    correct_cnt <= 11'd0;
                    mstate <= M_FETCH;
                end else if (!auto_mode && btn_rise) begin
                    idx    <= sw[10:0];
                    mstate <= M_FETCH;
                end
                // leaving auto mode re-arms the sweep
                if (!auto_mode) sweep_done <= 1'b0;
            end

            // one cycle for the BRAM read to land
            M_FETCH: begin
                image_r <= img_rom[idx];
                label_r <= lbl_rom[idx];
                start   <= 1'b1;
                mstate  <= M_RUN;
            end

            M_RUN: begin
                if (done) begin
                    pred_r  <= pred;
                    match_r <= (pred == truth);
                    if (pred == truth) correct_cnt <= correct_cnt + 11'd1;
                    mstate <= M_NEXT;
                end
            end

            M_NEXT: begin
                if (auto_mode) begin
                    if (idx == N_IMG-1) begin
                        sweep_done <= 1'b1;
                        mstate     <= M_IDLE;
                    end else begin
                        idx    <= idx + 11'd1;
                        mstate <= M_FETCH;
                    end
                end else begin
                    mstate <= M_IDLE;
                end
            end

            default: mstate <= M_IDLE;

            endcase
        end
    end

    //-------------------------------------------------------------------------
    // Inference engine
    //-------------------------------------------------------------------------
    inference u_inf (
        .clk   (clk_core),
        .rst_n (rst_n),
        .start (start),
        .image (image_r),
        .digit (pred),
        .done  (done),
        .busy  (busy)
    );

    //-------------------------------------------------------------------------
    // Seven-segment display: 4 digits multiplexed at ~1 kHz
    //-------------------------------------------------------------------------
    reg [16:0] refresh;
    always @(posedge clk_core) refresh <= refresh + 17'd1;
    wire [1:0] digit_sel = refresh[16:15];

    reg [3:0] nib;

    always @(*) begin
        if (auto_mode) begin
            // correct-count in hex across all four digits
            case (digit_sel)
                2'd0: nib = correct_cnt[3:0];
                2'd1: nib = correct_cnt[7:4];
                2'd2: nib = {1'b0, correct_cnt[10:8]};
                default: nib = 4'd0;
            endcase
        end else begin
            case (digit_sel)
                2'd0: nib = pred_r;                 // prediction
                2'd1: nib = truth;                  // ground truth
                2'd2: nib = idx[3:0];               // index low nibble
                default: nib = {1'b0, idx[10:8]};   // index high bits
            endcase
        end
    end

    // active-low anodes
    always @(*) begin
        case (digit_sel)
            2'd0: an = 4'b1110;
            2'd1: an = 4'b1101;
            2'd2: an = 4'b1011;
            default: an = 4'b0111;
        endcase
    end

    // active-low segments, seg[6:0] = {g,f,e,d,c,b,a}
    always @(*) begin
        case (nib)
            4'h0: seg = 7'b1000000;
            4'h1: seg = 7'b1111001;
            4'h2: seg = 7'b0100100;
            4'h3: seg = 7'b0110000;
            4'h4: seg = 7'b0011001;
            4'h5: seg = 7'b0010010;
            4'h6: seg = 7'b0000010;
            4'h7: seg = 7'b1111000;
            4'h8: seg = 7'b0000000;
            4'h9: seg = 7'b0010000;
            4'hA: seg = 7'b0001000;
            4'hB: seg = 7'b0000011;
            4'hC: seg = 7'b1000110;
            4'hD: seg = 7'b0100001;
            4'hE: seg = 7'b0000110;
            default: seg = 7'b0001110;
        endcase
    end

    assign dp = 1'b1;   // decimal point off

    //-------------------------------------------------------------------------
    always @(posedge clk_core) begin
        led        <= 16'd0;
        led[0]     <= busy;
        led[1]     <= match_r;
        led[15]    <= sweep_done;
    end

endmodule
