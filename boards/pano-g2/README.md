# Pano Logic G2

Standalone demo of `usb_hid_host` with the ULPI engine (`PHY_ULPI=1`). Plug a keyboard, a mouse or a gamepad into the Pano's USB sockets. The LED in the button shows what arrives, and every report is printed as text. No screen, network or CPU firmware build is needed.

Status: builds with ISE 14.7 for Rev B with 0 timing errors (1,325 LUTs, 5 block RAMs) and passes simulation. On a Rev B, the LED shows the right color for a keyboard, a mouse and a gamepad (December 28, 2026).

| LED in the button | Meaning |
|---|---|
| White, blinking | Running, no device found yet |
| Off | Device found, nothing pressed |
| Green | A key is down |
| Blue | The mouse moves or a mouse button changes |
| Red | A gamepad button, the D-pad or a stick |

## Build and load

ISE 14.7 (the free WebPACK license does not cover these two FPGAs):

```
source /opt/Xilinx/14.7/ISE_DS/settings64.sh
make            # Rev B, XC6SLX150
make REV=c      # Rev C, XC6SLX100, not tried yet
make prog       # xc3sprog, into the FPGA's memory
```

`make prog` does not touch the flash. Switching the Pano off and on brings back what was there. Set `CABLE=` for another JTAG cable. The build stops if the timing does not close; try `make PLACE=1` to `4` then.

## Serial text

115200 baud, 8N1, 3.3 V, on the DDC data pin of the micro HDMI connector. Use a micro HDMI breakout, or an adapter to a full-size socket with a breakout behind it. Go by the signal names, because the pin numbers differ between the connector sizes:

| Signal | Micro HDMI (type D) | Full size (type A) | USB serial adapter |
|---|---|---|---|
| SDA | 18 | 16 | RX |
| DDC ground | 16 | 17 | GND |

Leave everything else open, the +5 V pin above all. The adapter must be a 3.3 V one. A monitor cannot be on this connector at the same time.

```
KEY1 02 04 00 00 00 00 00       slot, modifiers, six keys (USB HID codes)
MSE0 01 FFFD 0002 00            slot, buttons, dx, dy, wheel
PAD2 0004 7F 00 00 00 00 00     slot, D-pad and buttons, lx, ly, rx, ry, lt, rt
```

## Files

| File | Content |
|---|---|
| `top.v` | The core, the LED and the text. Start here to use the core in your own design |
| `usb3300.v` | Clocks, reset order and pads for the USB3300 and the hub chip |
| `report_text.v` | Reports to serial text |
| `pano_g2.ucf` | Pins and ULPI timing |
| `clog2.vh` | Stand-in for `$clog2`, see the `Makefile` |

Three things to keep when you build your own:

* `eth_rst_n` must be high. The 125 MHz clock comes from the Ethernet chip and stops while that is in reset.
* The USB3300 and the hub both need the 24 MHz clock from the FPGA.
* ISE does not take `$clog2` the way the core uses it, so the `Makefile` gives it a prepared copy, `build/usb_core.v`. `make sources` makes that copy without ISE.
