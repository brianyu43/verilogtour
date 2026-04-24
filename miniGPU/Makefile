#==============================================================================
# miniGPU-v0 Makefile
#   - Icarus Verilog(-g2012) + vvp 기반 시뮬레이션
#   - Phase가 진행될수록 target이 추가됨. 지금은 Phase 0의 counter만 활성.
#==============================================================================

IVFLAGS  = -g2012 -Wall
BUILD    = build
WAVES    = waves
ASM      = python3 tools/asm.py

# ---- 공통 디렉토리 보장 -----------------------------------------------------
$(BUILD):
	@mkdir -p $(BUILD)
$(WAVES):
	@mkdir -p $(WAVES)

# ---- Assembler round-trip checks -------------------------------------------
ASM_PROGRAMS := scalar_sum movlid_test vector_add branch_countdown jal_jalr_test shfl_reduce
ASM_CHECK_HEX := $(patsubst %,$(BUILD)/asm/%.hex,$(ASM_PROGRAMS))

$(BUILD)/asm:
	@mkdir -p $(BUILD)/asm

$(BUILD)/asm/%.hex: programs/%.s tools/asm.py | $(BUILD)/asm
	$(ASM) $< -o $@

asm-check: $(ASM_CHECK_HEX)
	@for p in $(ASM_PROGRAMS); do \
		echo "asm-check $$p"; \
		awk '/^[[:xdigit:]]{8}/ { print toupper(substr($$0, 1, 8)) }' programs/$$p.hex > $(BUILD)/asm/$$p.expected; \
		awk '/^[[:xdigit:]]{8}/ { print toupper(substr($$0, 1, 8)) }' $(BUILD)/asm/$$p.hex > $(BUILD)/asm/$$p.actual; \
		diff -u $(BUILD)/asm/$$p.expected $(BUILD)/asm/$$p.actual || exit 1; \
	done
	@echo "==== TEST PASSED (asm-check) ===="

# ---- Phase 0: counter ------------------------------------------------------
counter: | $(BUILD) $(WAVES)
	iverilog $(IVFLAGS) -o $(BUILD)/tb_counter tb/tb_counter.v rtl/counter.v
	vvp $(BUILD)/tb_counter

# ---- Phase 1: ALU ----------------------------------------------------------
alu: | $(BUILD) $(WAVES)
	iverilog $(IVFLAGS) -o $(BUILD)/tb_alu tb/tb_alu.v rtl/alu.v
	vvp $(BUILD)/tb_alu

# ---- Phase 1: Register File ------------------------------------------------
regfile: | $(BUILD) $(WAVES)
	iverilog $(IVFLAGS) -o $(BUILD)/tb_regfile tb/tb_regfile.v rtl/regfile.v
	vvp $(BUILD)/tb_regfile

waves-alu:
	gtkwave $(WAVES)/alu.vcd &
waves-regfile:
	gtkwave $(WAVES)/regfile.vcd &

# ---- Phase 2: Decoder standalone test --------------------------------------
decoder: | $(BUILD) $(WAVES)
	iverilog $(IVFLAGS) -o $(BUILD)/tb_decoder tb/tb_decoder.v rtl/decoder.v
	vvp $(BUILD)/tb_decoder

# ---- Phase 2: Scalar Core --------------------------------------------------
scalar: | $(BUILD) $(WAVES)
	iverilog $(IVFLAGS) -o $(BUILD)/tb_scalar tb/tb_scalar_core.v \
		rtl/scalar_core.v rtl/imem.v rtl/decoder.v rtl/regfile.v rtl/alu.v
	vvp $(BUILD)/tb_scalar

waves-scalar:
	gtkwave $(WAVES)/scalar_core.vcd &

# ---- Phase 3: SIMT MOVLID test (DMEM 없이) ---------------------------------
simt: | $(BUILD) $(WAVES)
	iverilog $(IVFLAGS) -o $(BUILD)/tb_simt tb/tb_simt.v \
		rtl/minigpu_top.v rtl/lane.v rtl/dmem.v rtl/imem.v rtl/decoder.v \
		rtl/regfile.v rtl/alu.v
	vvp $(BUILD)/tb_simt

# ---- v1: branch loop test (BNE-based countdown) ---------------------------
branch: | $(BUILD) $(WAVES)
	iverilog $(IVFLAGS) -o $(BUILD)/tb_branch tb/tb_branch.v \
		rtl/minigpu_top.v rtl/lane.v rtl/dmem.v rtl/imem.v rtl/decoder.v \
		rtl/regfile.v rtl/alu.v
	vvp $(BUILD)/tb_branch

waves-branch:
	gtkwave $(WAVES)/branch.vcd &

# ---- v1: JAL/JALR call-return test ----------------------------------------
jal: | $(BUILD) $(WAVES)
	iverilog $(IVFLAGS) -o $(BUILD)/tb_jal tb/tb_jal.v \
		rtl/minigpu_top.v rtl/lane.v rtl/dmem.v rtl/imem.v rtl/decoder.v \
		rtl/regfile.v rtl/alu.v
	vvp $(BUILD)/tb_jal

waves-jal:
	gtkwave $(WAVES)/jal.vcd &

# ---- v2: XOR SHFL reduction test ------------------------------------------
shfl: | $(BUILD) $(WAVES)
	iverilog $(IVFLAGS) -o $(BUILD)/tb_shfl tb/tb_shfl.v \
		rtl/minigpu_top.v rtl/lane.v rtl/dmem.v rtl/imem.v rtl/decoder.v \
		rtl/regfile.v rtl/alu.v
	vvp $(BUILD)/tb_shfl

waves-shfl:
	gtkwave $(WAVES)/shfl.vcd &

# ---- Phase 4: Full SIMT + DMEM + Vector Add --------------------------------
minigpu: | $(BUILD) $(WAVES)
	iverilog $(IVFLAGS) -o $(BUILD)/tb_minigpu tb/tb_minigpu.v \
		rtl/minigpu_top.v rtl/lane.v rtl/dmem.v rtl/imem.v \
		rtl/decoder.v rtl/regfile.v rtl/alu.v
	vvp $(BUILD)/tb_minigpu

# ---- Phase 5+: yosys-friendly flat RTL (unpacked -> packed ports) ----------
# Uses tools/unpack2pack.py to regenerate rtl_flat/ from rtl/
RTL_SRCS := $(wildcard rtl/*.v)
RTL_FLAT := $(patsubst rtl/%.v,rtl_flat/%.v,$(RTL_SRCS))

rtl_flat/%.v: rtl/%.v tools/unpack2pack.py
	@mkdir -p rtl_flat
	python3 tools/unpack2pack.py $< -o $@ --quiet

flat: $(RTL_FLAT)

# Simulation using flat RTL (should produce identical results)
minigpu-flat: flat | $(BUILD) $(WAVES)
	iverilog $(IVFLAGS) -o $(BUILD)/tb_minigpu_flat tb/tb_minigpu.v \
		rtl_flat/minigpu_top.v rtl_flat/lane.v rtl_flat/dmem.v rtl_flat/imem.v \
		rtl_flat/decoder.v rtl_flat/regfile.v rtl_flat/alu.v
	vvp $(BUILD)/tb_minigpu_flat

shfl-flat: flat | $(BUILD) $(WAVES)
	iverilog $(IVFLAGS) -o $(BUILD)/tb_shfl_flat tb/tb_shfl.v \
		rtl_flat/minigpu_top.v rtl_flat/lane.v rtl_flat/dmem.v rtl_flat/imem.v \
		rtl_flat/decoder.v rtl_flat/regfile.v rtl_flat/alu.v
	vvp $(BUILD)/tb_shfl_flat

# Yosys synthesis schematics
yosys-top: flat
	yosys -q -p "read_verilog -sv rtl_flat/alu.v rtl_flat/regfile.v rtl_flat/imem.v rtl_flat/decoder.v rtl_flat/dmem.v rtl_flat/lane.v rtl_flat/minigpu_top.v; hierarchy -top minigpu_top; proc; opt; show -format dot -prefix docs/figures/yosys_minigpu_top -viewer false"
	dot -Tsvg docs/figures/yosys_minigpu_top.dot > docs/figures/yosys_minigpu_top.svg
	@echo "Generated docs/figures/yosys_minigpu_top.svg"

waves-simt:
	gtkwave $(WAVES)/simt.vcd &
waves-minigpu:
	gtkwave $(WAVES)/minigpu.vcd &

# ---- GTKWave 열기 ----------------------------------------------------------
waves-counter:
	gtkwave $(WAVES)/counter.vcd &

clean:
	rm -rf $(BUILD)/* $(WAVES)/*.vcd

.PHONY: counter alu regfile decoder scalar simt minigpu branch jal shfl asm-check flat minigpu-flat shfl-flat yosys-top waves-counter waves-alu waves-regfile waves-scalar waves-simt waves-minigpu waves-branch waves-jal waves-shfl clean
