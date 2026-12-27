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

## Hardware

I designed the board in Altium Designer. It holds six isolated gate-drive channels, the power stage, and sockets for the FPGA and STM32 boards.

- [Main schematic](hardware/schematic-main.png)
- [Power stage](hardware/schematic-power-stage.png)
- One gate-drive channel, used six times: two IL260 digital isolators, then four resistor branches, each with a pair of IXDD609 drivers:

![Schematic of one gate-drive channel](hardware/schematic-gate-channel.png)

## Settings

| Setting | Value |
|---|---|
| Output frequency | 400 Hz |
| Switching frequency | 20 kHz |
| Modulation index | 0.9, with a 100 ms soft start |
| Dead time | 2 µs |
| Load per phase | 50 Ω and 17 mH, star connected |

The four mode switches are read only while the inverter is stopped. `0000` selects active gate driving. Any other value keeps that branch combination fixed through the edge, for comparison.

## Simulation

### VHDL testbench

`fpga/sim/tb_inverter.vhd` checks the design automatically:

- The two transistors in a phase are never on together, and dead time is at least 2 µs.
- Every edge on all six channels follows the gate-resistance schedule.
- The inverter does not start if the switch is already on at power-up, and stopping turns every channel off.

All checks pass in ModelSim 10.1d, including a 105 ms run that reaches full modulation (about 25,000 edges, shortest dead time 2.01 µs). The testbench also caught both faults I added on purpose: a halved dead time and a wrong resistance step.

Run it from `fpga/sim` with `vsim -c -do run.do`.

![Simulated turn-off: 32.2 Ω for 40 ns, 101 Ω for 70 ns, then 0.97 Ω](images/turnoff-timing.svg)

### LTspice

`ltspice/INV3P_SiC_lab.asc` models the three-phase inverter at 100 V. It uses 300 ns dead time, not the 2 µs in the FPGA.

The MOSFET model belongs to Infineon and is not included. Download the AIMZH120R040M1T model from Infineon and save it in the same folder as `Spice_Model_Infineon_AIMZHN120R040M1T_V1.0.lib`.

## Build

- FPGA: Intel Cyclone IV E, EP4CE6E22C8, with a 50 MHz clock
- Tool: Quartus Prime 24.1std Lite

Open `fpga/my_PWM.qpf` and run a full compilation. The design uses 761 logic elements (12%) and meets timing at 100 MHz.

Comments in the source code are in Vietnamese.

## Safety

This design switches a DC bus that can injure or kill. The pin assignments and timing are for one specific board. Check them against your own hardware, and test with the DC bus disconnected first.

## Licence

MIT. See [LICENSE](LICENSE).
