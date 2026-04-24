# miniGPU-v0 Visualizations

총 7장의 다이어그램. 추천 감상 순서는 **"큰 그림 → 계층 → 게이트"** 로 내려오는 방향.

---

## 1. 아키텍처 (이것부터 보세요)

### [`architecture.svg`](architecture.svg) — SIMT 스토리 한 장
손으로 그린 다이어그램. **broadcast vs lane-local** 을 시각화한 Phase 3~4의 개념도.

- **파란 블록 (위)**: CONTROL PATH — singleton. PC, IMem, Decoder, halted_r.
- **노란 블록 ×4 (중앙)**: DATAPATH — REPLICATED. 각 lane이 자기 RF+ALU+WB mux를 가짐.
- **회색 실린더 (아래)**: DMEM — 4-port.
- **파란 굵은 선**: broadcast (decoder → 모든 lane, 같은 값).
- **빨간 점선**: per-lane DMEM 접근 (lane마다 독립 주소).

→ **"이 그림이 CUDA SIMT의 하드웨어 실체"**.

### [`hierarchy.svg`](hierarchy.svg) — 모듈 인스턴스화 트리
"누가 누구를 생성하는가"의 계층 구조. 빠른 참조용.

- `minigpu_top` → {imem, decoder, dmem, lanes[0..3]}
- `lanes[i]` → {regfile, alu}

---

## 2. Yosys 합성 schematics (실제 게이트/플립플롭 레벨)

Yosys가 Verilog를 합성한 결과. **진짜 실리콘에서 뭐가 만들어지는가**를 보여줌.

### [`yosys_alu.svg`](yosys_alu.svg) — 가장 단순
- 4:1 MUX + 가산기 + 감산기 + 곱셈기.
- 순수 combinational — flip-flop 0개.
- "`reg y`로 선언했는데 왜 FF가 없나?" → `always @(*)`라서. Phase 0 crash doc §1의 실물 확인.

### [`yosys_regfile.svg`](yosys_regfile.svg) — Flip-flop + MUX
- 8개의 32-bit FDRE (flip-flop array) = 정확히 8×32 = 256 개 FF.
- Read port 2개 → 8:1 MUX ×2 (주소 디코딩).
- Write 쪽: rd_addr 디코더 + FF write enable.
- **R0 처리**: 읽기는 쓰지 않고 0 상수 인젝션. 쓰기는 we가 `rd_addr != 0` 으로 게이트됨.

### [`yosys_decoder.svg`](yosys_decoder.svg) — 순수 조합
- opcode[3:0] → 10개의 제어 신호. case 문이 게이트 논리로 풀림.
- 이것도 flip-flop 0개.

### [`yosys_lane.svg`](yosys_lane.svg) — 한 lane 통째로
- regfile (256 FF) + alu (combinational) + WB mux (combinational).
- `is_movlid ? LANE_ID : is_mem_re ? mem_rdata : alu_y` 우선순위 MUX가 보임.
- Phase 3에서 4번 복제되는 바로 그 블록.

### [`yosys_scalar_core.svg`](yosys_scalar_core.svg) — 1-lane 통합 top
- Phase 2의 최종 결과물. PC (8 FF) + halted_r (1 FF) + imem + decoder + regfile + alu.
- 1-lane CPU의 실리콘.
- `pc`가 clock input에 연결된 adder로 `pc+1` 만들고, is_halt일 때 그 경로를 차단하는 MUX 패턴이 보임.

### [`yosys_minigpu_top.svg`](yosys_minigpu_top.svg) — 🏆 **Full 4-lane SIMT 실리콘**
- miniGPU 전체의 합성 schematic. 가장 복잡 (~340KB SVG).
- **어떻게 생성했나**: dmem.v의 unpacked array port를 yosys가 파싱 못 해서, `tools/unpack2pack.py` 를 직접 짜서 unpacked→packed 자동 변환. 변환된 `rtl_flat/` 를 yosys로 합성.
- 이 schematic에서 보이는 것:
  - 4개의 `lane` 서브 블록 (generate replicated)
  - 1개의 `imem` + `decoder` (singleton, broadcast)
  - 1개의 `dmem` with 4개 port (4×32 = 128-bit packed addr/wdata/rdata wires)
  - PC adder + halted_r FF + 전체 제어 signal fan-out
- **miniGPU의 최종 실리콘 모습**.

---

## 3. 감상 포인트 (CUDA 엔지니어 관점)

### (a) ALU 1개 vs 4개
yosys_alu.svg (한 개) 와 yosys_lane.svg (lane 1개) 를 보고, "이게 miniGPU에선 4배 복제" 임을 상상. H100 SM에선 32 lane × 여러 warp 분의 ALU가 실리콘 큰 영역을 차지.

### (b) RegFile의 "생각보다 큼"
yosys_regfile.svg — 8×32 = 256 FF. 작아 보이지만, **GPU 스케일** 에선 lane당 엄청나게 큼 (occupancy 결정). H100: SM당 RF = 256 KB (~2 M FF 상당). miniGPU 대비 2048배.

### (c) Decoder가 얼마나 싼가
yosys_decoder.svg — 순수 조합 게이트 한 줌. 이게 **broadcast 되므로 lane 수를 늘려도 이 비용은 고정**. 진짜 GPU warp scheduler의 가성비가 좋은 이유.

### (d) HALT latch의 단순함
yosys_scalar_core.svg에서 `halted_r` 는 플립플롭 1개. 이 1비트가 PC adder의 clock enable을 끊는 구조. 단순하지만 warp retirement의 핵심.

---

## 4. 보기 방법

```bash
# macOS: 전부 한번에 미리보기로
open docs/figures/*.svg

# 개별로
open docs/figures/architecture.svg

# 브라우저에서 (더 좋은 zoom)
open -a Safari docs/figures/architecture.svg
```

`.svg`는 벡터라 무한 확대 가능 — yosys 합성 그림은 복잡해서 꼭 zoom해서 보세요.
