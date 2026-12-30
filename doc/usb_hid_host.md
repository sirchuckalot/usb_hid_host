# usb_hid_host — a Versatile Compact USB HID Host Core

nand2mario 12/2026

`usb_hid_host` is an all-in-one, vendor-independent USB 2.0 Full-Speed (12 Mbps) and Low-Speed (1.5 Mbps) host core for small FPGAs. It connects directly to the USB `D+`/`D-` pins through 3.3 V GPIO (no external PHY IC required) and decodes keyboards, mice, generic HID gamepads, Xbox 360/XInput controllers, Nintendo Switch Pro controllers, 4-port USB hubs, and (optionally) USB-MIDI in **~577–797 LUTs** and **2–5 BRAMs**. USB drives are optional, and so is High-Speed (480 Mbps) for them with an external [ULPI PHY](#ulpi-phy-phy_ulpi1).

For ultra-tight designs that only need USB 1.1 Low-Speed HID, setting `MINIMAL=1` selects the original 12 MHz UKP microcode engine (~450–507 LUTs, 0–1 BRAM). See [usb_hid_host_ukp.md](usb_hid_host_ukp.md) for the UKP architecture.

## Why a Bit-Serial CPU + Soft USB PHY?

Real-world USB Full-Speed devices require dynamic descriptor parsing, multi-interface enumeration, HID Report Descriptor parsing, hub port management, and device-specific initialization (such as Xbox 360 LED/rumble or Switch Pro wake commands). Implementing all of that in fixed RTL or hand-written microcode quickly outgrows a small FPGA.

Instead, `usb_hid_host` pairs a bit-serial RISC-V CPU with a soft USB PHY/SIE in a single 48 MHz clock domain:

```text
                       usbclk (48 MHz)
                              │
  ┌───────────────────────────┴────────────────────────────┐
  │                     usb_hid_host                       │
  │                                                        │
  │  ┌──────────────┐   32b↔8b    ┌────────────────────┐   │
  │  │  SERV (W=1)  │◄───────────►│  BRAM (4 / 6 / 8KB)│   │
  │  │  RV32I CPU   │  1-port RAM │                    │   │
  │  └──────┬───────┘             └─────────▲──────────┘   │
  │         │ MMIO (2-bit decode)           │ zero-copy    │
  │         ├──────────────────────┐        │ byte DMA     │
  │         ▼                      ▼        ▼              │
  │  ┌──────────────┐       ┌──────────────────────────┐   │
  │  │ host_out_regs│       │       usb_sie_phy        │◄──┼──► usb_dp / usb_dm
  │  │ (kbd/mse/pad │       │(NRZI, bit-stuff, CRC16,  │   │    (3.3V GPIO)
  │  │  /midi/stat) │       │ SOF/timer, PRE, auto-ACK)│   │
  │  └──────────────┘       └──────────────────────────┘   │
  └────────────────────────────────────────────────────────┘
```

1. **SERV bit-serial RISC-V CPU (`third_party/serv/`):** Processes 1 bit per clock (~150–200 LUTs), running a clean, modular C USB host stack (`fw/usb/`) with plenty of headroom for 1 ms USB frame polling. Optional `OPT=bram` enables RV32IC compressed instructions, and `OPT=fast` switches to 4-bit QERV (`CPU_W=4`).
2. **Unified 8-bit BRAM (`rtl/serv_8bit_bram.v`):** Holds firmware code, stack, and the 68-byte USB packet buffer in a single byte-wide BRAM (4, 6, or 8 KB). SERV's bit-serial bus naturally hides byte-serialization overhead, saving BRAM blocks and eliminating separate TX/RX FIFOs.
3. **Fused half-duplex SIE + GPIO PHY (`rtl/usb_sie_phy.v`):** Handles the physical interface as well as USB packet and transaction control (called a Serial Interface Engine, or SIE, in USB parlance). Because USB is half-duplex, TX and RX share one shift register, bit timer, and CRC16 unit. Hardware streams bytes via DMA, handles NRZI, bit-stuffing, CRC16, Hub `PRE` preambles, 1 ms SOF/keep-alive generation, and automatic `ACK`.
4. **Thin output registers (`rtl/host_out_regs.v`):** Firmware writes decoded HID/XInput/MIDI state to memory-mapped registers at `0x2000_0000`, driving clean parallel Verilog ports and single-cycle report strobes for your FPGA logic.

The registers between firmware and SIE are specified in [usb_sie_regs.md](usb_sie_regs.md). A second SIE, `rtl/usb_sie_ulpi.v`, implements the same registers for boards with an external ULPI PHY (`PHY_ULPI=1`, 60 MHz).

## Hardware Connection

Connect a USB-A receptacle to two 3.3 V FPGA GPIO pins (with 15 kΩ pull-down resistors on `D+` and `D-` to `GND` for host-side termination, plus 22–33 Ω series resistors if your board does not include them):

* `VBUS` → 5 V
* `GND` → GND
* `D+` → FPGA `usb_dp` (with 15 kΩ pull-down to GND)
* `D-` → FPGA `usb_dm` (with 15 kΩ pull-down to GND)

For boards with PMOD headers, [usb_host_pmod](https://github.com/nand2mario/usb_host_pmod) provides the USB-A socket and termination resistors directly.

### ULPI PHY (`PHY_ULPI=1`)

For boards that have a ULPI PHY (such as the USB3300) instead of raw USB pins. [rtl/usb_sie_ulpi.v](../rtl/usb_sie_ulpi.v) replaces `usb_sie_phy.v`; CPU, firmware image and all outputs stay the same. Runs on a Pano Logic G2 with a USB3300 ([what was tested](usb_sie_ulpi.md#on-hardware)), and in simulation against a USB3300 model ([sim/usb3300_model.v](../sim/usb3300_model.v)). Design notes: [usb_sie_ulpi.md](usb_sie_ulpi.md).

The PHY's 60 MHz clock output is the clock of the whole core. The board's top level owns the bidirectional bus, the clock buffer and the PHY reset:

```verilog
wire       ulpi_oe;
wire [7:0] ulpi_do;
assign ulpi_data = ulpi_oe ? ulpi_do : 8'hzz;       // the only tristate, at the pads

usb_hid_host #(.PHY_ULPI(1'b1)) u_usb (
    .usbclk       (ulpi_clk),                       // 60 MHz from the PHY, through a clock buffer
    .usbrst_n     (usbrst_n),                       // synchronous to ulpi_clk
    .ulpi_dir     (ulpi_dir),
    .ulpi_nxt     (ulpi_nxt),
    .ulpi_stp     (ulpi_stp),
    .ulpi_data_i  (ulpi_data),
    .ulpi_data_o  (ulpi_do),
    .ulpi_data_oe (ulpi_oe),
    // ... kbd_*, mouse_*, pad_* as usual, usb_dp_*/usb_dm_* unconnected
);
```

* Hold `usbrst_n` low until the PHY is out of reset and its clock runs. There is no `usbclk` before that.
* 60 MHz is fixed by the ULPI standard, not a choice of the USB3300, so it is not a parameter. Some PHYs take the 60 MHz from the board instead of making it; then clock core and PHY from that.
* `ULPI_OTG_CTRL`: `8'h66` (default) turns VBUS on through the PHY's `CPEN` pin, `8'h06` leaves VBUS to the board. Both enable the 15 kΩ pull-downs inside the PHY.
* The debug UART (`ENABLE_UART_DBG=1`, firmware built with `CFG_UART_DBG=1`) follows the engine: same text at the same `DBG_BAUD` on 48 and 60 MHz (`make test-uart`).

## Firmware & Build-Time Customization

The firmware (`fw/`) is modular C compiled with `riscv-gcc -Os -flto`:

* `fw/usb/usb_core.c`: Enumeration (with 2nd root reset, empty-probe tolerance, and timeout retries), control transfers, zero-copy interrupt polling, and disconnect zero-out pulses.
* `fw/usb/usb_hid.c`: Boot keyboard (6KRO), boot/report-descriptor mouse (+ wheel), runtime HID Report Descriptor parser for generic gamepads, and Switch Pro (`057e:2009`) wake + `0x30` report decoding.
* `fw/usb/usb_xinput.c`: Wired Xbox 360 / XInput (`FF/5D/01` and `FF/5D/81` clones), LED init, optional `xpad` init read, 20-byte report decoding, and rumble OUT.
* `fw/usb/usb_hub.c`: 1-level 4-port USB Hub enumeration, port hot-plug polling, and Low-Speed-over-Full-Speed `PRE` transactions.
* `fw/usb/usb_midi.c`: Opt-in USB-MIDI (`01/03`) 32-bit event packet streaming.
* `fw/usb/usb_msc.c`: Opt-in USB drives (`08/06/50`). Wraps the application's SCSI commands for USB and handles stalls and recovery.

You do not need a RISC-V toolchain to use the default build — a prebuilt image is checked in at [rtl/usb_hid_host_fw.hex](../rtl/usb_hid_host_fw.hex). To trim unused classes or switch optimization targets, run `make fw` with any combination of `CFG_*` flags and `OPT=lut|bram|fast`; `tools/build_fw.py` automatically selects the smallest BRAM size (4, 6, or 8 KB) and writes `build/usb_hid_host_cfg.vh`.

## Using the Core Outputs

Every decoded report pulses a 1-clock strobe (`kbd_report`, `mouse_report`, `pad_report`, or `midi_valid`) alongside `dev_idx[1:0]` (slot index `0..3` when using a hub) and `dev_type[2:0]`. On unplug (root or hub port), the core emits a zeroed report strobe so keys and buttons never stick.

* **Keyboard:** `kbd_modifiers` (modifier bitmask) and `kbd_key1..kbd_key6` (USB HID usage scancodes, up to 6-key rollover).
* **Mouse:** `mouse_btn[7:0]`, signed 12-bit `mouse_dx` / `mouse_dy`, and signed 8-bit `mouse_wheel`.
* **Gamepad / XInput / Switch Pro:** Unified `pad_dpad[3:0]` (`{up, down, left, right}`), `pad_btns[11:0]` (`{r3, l3, guide, start, select, rb, lb, y, x, b, a, extra}`), signed 8-bit sticks `pad_lx/ly/rx/ry`, triggers `pad_lt/rt`, and optional XInput rumble input `pad_rumble[15:0]`.
  * Ordinary HID gamepads with 15 buttons or more (8BitDo and others) are sorted into this order, L2 and R2 arrive as `pad_lt` and `pad_rt`, 0 or 255. HID gives buttons numbers but no names, so gamepads with fewer buttons keep their own order: button 1 is `extra`, button 2 is `a`, and so on.
* **USB-MIDI (`ENABLE_MIDI=1`):** Raw 32-bit USB-MIDI Event Packet on `midi_pkt` with `midi_valid` strobe.

### USB drives (`ENABLE_MSC=1`)

Your application sends SCSI commands and moves bytes. It needs no knowledge of USB: packets, repeats, stalls and recovery stay inside the core. The core in turn does not look at what a command means, so any SCSI command works.

Build the firmware with `make fw CFG_MSC=1 OPT=bram` and set `.ENABLE_MSC(1'b1)`, `.COMPRESSED(1'b1)` and `INIT_HEX`. **Status: runs on a Pano Logic G2 (USB3300, through its hub) with one 8 GB SanDisk drive: reading, writing, use together with mouse and keyboard, and pulling the drive out and putting it back. With D+/D- pins the same port and firmware work at Full-Speed, but in simulation only: that needs a test on a real board.**

One command, everything in `app_clk`, which may be any clock:

1. Wait for `msc_ready`: a drive is plugged in.
2. Set `msc_cdb` (first byte in `[7:0]`), `msc_cdb_len`, `msc_lun`, `msc_in` and `msc_len`, then raise `msc_req`. Hold all of them.
3. Move the data with valid/ready: `msc_rx_*` for `msc_in=1`, `msc_tx_*` for `msc_in=0`. The core takes exactly `msc_len` bytes. If you are slow, the drive waits.
4. Wait for `msc_done` and look at `msc_status`. Read the rest of the data, `msc_len - msc_residue` bytes in all.
5. Lower `msc_req`.

| `msc_status` | Meaning | What to do |
|---|---|---|
| 0 | Good | |
| 1 | The drive refused | Ask why with REQUEST SENSE (`03`) |
| 2 | USB failure, or no drive | Assume nothing was transferred. The core has already reset the drive, so try again |

Commands every drive knows (multi-byte fields are big-endian):

| Command | `msc_cdb` bytes | Data |
|---|---|---|
| TEST UNIT READY | `00 00 00 00 00 00` | None. Repeat until status 0, with REQUEST SENSE in between |
| REQUEST SENSE | `03 00 00 00 12 00` | 18 bytes in |
| READ CAPACITY | `25 00 00 00 00 00 00 00 00 00` | 8 bytes in: last sector, sector size |
| READ(10) | `28 00 LBA(4) 00 COUNT(2) 00` | COUNT sectors in |
| WRITE(10) | `2A 00 LBA(4) 00 COUNT(2) 00` | COUNT sectors out |
| SYNCHRONIZE CACHE | `35 00 00 00 00 00 00 00 00 00` | None. Before the drive is unplugged |

* The core sets no time limit, because only the application knows what it asked for. To give up, lower `msc_req` before `msc_done`. The next command may follow at once.
* Large commands are much faster: the firmware starts every command, its status and each run of up to 32 data packets, the port repeats the packets in between. 64 sectors or more at a time is a good size.
* The drive has a slot of its own, beside the four for keyboard, mouse and gamepad. `dev_connected` does not show it, `msc_ready` does.
* One drive at a time.
* High-Speed: ULPI engine only, not planned for D+/D- pins ([why](../README.md)). Build the firmware with `CFG_HS=1` as well and set `.ENABLE_HS(1'b1)`. The application sees no difference. A device that cannot do High-Speed runs as before. Behind a High-Speed hub, mouse, keyboard and gamepad are reached through split transactions, a Full-Speed drive is not supported there. **Status: runs on a Pano Logic G2 (USB3300, through its hub) with a SanDisk drive at High-Speed next to mouse and keyboard.** While the drive works, the others are asked in turns, one per round.
* Constraints: `usbclk` and `app_clk` are asynchronous. The command inputs and `msc_residue` cross without flip-flops, but they are still when they are used.

### Carrying the outputs into another clock

All outputs belong to `usbclk`. Your design most likely runs on another clock, and these outputs must not be used there directly:

* A report is written in two steps (for example `kbd_key1..3`, then `kbd_key4..6`). It is complete when its strobe pulses, not before.
* The strobe is one `usbclk` long. A slower clock can miss it, a faster one can see it twice.
* Bits of a bus that each go through their own synchronizer can arrive in different clocks, so a value like `mouse_dx` can be read as something that was never sent.

The safe way: copy the report in `usbclk` when the strobe pulses, then send one bit across to say that the copy is ready. By the time that bit arrives, the copy has been still for more than a clock.

```verilog
// usbclk side: snapshot + toggle
reg [47:0] snap;
reg        tgl = 1'b0;
always @(posedge usbclk)
    if (mouse_report) begin
        snap <= {dev_idx, 6'd0, mouse_btn, mouse_wheel, mouse_dx, mouse_dy};
        tgl  <= ~tgl;
    end

// your clock: synchronize the toggle, take the snapshot when it changes
(* ASYNC_REG = "TRUE" *) reg [1:0] sync = 2'b00;
reg        seen = 1'b0;
reg        new_report = 1'b0;               // one clk per report
reg [47:0] report;
always @(posedge clk) begin
    sync       <= {sync[0], tgl};
    seen       <= sync[1];
    new_report <= sync[1] ^ seen;
    if (sync[1] ^ seen)
        report <= snap;
end
```

* **Mouse:** add `dx`/`dy` once per `new_report`. They are movement since the last report, not a position.
* **Keyboard and gamepads:** the same code, one copy per class. Include `dev_idx` if you use a hub. If you only need a few separate buttons (a NES pad, say), two flip-flops per button are enough, because each bit stands alone and is held until it changes.
* **USB-MIDI:** use a small asynchronous FIFO, written by `midi_valid`. One USB packet can carry 16 events in a row and none may be lost.
* **`pad_rumble` (input):** it goes the other way. Change it rarely and hold it: a torn value is corrected on the next poll.
* **Constraints:** `usbclk` and `clk` are asynchronous. Tell the tools so, but limit the `snap` → `report` delay to one `clk` period.
* The snapshot needs about three `clk` periods between two reports of the same class. A USB transaction lies between them, so any `clk` above a few MHz is fine.

For legacy v1 port compatibility (`inout usb_dp/usb_dm`, `typ`, `report`, `game_l..sta`), instantiate [rtl/usb_hid_host_v1.v](../rtl/usb_hid_host_v1.v) with `.MINIMAL(1)` (12 MHz UKP) or `.MINIMAL(0)` (48 MHz default engine).

## References

* [Minimal UKP engine design doc](usb_hid_host_ukp.md)
* [SERV — Award-winning bit-serial RISC-V CPU](https://github.com/olofk/serv)
* [USB in a Nutshell](https://www.beyondlogic.org/usbnutshell/usb1.shtml)
* [OSDev Wiki: USB Human Interface Devices](https://wiki.osdev.org/USB_Human_Interface_Devices)
* [Understanding HID report descriptors](http://who-t.blogspot.com/2018/12/understanding-hid-report-descriptors.html)
