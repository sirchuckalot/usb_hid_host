// report_text.v : prints every USB report as one line of hex text
//
//   KEY1 02 04 00 00 00 00 00       slot, modifiers, six keys
//   MSE0 01 FFFD 0002 00            slot, buttons, dx, dy, wheel
//   PAD2 0004 7F 00 00 00 00 00     slot, D-pad and buttons, lx, ly, rx, ry, lt, rt
//
// A report that arrives while a line is being sent waits, and a newer one of the same kind replaces it.

`default_nettype none

module report_text #(
    parameter integer CLK_FREQ  = 60_000_000,
    parameter integer BAUD_RATE = 115_200
) (
    input  wire        clk,
    input  wire        rst_n,
    input  wire [1:0]  slot,            // valid with each report
    input  wire        kbd_report,
    input  wire [55:0] kbd_bytes,
    input  wire        mouse_report,
    input  wire [47:0] mouse_bytes,
    input  wire        pad_report,
    input  wire [63:0] pad_bytes,
    output reg         uart_tx
);
    localparam integer DIV = CLK_FREQ / BAUD_RATE;

    // ---- One waiting report of each kind ----
    reg        kbd_wait, mouse_wait, pad_wait;
    reg [1:0]  kbd_slot, mouse_slot, pad_slot;
    reg [55:0] kbd_hold;
    reg [47:0] mouse_hold;
    reg [63:0] pad_hold;

    // ---- The line being sent ----
    reg [23:0] name;                    // three letters
    reg [1:0]  line_slot;
    reg [63:0] hex;                     // next digit in the top four bits
    reg [15:0] gap;                     // 1 = a space comes before this digit, first digit in the top bit
    reg [4:0]  digits;                  // hex digits left
    reg [2:0]  step;
    reg        gap_done;
    reg [1:0]  turn;                    // keyboard, gamepad and mouse take turns

    localparam [2:0] IDLE = 0, NAME1 = 1, NAME2 = 2, NAME3 = 3, SLOT = 4, DATA = 5, CR = 6, LF = 7;

    // ---- Sender: 8N1 ----
    reg [15:0] tick;
    reg [3:0]  bits;
    reg [8:0]  shift;
    wire       free = (bits == 4'd0);

    wire [3:0] digit      = hex[63:60];
    wire [7:0] digit_char = (digit < 4'd10) ? (8'h30 + digit) : (8'h37 + digit);

    reg [7:0]  char;
    always @(*) case (step)
        NAME1:   char = name[23:16];
        NAME2:   char = name[15:8];
        NAME3:   char = name[7:0];
        SLOT:    char = {6'b001100, line_slot};
        DATA:    char = (gap[15] && !gap_done) ? 8'h20 : digit_char;
        CR:      char = 8'h0D;
        default: char = 8'h0A;
    endcase

    always @(posedge clk) begin
        if (!rst_n) begin
            {kbd_wait, mouse_wait, pad_wait} <= 3'b000;
            step     <= IDLE;
            turn     <= 2'd0;
            gap_done <= 1'b0;
            bits     <= 4'd0;
            uart_tx  <= 1'b1;
        end else begin
            // Send bits
            if (!free) begin
                if (tick == 16'd0) begin
                    tick    <= DIV - 1;
                    uart_tx <= shift[0];
                    shift   <= {1'b1, shift[8:1]};
                    bits    <= bits - 4'd1;
                end else
                    tick <= tick - 16'd1;
            end

            // Pick the next report
            if (step == IDLE) begin
                gap_done <= 1'b0;
                turn     <= (turn == 2'd2) ? 2'd0 : turn + 2'd1;
                if (turn == 2'd0 && kbd_wait) begin
                    name <= "KEY"; line_slot <= kbd_slot; hex <= {kbd_hold, 8'd0};
                    gap <= 16'b1010_1010_1010_1000; digits <= 5'd14;
                    kbd_wait <= 1'b0; step <= NAME1;
                end else if (turn == 2'd1 && pad_wait) begin
                    name <= "PAD"; line_slot <= pad_slot; hex <= pad_hold;
                    gap <= 16'b1000_1010_1010_1010; digits <= 5'd16;
                    pad_wait <= 1'b0; step <= NAME1;
                end else if (turn == 2'd2 && mouse_wait) begin
                    name <= "MSE"; line_slot <= mouse_slot; hex <= {mouse_hold, 16'd0};
                    gap <= 16'b1010_0010_0010_0000; digits <= 5'd12;
                    mouse_wait <= 1'b0; step <= NAME1;
                end
            end else if (free) begin
                // Send one character
                uart_tx <= 1'b0;        // start bit
                shift   <= {1'b1, char};
                bits    <= 4'd10;
                tick    <= DIV - 1;
                if (step == DATA) begin
                    if (gap[15] && !gap_done)
                        gap_done <= 1'b1;
                    else begin
                        gap_done <= 1'b0;
                        gap      <= gap << 1;
                        hex      <= hex << 4;
                        digits   <= digits - 5'd1;
                        if (digits == 5'd1) step <= CR;
                    end
                end else
                    step <= step + 3'd1;    // LF + 1 = IDLE
            end

            // Last, so a report in the same clock as its line start is kept
            if (kbd_report)   begin kbd_wait   <= 1'b1; kbd_slot   <= slot; kbd_hold   <= kbd_bytes;   end
            if (mouse_report) begin mouse_wait <= 1'b1; mouse_slot <= slot; mouse_hold <= mouse_bytes; end
            if (pad_report)   begin pad_wait   <= 1'b1; pad_slot   <= slot; pad_hold   <= pad_bytes;   end
        end
    end

endmodule
`default_nettype wire
