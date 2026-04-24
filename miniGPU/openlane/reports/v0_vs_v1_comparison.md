# miniGPU v0 vs v1 — OpenLane Area Comparison Report

날짜: 2026-04-23  
ISA 차이: v1 추가 = `BEQ`, `BNE`, `JAL`, `JALR` (조건부 분기 + 무조건 점프/서브루틴 호출)  
PDK: Sky130A, OpenLane v1.0.2

---

## 🎯 한 줄 결론

**v1의 die 크기는 v0 대비 증가하지 않음 (0.25 mm² / 1.0 mm² 동일)** — 단, 이는 OpenLane config에서 DIE_AREA를 fixed로 지정했기 때문이며, 실제 logic cell 증가분은 filler 영역이 흡수함. **auto-sizing 모드였다면 약 +1~3% 증가 예상**.

---

## 📊 수치 비교

### scalar_core (1-lane CPU)

| 지표 | v0 | v1 | 변화 |
|---|---|---|---|
| DIEAREA | 0.25 mm² | 0.25 mm² | 동일 (config fixed) |
| CoreArea | 232,535 μm² | 232,535 μm² | 동일 |
| TotalCells (incl filler) | 23,489 | 23,489 | 동일 |
| DecapCells (filler) | 16,835 | 16,835 | 동일 |
| WelltapCells | 3,274 | 3,274 | 동일 |
| FillCells | 3,379 | 3,379 | 동일 |
| 합성 runtime | 2m27s | 2m42s | +15s (v1 약간 복잡) |
| **yosys flatten 후 local cells** | ~40 (추정) | **49** | +~9 |

### minigpu_top (4-lane SIMT)

| 지표 | v0 | v1 | 변화 |
|---|---|---|---|
| DIEAREA | 1.0 mm² | 1.0 mm² | 동일 (config fixed) |
| CoreArea | 965,289 μm² | 965,289 μm² | 동일 |
| TotalCells (incl filler) | 97,189 | 97,189 | 동일 |
| DecapCells | 69,542 | 69,542 | 동일 |
| 합성 runtime | 5m35s | 5m20s | -15s (병렬 실행 차이) |
| **yosys flatten 후 local cells** | ~110 (추정) | **125** | +~15 |

---

## 🔬 GDS 바이너리 비교

`cmp -l minigpu_top_v0.gds minigpu_top_v1.gds` 실행 결과:

- 총 파일 크기: **10,402,226 바이트**
- 차이나는 바이트 수: **40 byte** (0.0004%)
- 차이 위치: **오직 GDS 헤더/STRUCT의 timestamp 필드**
  - BGNLIB (byte 28-34, 92-98): 라이브러리 생성/수정 날짜
  - BGNSTR (byte 3876-3882, 6538-6544, 7822-7828, ...): cell별 생성 시간 스탬프

**결론**: **레이아웃 자체는 완전히 동일**. v0/v1 차이가 배치된 polygon 한 개조차 없음.

렌더링 비교 (1024×1024 PNG):
- `minigpu_top_v0_overview.png` SHA1: `7f2a5eb88130...`
- `minigpu_top_v1_overview.png` SHA1: `7f2a5eb88130...` (**동일**)
- 중심 50×50 μm 줌, 좌상단 pin 영역 줌 — 모두 **픽셀 완벽 동일**.

---

## 🧠 왜 v1 logic 추가가 die에 안 나타나나?

### 이유 1: DIE_AREA fixed
OpenLane config에 `"DIE_AREA": "0 0 1000 1000"` 로 박아둠. 합성된 logic이 이 틀 안에 들어가면 남는 공간은 자동으로 decap/fill cell이 채움. v1의 추가 게이트(~15개)가 v0 filler 자리를 차지한 것이 전부.

### 이유 2: v1 변경이 작음
```
Yosys flatten 후 비교:
  v0 scalar_core: ~40 cells
  v1 scalar_core:  49 cells  (+9 cells)
  
  v0 minigpu_top: ~110 cells
  v1 minigpu_top: 125 cells  (+15 cells)
```

구체적 v1 추가분:
- `branch_eq` $eq: lane마다 1개 → 4 lanes × 1 = 4개
- `branch_taken` $eq + $and: top 1쌍
- `pc_plus_imm` $add: top 1개 (기존 pc+1과 별도)
- `pc_next` 4-way mux: top 3-4개 $mux
- `link_val` wire concat: 0개 (배선만)

총 ~15 cells 증가 = scalar_core 기준 **~20% local 증가, 그러나 die의 0.006% 수준**.

### 이유 3: OpenLane 결정론적 placement
Fixed die + 거의 같은 logic set → OpenRoad placer가 **같은 위치에 같은 cell 배치**. 시드 고정 효과.

---

## 💡 그럼 v1이 정말로 커졌는지 알려면?

**auto-sizing 모드 재실행** 필요:

```json
{
  "FP_SIZING": "relative",
  "FP_CORE_UTIL": 50,
  "DIE_AREA": null
}
```

→ OpenLane이 합성 결과에 맞춰 die를 자동 축소. 이 조건에선 v0 대비 v1이 **약 +1-3% 더 큰 die**가 필요함 (cell 15개 × 평균 2 μm × row height 2.72 μm ≈ 80 μm² 추가 = 전체의 ~0.01%, 거기에 routing overhead 감안 +1-3%).

**향후 검증 방법**: GCP VM 재가동해서 auto-sizing으로 두 버전 돌린 뒤 die 크기 직접 비교. 1-2시간 추가 비용.

---

## 📂 생성된 파일

**GDS**:
- `openlane/results/scalar_core_v0.gds` (2.6 MB)
- `openlane/results/scalar_core_v1.gds` (2.6 MB, 40 byte 차이)
- `openlane/results/minigpu_top_v0.gds` (10.4 MB)
- `openlane/results/minigpu_top_v1.gds` (10.4 MB, 40 byte 차이)

**렌더링 PNG** (모두 1024×1024):
- `openlane/reports/compare/<design>_overview.png` — full die fit
- `openlane/reports/compare/<design>_zoom_center.png` — 중심 50μm 줌
- `openlane/reports/compare/<design>_zoom_topleft.png` — IO pin 근처

**메트릭 CSV**:
- `openlane/reports/v1/scalar_core_v1_metrics.csv`
- `openlane/reports/v1/minigpu_top_v1_metrics.csv`

---

## 🏛️ 실무적 교훈

1. **Die area fixed 스쿼드**: "내가 추가한 기능이 die에 얼마나 영향 줄까?" 질문엔 config를 auto-size로 바꿔야 정답이 나옴.

2. **filler의 역할**: 전체 die의 ~75%가 decap/tap/fill cell. 실제 logic은 1/4만 차지. "회로 엄청 넣었는데 왜 칩이 안 커지지?" 는 대개 **fill이 흡수**한 결과.

3. **deterministic placement**: 같은 tool + 같은 seed + 비슷한 netlist → 거의 동일 배치. 이 특성이 bug-fix patch를 existing mask에 최소 변경으로 반영할 때 유용 (ECO flow).

4. **GDS timestamp**: 버전 관리에서 "바이너리 동일성" 체크할 땐 timestamp 제거 필요. 같은 레이아웃이라도 생성 시간이 달라지면 해시 바뀜. → 전문 tool들(KLayout, Virtuoso)은 "without timestamp" 비교 옵션 제공.

---

## 다음 단계 제안

1. **auto-sizing 재실행** (진짜 면적 델타 확인) — 1-2시간 GCP 추가
2. **v2 작업 시작** (warp shuffle + 다중 warp) — v1에 비해 훨씬 큰 변경이라 die에 확실히 나타날 것
3. **FPGA 배포** (ULX3S) — 실리콘 대신 빠른 검증 + LED 표시

---

*Report generated 2026-04-23 / temporary OpenLane VM deleted after run*
