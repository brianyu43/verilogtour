# Verilog Tour: miniGPU

Educational 4-lane SIMT processor in Verilog-2012.

The current design models a tiny CUDA-like warp: one shared instruction stream,
four replicated lane datapaths, per-lane register files, per-lane memory ports,
and a small integer ISA. The project is built to make GPU execution concepts
concrete at the RTL, simulation, synthesis, and layout levels.

## Current Status

- v0: complete integer SIMT core with `MOVLID`, ALU ops, load/store, and `HALT`
- v1: branch/jump datapath added with `BEQ`, `BNE`, `JAL`, and `JALR`
- Passing simulations for counter, ALU, regfile, decoder, scalar core, SIMT,
  vector add, and branch countdown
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
make flat
make minigpu-flat
make yosys-top
```

Expected result: each simulation target prints `TEST PASSED`.

## Layout

```text
miniGPU/
  rtl/        canonical Verilog-2012 RTL
  tb/         Icarus Verilog testbenches
  programs/   hand-encoded program hex files
  tools/      unpacked-array-port flattener for Yosys/OpenLane
  docs/       Verilog notes and generated architecture figures
  openlane/   Sky130/OpenLane configs, screenshots, and reports
```

## Toolchain

- Icarus Verilog (`iverilog`, `vvp`) for simulation
- Yosys and Graphviz for synthesis schematics
- OpenLane/Sky130 for physical layout experiments
- GTKWave for VCD inspection

The canonical source is `miniGPU/rtl/`. The `miniGPU/rtl_flat/` directory is
generated and intentionally not tracked.
