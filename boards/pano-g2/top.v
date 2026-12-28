// top.v : Pano Logic G2 demo for usb_hid_host, with the ULPI engine (PHY_ULPI=1)
//
// USB-A sockets -> USB2514 hub -> USB3300 PHY -> ULPI -> usb_hid_host -> button LED and serial text
//
// LED in the Pano button:
//   white, blinking : running, no USB device found yet
//   off             : device found, nothing pressed
//   green           : a key is down
//   blue            : the mouse moves or a mouse button changes
//   red             : a gamepad button or the D-pad is pressed, or a stick is pushed
//
// Serial text: 115200 8N1 on the micro HDMI connector, see README.md

`default_nettype none

module top (
    input  wire       clk125,       // from the Ethernet PHY
    output wire       eth_rst_n,    // the Ethernet PHY stops clk125 while it is in reset
    output wire       led_red, led_green, led_blue,
    output wire       uart_tx,

    // USB3300 and hub
    output wire       usb_ref24, usb_phy_reset, usb_hub_reset_n,
    input  wire       usb_clkout, usb_dir, usb_nxt,
    output wire       usb_stp,
    inout  wire [7:0] usb_data
);
    assign eth_rst_n = 1'b1;

    // ---- Clocks, resets and pads ----
    wire       clk, rst_n;          // 60 MHz from the USB3300, for everything below
    wire       ulpi_dir, ulpi_nxt, ulpi_stp, ulpi_oe;
    wire [7:0] ulpi_di, ulpi_do;

    usb3300 u_phy (
        .ref125      (clk125),
        .ref24_pad   (usb_ref24),
        .phy_reset   (usb_phy_reset),
        .hub_reset_n (usb_hub_reset_n),
        .clkout      (usb_clkout),
        .dir         (usb_dir),
        .nxt         (usb_nxt),
        .stp         (usb_stp),
        .data        (usb_data),
        .clk60       (clk),
        .rst_n       (rst_n),
        .core_dir    (ulpi_dir),
        .core_nxt    (ulpi_nxt),
        .core_di     (ulpi_di),
        .core_stp    (ulpi_stp),
        .core_oe     (ulpi_oe),
        .core_do     (ulpi_do)
    );

    // ---- USB host ----
    wire [3:0]         dev_connected;
    wire [1:0]         dev_idx;
    wire               kbd_report, mouse_report, pad_report;
    wire [7:0]         kbd_modifiers, kbd_key1, kbd_key2, kbd_key3, kbd_key4, kbd_key5, kbd_key6;
    wire [7:0]         mouse_btn;
    wire signed [11:0] mouse_dx, mouse_dy;
    wire signed [7:0]  mouse_wheel;
    wire [3:0]         pad_dpad;
    wire [11:0]        pad_btns;
    wire signed [7:0]  pad_lx, pad_ly, pad_rx, pad_ry;
    wire [7:0]         pad_lt, pad_rt;

    usb_hid_host #(
        .PHY_ULPI (1'b1)
    ) u_usb (
        .usbclk        (clk),
        .usbrst_n      (rst_n),
        .usb_dp_i      (1'b0),
        .usb_dm_i      (1'b0),
        .usb_dp_o      (),
        .usb_dm_o      (),
        .usb_oe        (),
        .dev_connected (dev_connected),
        .dev_type      (),
        .dev_idx       (dev_idx),
        .root_attached (),
        .dev_fs        (),
        .conerr        (),
        .kbd_report    (kbd_report),
        .kbd_modifiers (kbd_modifiers),
        .kbd_key1      (kbd_key1),
        .kbd_key2      (kbd_key2),
        .kbd_key3      (kbd_key3),
        .kbd_key4      (kbd_key4),
        .kbd_key5      (kbd_key5),
        .kbd_key6      (kbd_key6),
        .mouse_report  (mouse_report),
        .mouse_btn     (mouse_btn),
        .mouse_dx      (mouse_dx),
        .mouse_dy      (mouse_dy),
        .mouse_wheel   (mouse_wheel),
        .pad_report    (pad_report),
        .pad_dpad      (pad_dpad),
        .pad_btns      (pad_btns),
        .pad_lx        (pad_lx),
        .pad_ly        (pad_ly),
        .pad_rx        (pad_rx),
        .pad_ry        (pad_ry),
        .pad_lt        (pad_lt),
        .pad_rt        (pad_rt),
        .pad_rumble    (16'd0),
        .midi_valid    (),
        .midi_pkt      (),
        .dbg_uart_tx   (),
        .ulpi_dir      (ulpi_dir),
        .ulpi_nxt      (ulpi_nxt),
        .ulpi_stp      (ulpi_stp),
        .ulpi_data_i   (ulpi_di),
        .ulpi_data_o   (ulpi_do),
        .ulpi_data_oe  (ulpi_oe)
    );

    // ---- LED ----
    // The core reports a release too, also when a device is unplugged, so these cannot stick.
    function pushed(input signed [7:0] axis);
        pushed = (axis > 8'sd48) || (axis < -8'sd48);
    endfunction

    reg        key_down  = 1'b0;
    reg        pad_down  = 1'b0;
    reg [22:0] mouse_lit = 23'd0;   // 140 ms
    reg [25:0] blink     = 26'd0;
    always @(posedge clk) begin
        blink <= blink + 1'b1;
        if (!rst_n) begin
            key_down  <= 1'b0;
            pad_down  <= 1'b0;
            mouse_lit <= 23'd0;
        end else begin
            if (kbd_report)
                key_down <= |{kbd_modifiers, kbd_key1, kbd_key2, kbd_key3, kbd_key4, kbd_key5, kbd_key6};
            if (pad_report)
                pad_down <= |{pad_dpad, pad_btns} || pushed(pad_lx) || pushed(pad_ly) ||
                            pushed(pad_rx) || pushed(pad_ry);
            if (mouse_report)
                mouse_lit <= 23'h7FFFFF;
            else if (mouse_lit != 0)
                mouse_lit <= mouse_lit - 1'b1;
        end
    end

    wire waiting = (dev_connected == 4'd0) && blink[25];
    assign led_green = key_down          || waiting;
    assign led_blue  = (mouse_lit != 0)  || waiting;
    assign led_red   = pad_down          || waiting;

    // ---- Serial text ----
    report_text u_text (
        .clk          (clk),
        .rst_n        (rst_n),
        .slot         (dev_idx),
        .kbd_report   (kbd_report),
        .kbd_bytes    ({kbd_modifiers, kbd_key1, kbd_key2, kbd_key3, kbd_key4, kbd_key5, kbd_key6}),
        .mouse_report (mouse_report),
        .mouse_bytes  ({mouse_btn, {4{mouse_dx[11]}}, mouse_dx, {4{mouse_dy[11]}}, mouse_dy, mouse_wheel}),
        .pad_report   (pad_report),
        .pad_bytes    ({pad_dpad, pad_btns, pad_lx, pad_ly, pad_rx, pad_ry, pad_lt, pad_rt}),
        .uart_tx      (uart_tx)
    );

endmodule
`default_nettype wire
