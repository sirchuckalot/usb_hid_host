# USB SIE Register Contract

This is the boundary between the firmware (`fw/`) and the USB engine. Two engines implement it:

| Engine | Selected by | Clock | Connects to |
|---|---|---|---|
| [usb_sie_phy.v](../rtl/usb_sie_phy.v) | `PHY_ULPI=0` | 48 MHz | `D+`/`D-` pins |
| [usb_sie_ulpi.v](../rtl/usb_sie_ulpi.v) | `PHY_ULPI=1` | 60 MHz (from the PHY) | ULPI PHY |

The same firmware image runs on both. Firmware may rely on everything under [Registers](#registers), [Transfers](#transfers) and [Timing](#timing), and on nothing under [Where the engines differ](#where-the-engines-differ).

A change to this page is a change to both engines, `fw/common/regmap.h` and `sim/tb_phy_sie.v`. That testbench runs the same checks on either engine: `make sim-phy-sie` and `make sim-ulpi-sie`.

## Registers

32-bit accesses only. Unlisted bits read as 0 and are ignored on write. After `rst_n`, all fields are 0 except where noted.

### `0x1000_0000` write: CTRL

| Bits | Name | Meaning |
|---|---|---|
| 0 | `reset` | 1 = drive USB bus reset (SE0). Cancels any transfer and clears `busy`. Firmware times the reset. |
| 1 | `sof_en` | 1 = send a frame marker every 1 ms: SOF on a Full-Speed root, keep-alive on a Low-Speed root |
| 2 | `root_fs` | Speed of the device on the root port: 1 = Full-Speed, 0 = Low-Speed. 1 after `rst_n`. |

### `0x1000_0000` read: STAT

| Bits | Name | Meaning |
|---|---|---|
| 0 | `busy` | A transfer is pending or running |
| 3:1 | `res` | Result, see below. Valid when `busy` = 0. |
| 10:4 | `rx_len` | IN payload bytes, 0–64, without PID and CRC16. Valid when `busy` = 0 and `res` = ACK after an IN. |
| 12:11 | `line` | `{D+, D-}` as last seen |
| 13 | `attached` | Device present, filtered (about 5 us stable) |
| 14 | `fs` | Speed of the attached device: 1 = Full-Speed. Valid when `attached` = 1. |
| 15 | `data1` | The last data packet received was DATA1. Valid with `rx_len`. Undefined after `rst_n`. |
| 18:16 | `rx_len` | Bits 9:7 of `rx_len`, High-Speed only |
| 19 | `hs` | The bus runs at High-Speed. Always 0 unless `usb_sie_ulpi` has `ENABLE_HS=1`. |

`res` and `rx_len` hold until the next XFER write or `reset`. **SOFs, handshakes and PHY housekeeping must not disturb them**: the CPU may read them many frames later.

`attached` and `fs` are only updated while the bus is idle, so they hold their value during a transfer and during `reset`.

| `res` | Name | Meaning |
|---|---|---|
| 0 | ACK | OUT/SETUP: device sent ACK. IN: good data received and ACKed. Also a zero-length IN. |
| 1 | NAK | Device not ready, try again |
| 2 | STALL | Request refused or endpoint halted |
| 3 | TIMEOUT | No response. Value after `rst_n`. |
| 4 | CRC_ERR | Bad CRC16, bit stuffing or framing. Not ACKed. |
| 5 | PID_ERR | Damaged or unexpected PID, or more than 64 payload bytes. Not ACKed. |

### `0x1000_0004` write: DMA_ADDR

Bits 12:0 = byte address of the packet buffer in BRAM. The hardware advances it, so write it before every XFER. The engines ignore the upper bits. With `ENABLE_MSC=1`, [rtl/usb_msc_port.v](../rtl/usb_msc_port.v) watches the same write and the DMA port, and takes over the payload bytes when bit 31 is set. It also sits between the CPU and these registers: after each data packet it writes DMA_ADDR and XFER again by itself, so an engine needs nothing for this.

### `0x1000_0004` read: TIMER

| Bits | Name | Meaning |
|---|---|---|
| 9:0 | `sof_us` | Microseconds in the current frame, 0–999 |
| 20:10 | `ms_cnt` | Milliseconds, wraps at 2048 |

Runs all the time, including during `reset` and with `sof_en` = 0.

### `0x1000_0008` write: XFER

Starts one transfer. Ignored while `busy` = 1 or `reset` = 1.

| Bits | Name | Meaning |
|---|---|---|
| 0 | `is_tx` | 1 = OUT or SETUP, 0 = IN |
| 1 | `fs` | Speed of the target device: 1 = Full-Speed |
| 2 | `pre` | 1 = Low-Speed device behind a Full-Speed hub, send PRE. Only used when `fs` = 0. |
| 12:3 | `tx_len` | OUT/SETUP payload bytes, 0–64, without DATA PID. With `ENABLE_HS=1` up to 512, and for an IN 512 means that so many bytes are welcome |

`busy` reads 1 from the next clock on, so firmware can poll right after the write.

## Transfers

One XFER is one complete USB transaction. The hardware does the turnarounds, CRC16 both ways, and the ACK after good IN data. The firmware does everything above that: token CRC5, DATA0/DATA1, retries, NAK policy.

Packet buffer, at most 68 bytes:

| Offset | OUT / SETUP | IN |
|---|---|---|
| 0 | Token PID (`E1` / `2D`) | Token PID (`69`) |
| 1–2 | Address, endpoint, CRC5 | Address, endpoint, CRC5 |
| 3 | DATA PID (`C3` / `4B`) | First received byte |
| 4… | Payload | … |

* The DATA PID of an IN is not stored: received payload starts at offset 3.
* Bytes after an IN payload may be overwritten with its CRC16. The engine never writes more than 64 bytes, whatever the device sends.
* The buffer belongs to the hardware while `busy` = 1.
* A device that misses the ACK sends the same packet again. `data1` shows this: a repeat has the DATA0/DATA1 of the packet before. The drive firmware checks it, the HID polling does not.
* The SOF frame number is always 0. HID and MIDI devices do not need it.

## High-Speed

Only `usb_sie_ulpi` with `ENABLE_HS=1`. The firmware starts a bus reset as always. If the device answers with a chirp, the engine chirps back until the reset ends, and `hs` reads 1 from then on. Every transfer then goes out at High-Speed. A SOF goes out every 125 us, with a frame number that counts up every 1 ms.

* The engine takes or gives a byte on every clock, so BRAM and drive port need `DMA_FAST=1`.
* NYET counts as ACK, and PING is not used: a device without room answers the next OUT with NAK.
* `pre` = 1 makes a transfer a split, for a slower device behind a High-Speed hub. Bits 1:0 change their meaning, `res` can also be 6 = NYET (the hub is not done yet), and the packet buffer starts with the four bytes of the SPLIT token, so everything else moves up by 4.

| Bits 2:0 | Transfer | Packets |
|---|---|---|
| 5 | Start, OUT or SETUP | SPLIT, token, data, handshake from the hub |
| 7 | Start, IN. Complete, OUT or SETUP | SPLIT, token, handshake from the hub |
| 4 | Complete, IN | SPLIT, token, data or handshake from the hub. Data gets no ACK. |

* The firmware does the rest (`usb_split`): one start, then completes until the hub has the result. It announces every split as a control transfer, interrupt endpoints too. The hub then does not expect splits in fixed microframes.
* When the PHY reports a disconnect, `hs` and `attached` go to 0 and the PHY returns to Full-Speed.

## Timing

* With `sof_en` = 1, a transfer that would start at `sof_us` ≥ 896 waits for the next SOF, so it cannot run into it. `busy` stays 1 meanwhile.
* Always poll `busy`. How long a transfer or timeout takes is not part of the contract.

## Where the engines differ

| | `usb_sie_phy` | `usb_sie_ulpi` |
|---|---|---|
| No-response timeout | 12 us FS, 55 us LS | 31 us |
| `reset` during a transmitted packet | Cut off at once | Packet finishes, then SE0 |
| After `rst_n` | Ready at once | Sets up the PHY first, a transfer waits for it |

`busy` clears at once on `reset` in both.

## Hardware side

* CPU, BRAM and engine share one clock and one synchronous active-low reset.
* Register reads are combinational, writes take effect on the next clock.
* BRAM port: `dma_req` with `dma_we`, `dma_addr`, `dma_wdata`; the BRAM grants at once and answers with `dma_ack` (and `dma_rdata`) one clock later. The engine has priority over the CPU, because USB cannot wait.
