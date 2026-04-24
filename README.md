# Verilog Tour: miniGPU

Educational 4-lane SIMT processor in Verilog-2012.

The current design models a tiny CUDA-like warp: one shared instruction stream,
four replicated lane datapaths, per-lane register files, per-lane memory ports,
and a small integer ISA. The project is built to make GPU execution concepts
concrete at the RTL, simulation, synthesis, and layout levels.

## Current Status

- v0: complete integer SIMT core with `MOVLID`, ALU ops, load/store, and `HALT`
- v1: `BEQ`, `BNE`, `JAL`, and `JALR` tested, including call/return
- v2: `SHFL` XOR lane crossbar tested with a 4-lane reduction kernel
- Assembler available for `.s -> .hex` program generation and round-trip checks
- Passing simulations for counter, ALU, regfile, decoder, scalar core, SIMT,
  vector add, branch countdown, JAL/JALR call-return, and SHFL reduction
- Yosys-friendly flattened RTL is generated from canonical RTL by
  `miniGPU/tools/unpack2pack.py`
- OpenLane/Sky130 configs and comparison notes are included under
  `miniGPU/openlane/`

## Quick Start

```bash
cd miniGPU

make counter
make alu
make regfile
make decoder
make scalar
make simt
make minigpu
make branch
make jal
make shfl
make asm-check
make flat
make minigpu-flat
make shfl-flat
make yosys-top
```

Expected result: each simulation target prints `TEST PASSED`.

## Layout

```text
miniGPU/
  rtl/        canonical Verilog-2012 RTL
  tb/         Icarus Verilog testbenches
  programs/   assembly sources, program hex files, and data hex files
  tools/      assembler and unpacked-array-port flattener
  docs/       Verilog notes and generated architecture figures
  openlane/   Sky130/OpenLane configs, screenshots, and reports
```

## Toolchain

- Icarus Verilog (`iverilog`, `vvp`) for simulation
- Python 3 for assembler and RTL flattening tools
- Yosys and Graphviz for synthesis schematics
- OpenLane/Sky130 for physical layout experiments
- GTKWave for VCD inspection

The canonical source is `miniGPU/rtl/`. The `miniGPU/rtl_flat/` directory is
generated and intentionally not tracked.
