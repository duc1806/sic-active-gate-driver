# Active gate driver for a three-phase SiC inverter

VHDL for a laboratory three-phase inverter with SiC MOSFETs. The FPGA generates the PWM and changes each transistor's gate resistance during switching, in 10 ns steps. This reduces voltage overshoot without slowing down the whole transition.

This is the FPGA part of my engineering thesis at Hanoi University of Science and Technology (December 2026). There is a summary on [my portfolio](https://duc1806.github.io/).

![Test bench with the inverter board, DC-link capacitors, inductors and load resistors](images/bench.jpg)

## Results

Turn-off measured in a double-pulse test at 100 V, 10 A:

| Gate drive | Overshoot | Turn-off delay |
|---|---|---|
| Fixed 32.2 Ω | 88 V | 84 ns |
| Fixed 69 Ω | 40 V | 271 ns |
| **Active: 32.2 Ω, then 101 Ω, then 0.97 Ω** | **40 V** | **82 ns** |

| Fixed 32.2 Ω | Active |
|---|---|
| ![Drain-source voltage peaking at 189 V](images/turnoff-conventional.png) | ![Drain-source voltage peaking at 140 V](images/turnoff-active.png) |

### Limits

- With all three phases running, peak voltage fell only about 3% (304 V to 294 V). The timing does not yet cover reverse recovery or coupling between phases.
- Only turn-off was measured. Switching energy was not, because the current probe had not been calibrated for offset and delay.
- The timing is fixed. It was chosen for 100 V, 10 A and does not adapt to load current.

## How it works

Each transistor has four parallel gate-drive branches (1, 69, 101 and 151 Ω, including about 1 Ω of driver output resistance). Each branch has its own enable signal, so the FPGA sets the gate resistance by choosing which branches are on.

| Edge | First | Then | Hold |
|---|---|---|---|
| Turn-on | 32.2 Ω, 0 to 30 ns | 151 Ω, 30 to 150 ns | 0.97 Ω |
| Turn-off | 32.2 Ω, 0 to 40 ns | 101 Ω, 40 to 110 ns | 0.97 Ω |

All blocks are in `fpga/my_PWM.vhd` and run at 100 MHz:

| Block | Purpose |
|---|---|
| `inv_cfg` | All user settings: frequencies, dead time, load, gate-resistance schedule |
| `inv_runctl` | Debounced run/stop switch. The inverter cannot start by itself after programming |
| `spwm3` | Three-phase sinusoidal PWM, soft start, dead time and interlock |
| `agd_ch` | Gate-resistance timing for one transistor (used six times) |
| `my_PWM` | Top level and PLL |

The per-channel enable and input-delay scheme comes from my earlier version of this design; `agd_ch` changes how the inputs behave at turn-off, to stop the transistor briefly turning back on.

## Settings

| Setting | Value |
|---|---|
| Output frequency | 400 Hz |
| Switching frequency | 20 kHz |
| Modulation index | 0.9, with a 100 ms soft start |
| Dead time | 2 µs |
| Load per phase | 50 Ω and 17 mH, star connected |

The four mode switches are read only while the inverter is stopped. `0000` selects active gate driving. Any other value keeps that branch combination fixed through the edge, for comparison.

## Build

- FPGA: Intel Cyclone IV E, EP4CE6E22C8, with a 50 MHz clock
- Tool: Quartus Prime 24.1std Lite

Open `fpga/my_PWM.qpf` and run a full compilation. The design uses 761 logic elements (12%) and meets timing at 100 MHz.

Comments in the source code are in Vietnamese.

## Safety

This design switches a DC bus that can injure or kill. The pin assignments and timing are for one specific board. Check them against your own hardware, and test with the DC bus disconnected first.
