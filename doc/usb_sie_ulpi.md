# usb_sie_ulpi: Design Notes

Why [rtl/usb_sie_ulpi.v](../rtl/usb_sie_ulpi.v) looks the way it does. For wiring see [usb_hid_host.md](usb_hid_host.md#ulpi-phy-phy_ulpi1), for the registers see [usb_sie_regs.md](usb_sie_regs.md).

Status: runs on hardware with a USB3300, see [On hardware](#on-hardware). Passes all simulations below.

## Overview

A ULPI PHY works in bytes. It does SYNC, NRZI, bit stuffing, EOP, clock recovery, the PRE preamble and the Low-Speed keep-alive. The FPGA keeps CRC16, handshakes, timeouts, the 1 ms frame timer and attach detection.

Every packet, in either direction, takes the same loop:

```text
S_IDLE -> S_LOAD -> S_CMD -> S_TX -> S_WAIT -> S_GAP -> next packet or S_IDLE
          fetch PID TX CMD   bytes   for SE0   turnaround, then decide
```

SOF and ACK need no fetch and enter at `S_CMD`. A received packet enters at `S_WAIT`. A PHY register write uses `S_CMD` and `S_TX`, then returns to `S_IDLE`.

## Decisions

| Decision | Reason |
|---|---|
| Replace the SIE, not the core | The registers and the DMA port are a clean boundary. The firmware image is the same for both engines. |
| One top module with `PHY_ULPI`, not a second top | One place to maintain. Verilog cannot remove ports by parameter, so both pin sets are listed and the unused one is left open, as `MINIMAL` already does. |
| Default `PHY_ULPI=0` | Existing boards and projects do not change. |
| Whole core on the PHY clock | No clock crossing inside the core. 60 MHz is fixed by the ULPI standard. |
| Tristate at the board top level | `ulpi_data_i/o/oe` are split like `usb_dp_i/o/oe`, which keeps the core portable and easy to simulate. |
| Data out and STP straight from flip-flops | Short, predictable pad timing. |
| DIR acts directly on the output enable | The PHY takes the bus in the same clock, so waiting for a flip-flop would make both sides drive. |
| Two bytes ready behind the PID | The PHY may take bytes on consecutive clocks at the start of a packet, faster than the shared BRAM can deliver. |
| Received length has its own counter | The CPU may read it after later SOFs and PHY register writes. Sharing it was a bug, see `RX_LEN_HOLD` in the testbench. |
| PHY register writes only when the mode changes | Speed, PRE and bus reset are all in Function Control. Nothing is read back. |
| High-Speed is optional (`ENABLE_HS=1`) | Chirp, 512-byte packets and split transactions, for USB drives. Only here: `usb_sie_phy.v` stays at Full-Speed and Low-Speed. |

## On hardware

December 2026, on a Pano Logic G2 rev B: Spartan-6, USB3300, and the board's own USB2514 hub between the PHY and the devices. Firmware built with `OPT=bram CFG_UART_DBG=1`.

| Tested | Result |
|---|---|
| Starting with three devices on the hub, one of them a flash drive the core does not support | 144 of 144 starts |
| USB transactions recorded on the ULPI bus | 3,967 checked, none sent wrong, none misread |
| Keyboard (Logitech receiver `046d:c52b`) | Letters, Shift, arrows, Enter, three keys held together |
| Mouse (same receiver) | Movement, left, right and middle button, wheel both ways |
| Gamepad (8BitDo adapter `2dc8:3100`) | All buttons, D-pad, both sticks to their ends, button and D-pad together |
| Swapping one receiver for another while running | New one found, gamepad kept working |

Keyboard, mouse and gamepad were checked by the reports the firmware received, as it prints them on `dbg_uart_tx`, not at the core's own output ports. Two bugs turned up only on hardware and are fixed: the USB3300 takes three bytes back to back, and a slow device behind a hub could block the next one.

Not tried on hardware yet: Low-Speed devices, Xbox 360, Switch Pro, USB-MIDI, runs of many hours, other ULPI PHYs.

## The simulated PHY

[sim/usb3300_model.v](../sim/usb3300_model.v) stands in for the USB3300: ULPI on one side, real `D+`/`D-` waveforms on the other, connected to the same simulated USB devices as `usb_sie_phy`. The register access phases follow captures of a real USB3300. The rest follows the datasheet and the ULPI specification.

It stops the simulation when the core breaks the ULPI rules:

* driving the bus while the PHY owns it, or before the start-up handshake
* changing a byte the PHY has not taken, or delivering one too late
* missing or unexpected STP, or data other than `00` with STP
* a command while a packet is being sent, or a keep-alive with payload
* access to a register it does not know

`INJECT=1` adds PHY status messages at random moments, so they collide with commands from the core. `BURST=0` makes the PHY take bytes slowly.

## Tests

| Command | What it runs |
|---|---|
| `make sim-phy-sie` | Unit tests, `D+`/`D-` engine |
| `make sim-ulpi-sie` | Same unit tests plus ULPI-only ones, three PHY behaviors |
| `make test-ulpi` | The above plus all six device modes with the real firmware on ULPI |
| `make test-uart` | Debug UART text at 115200 baud on both engines |

## Known limits

* Simulation cannot show pad timing, signal quality or odd devices.
* The simulated PHY is a USB3300. Other ULPI PHYs share the register layout used here (Function Control, OTG Control) but have not been tried.
* Suspend and remote wake-up are not supported.
