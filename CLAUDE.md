# KS10 FPGA

A re-implementation of the DEC KS10 (PDP-10) in a Cyclone V SoC on a Terasic
DE10-Nano, with a custom daughter board (SSRAM memory, RS-232 ports, SD card,
front panel). The KS10 runs the original DEC microcode. The console program
runs on the SoC's ARM processor (Linux) and talks to the KS10 through
memory-mapped registers.

Personal settings (paths, board address, local files) go in CLAUDE.local.md,
which is not committed.

## Layout

- `fpga/ks10/` - KS10 RTL: `cpu/`, `mem/`, `uba/` (Unibus adapters), `rh11/`,
  `rpxx/` (RP06/RM03 disks on the SD card, `rpxx/sd/sd.v`), `mt/` (TM03 tape),
  `dz11/`, `lp20/`, `dup11/`, `kmc11/`, `csl/` (console interface).
- `fpga/de10_top/quartus/` - Quartus project; bitstream in `output_files/de10_ks10.sof`.
- `fpga/testbench/` - simulation testbench, SD card model, disk and tape images.
- `fpga/Makefile` - synthesis and simulation; macros are documented at its top.
- `code/` - console program (C++), cross-compiled for the ARM.
- `maindec/` - MAINDEC diagnostics. `microcode/` - microcode sources.
- `Tape and Disk Images/` - OS tapes, disk images and the KS10 microcode tape.
- `hardware/` - KiCad boards. `legacy/` - old code, not built.

## Building

- Tools: Cygwin (make, awk), Quartus Prime Lite 18.1, Questa for simulation,
  the ARM cross g++ for the console.
- Claude's shell is Git Bash, which has no `make`. Run make through Cygwin's
  bash: `<cygwin>/bin/bash -lc 'cd <tree>/fpga && make quartus'`.
- Bitstream: `make quartus` in `fpga/`. Check `output_files/de10_ks10.sta.summary`
  for negative slack. `make pgm1` programs the FPGA over JTAG.
- Synthesis options are the `KS10_SYN` macros in `fpga/Makefile`.
- Console: `make` and `make console` in `code/` compile AND copy the binary to
  the board (`make xfer`). Don't run them. Compile only with:
  `arm-none-linux-gnueabihf-g++ -static -Os -W -Wall -pthread -pipe -Wformat=0 <CFILES from code/Makefile> -o console`

## Simulation

- `make DIAG=DSKAA vsim` (GUI) or `make DIAG=DSKAA questa` in `fpga/`.
- `./testsuite.sh [DIAG ...]` runs the batch regression; results in `testsuite/`.
- `SIM_DEFS=...` enables monitors (`SIM_RHMON`, `SIM_MEMMON`, `SIM_NXDMON`, ...);
  see the comments in `fpga/Makefile`.
- Diagnostic `.dat` files (`tmp/<diag>.dat`) are extracted from the diagnostic
  tape with `tools/tapeutils/t10backup` and `tools/sav2verilog/sav2verilog`.
  `fpga/Makefile` doesn't build them: run `make` in each tool directory first.
  Without them, use `make -o tmp/<diag>.dat ...` with an existing file.
- Run only ONE Questa simulation at a time. A Quartus build may run alongside it.
- Debug in simulation (with `$fwrite` traces) or with console register dumps.
  Don't use SignalTap.

## Rules

- Source files use CRLF line endings. Keep them. Never use `sed -i` on them
  (it has stripped CRLF before); use the Edit tool or a script that preserves CRLF.
- Claude can't reach the board. The person programs it (`make pgm1`), copies
  the console (`make xfer`) and pastes the console output back. Never copy
  anything to the board.
- Commit and push only when asked. One branch per fix; PRs go to `master`.
- Board-test a fix before committing it, and say plainly what was and wasn't
  verified.

## Hardware facts worth knowing

- Disks: each RP unit is a fixed 1 GiB slot on the SD card, at unit x 1 GiB
  (`sd.v`: sector address = {unit, LSA}). Units 6 (RP06) and 7 (RM03) are
  scratch for the disk diagnostics; the other units hold OS images.
- Tapes: SIMH `.tap` format. MTBOOT boots from the first on-line slave, not
  the one in location 40, so boot tapes go on slave 0.
- DSTUA asks for the slave type: answer TU77.
- References for what real hardware does: SIMH's PDP-10 device models
  (github.com/simh/simh, `PDP10/`), the DEC manuals and the diagnostic listings.
