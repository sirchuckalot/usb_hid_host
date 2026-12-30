# Compact USB HID host FPGA core

nand2mario

`usb_hid_host` is a compact, vendor-independent FPGA core supporting USB keyboards, mice, gamepads, Xbox 360/XInput, Switch Pro, USB hubs, and (optionally) USB-MIDI and USB drives, all using **a few hundred LUTs**. It is designed for FPGA retro gaming and computing projects and uses an all-in-one design.

Two selectable engines are offered behind [rtl/usb_hid_host.v](rtl/usb_hid_host.v):

* **Default (`MINIMAL=0`, 48 MHz):** USB 2.0 Full-Speed (12 Mbps) & Low-Speed (1.5 Mbps), keyboard, mouse + wheel, generic HID gamepads (runtime HID Report Descriptor parser), Xbox 360 / XInput, Switch Pro, USB hubs (4 port max), and opt-in USB-MIDI — in **~577–797 LUTs** and **2–5 BRAMs** (powered by a bit-serial [SERV](third_party/serv/) cpu).
* **Minimal (`MINIMAL=1`, 12 MHz):** Lightweight UKP engine (from v1) for USB 1.1 Low-Speed keyboards, mice, and basic gamepads in **~450–507 LUTs** and **0–1 BRAM**.

Boards with a ULPI PHY (such as the USB3300) instead of raw USB pins can set `PHY_ULPI=1` on the default engine, clocked by the PHY at 60 MHz. Same firmware and outputs. **Runs on real hardware:** keyboard, mouse and gamepad through a hub on a Pano Logic G2 (Spartan-6, USB3300). See [doc/usb_hid_host.md](doc/usb_hid_host.md#ulpi-phy-phy_ulpi1).

**USB drives (opt-in):** the application sends SCSI commands and moves bytes, the core does everything USB. Full-Speed with D+/D- pins or a ULPI PHY.

**High-Speed, 480 Mbps (opt-in, ULPI only):** for USB drives. Slower keyboards, mice and gamepads keep working next to the drive, on the same hub. On the Pano Logic G2, a SanDisk flash drive was read at 10 MB/s with keyboard and mouse in use, against 0.44 MB/s at Full-Speed. See [doc/usb_hid_host.md](doc/usb_hid_host.md).

**What works where** (default engine, CPU firmware and drive port are the same for both):

| | D+/D- pins (48 MHz) | ULPI PHY (60 MHz) |
|---|---|---|
| Keyboard, mouse, gamepad, hub, Low-Speed and Full-Speed mixed | yes, the fixes made since the v2 release in simulation only | yes, tested on a Pano Logic G2 |
| USB drives at Full-Speed | yes, **in simulation only: needs a test on a real board** | yes, tested on a Pano Logic G2 |
| High-Speed, and slower devices behind a High-Speed hub | **no** | yes, tested on a Pano Logic G2 |

High-Speed on D+/D- pins is not planned. [usb_sie_phy.v](rtl/usb_sie_phy.v) samples the pins at 48 MHz, which is made for 12 Mbps. 480 Mbps would need a new receiver and transmitter, and pins and a board with High-Speed signaling. A ULPI PHY has all of that.

## Usage

For the default build (Keyboard + Mouse + Gamepad + XInput + Switch Pro + Hub, MIDI off), add `rtl/*.v`, `third_party/serv/rtl/*.v`, and the prebuilt [rtl/usb_hid_host_fw.hex](rtl/usb_hid_host_fw.hex) to your project and instantiate `usb_hid_host`. See [rtl/usb_hid_host.v](rtl/usb_hid_host.v) for port documentation.

To customize features or size, rebuild the firmware with `make fw` (requires `riscv-gcc`; auto-sizes BRAM to 4 / 6 / 8 KB and generates `build/usb_hid_host_cfg.vh`):

```sh
make fw                                # Default: KBD+MOUSE+GAMEPAD+XINPUT+HUB (MIDI=0, OPT=lut, 8 KB)
make fw OPT=bram                       # RV32IC compressed (smallest BRAM)
make fw OPT=fast                       # QERV W=4 (~2x faster polling)
make fw CFG_MIDI=1                     # Enable USB-MIDI
make fw CFG_MSC=1 OPT=bram             # Enable USB drives (SCSI pass-through)
make fw CFG_MSC=1 CFG_HS=1 OPT=bram    # ... at High-Speed (ULPI only)
make fw CFG_GAMEPAD=0 CFG_XINPUT=0 CFG_HID_RDESC=0   # Boot Kbd+Mouse+Hub only
```

Individual toggles (default `1` unless noted): `CFG_KBD`, `CFG_MOUSE`, `CFG_GAMEPAD`, `CFG_XINPUT`, `CFG_HUB`, `CFG_HID_RDESC`, `CFG_RUMBLE`, `CFG_MIDI=0`, `CFG_MSC=0`, `CFG_HS=0`, `CFG_UART_DBG=0`. Set the matching parameters of `usb_hid_host` as well, `usb_hid_host_cfg.vh` has their values.

For FPGA boards with PMOD ports, [usb_host_pmod](https://github.com/nand2mario/usb_host_pmod) is designed to work with `usb_hid_host`.

Please refer to [doc/usb_hid_host.md](doc/usb_hid_host.md) for a design overview of the core (and [doc/usb_hid_host_ukp.md](doc/usb_hid_host_ukp.md) for the minimal UKP engine).

## Note for v1 users

The original v1 codebase is preserved on the `v1` branch. The updated `usb_hid_host` port interface uses split `usb_dp_i/o/oe`, per-class report strobes, `dev_idx[1:0]` for hubs, 12-bit mouse, and analog gamepads. Existing v1 projects can use [rtl/usb_hid_host_v1.v](rtl/usb_hid_host_v1.v) as a drop-in wrapper with the exact v1 port list:

* `.MINIMAL(1)` on **12 MHz**: 1:1 minimal engine.
* `.MINIMAL(0)` on **48 MHz**: default engine (USB 2.0 FS + HID report descriptor parser + Xbox 360/XInput) with no port changes.

## Resource Usage

| Mode | Xilinx 7-series | Xilinx Spartan-6 | Gowin GW2A | Lattice ECP5 | Altera Cyc4E |
|---|---|---|---|---|---|
| **Default** | 577 LUT6, 2 RAMB36 | 590 LUT6, 4 RAMB16 | 797 LUT4, 5 BRAM | 769 LUT4, 5 BRAM | 1,105 LE, 9 M9K |
| **Minimal** | 507 LUT6, 0 RAMB36 | 506 LUT6, 0 RAMB16 | 450 LUT4, 1 BRAM | 494 LUT4, 1 BRAM | 897 LE, 0 M9K |
| **Default + drives** | 1,067 LUT6, 4 RAMB36 | 1,079 LUT6, 5 RAMB16 | 1,514 LUT4, 7 BRAM | 1,642 LUT4, 7 BRAM | 1,832 LE, 11 M9K |
| **ULPI** | 531 LUT6, 2 RAMB36 | 541 LUT6, 4 RAMB16 | 725 LUT4, 5 BRAM | 817 LUT4, 5 BRAM | 984 LE, 9 M9K |
| **ULPI + drives** | 1,045 LUT6, 4 RAMB36 | 1,056 LUT6, 5 RAMB16 | 1,453 LUT4, 7 BRAM | 1,603 LUT4, 7 BRAM | 1,699 LE, 11 M9K |
| **ULPI + drives + High-Speed** | 1,152 LUT6, 4 RAMB36 | 1,146 LUT6, 5 RAMB16 | 1,587 LUT4, 7 BRAM | 1,753 LUT4, 7 BRAM | 1,863 LE, 11 M9K |

**These are estimates from Yosys 0.72, all from the same version and the same source.** They come from synthesis only (`make synth-audit`): nothing was placed, routed or made into a bitstream for this table, and a vendor's own tools will give other numbers. So will other Yosys versions: 0.33 says 1,226 LUT4 instead of 769 for the default engine on ECP5.

On Xilinx, all modes but Minimal need 8 RAM64M (32 LUTs) more. The rows with drives use `OPT=bram`, whose compressed instructions cost some logic but keep the firmware in 8 KB.

## Sample projects & verification

* [Tang Console 60K](boards/tang-console-60k/) (Gowin GW5AT-60B, default engine, Gowin EDA): `make bitstream-console60k`
* [Tang Nano 20K](boards/tang-nano-20k/) (Gowin GW2AR-18C, default engine, Yosys + nextpnr-himbaechel): `make bitstream-nano20k`
* [IceSugar-Pro](boards/icesugar-pro/), [Machdyne Schoko](boards/schoko/), and [ULX3S](boards/ulx3s/) (Lattice ECP5, minimal engine, Yosys + nextpnr-ecp5): run `make` in each board directory.
* [Pano Logic G2](boards/pano-g2/) (Xilinx Spartan-6, default engine through a USB3300 ULPI PHY, ISE 14.7): run `make` in the board directory.
* [iCEBreaker](boards/icebreaker/) and [Machdyne Riegel](boards/riegel/) (Lattice iCE40, minimal engine, Yosys + nextpnr-ice40): run `make` in each board directory.
* Simulation & 4-vendor synthesis audit: `make test-all && make test-ulpi && make test-configs && make synth-audit`

Connect your USB devices and expect results similar to the following.

<img src='doc/screenshot.png' width=450> <img src='doc/usb_hid_host.jpg' width=380>

## Credit

* Minimal UKP engine based on [hi631's Tang Nano 9K NES project](https://github.com/hi631/tang-nano-9K/tree/master/NES).
* Soft CPU powered by Olof Kindgren's [SERV](https://github.com/olofk/serv) (ISC License).
* XInput third-party init, Switch Pro (`057e:2009`), and disconnect-release behavior inspired by [m1nl/usb_hid_host](https://github.com/m1nl/usb_hid_host).
