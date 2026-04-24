# Verilog 5분 크래시 (miniGPU-v0 전용)

> 이 문서는 CUDA/시스템 프로그래밍은 익숙하되 HDL은 처음인 사람을 위해, miniGPU-v0를 짜는 데 필요한 최소 어휘만 정리. 문법 교과서가 아니라 **"하드웨어로 어떻게 매핑되는가"** 관점.

---

## 1. `reg` vs `wire` — 가장 자주 헷갈림

**중요**: `reg`는 하드웨어 register(flip-flop)가 **아니다**. `reg`는 그냥 _"procedural 블록(`always`/`initial`) 안에서 LHS가 될 수 있는 변수"_ 라는 언어적 선언.

- `wire` — continuously driven. `assign`의 LHS. 값 저장 안 함. C의 `const expr` 느낌.
- `reg`  — procedural 블록 LHS 가능. 실제 flip-flop 여부는 **어느 `always` 블록에서 대입됐는가**가 결정.

| 선언 | 블록 | 합성 결과 |
|---|---|---|
| `reg [7:0] x;` + `always @(posedge clk) x <= ...;` | sequential | **flip-flop 8개** |
| `reg [7:0] x;` + `always @(*) x = ...;` | combinational | **조합 논리 (게이트)** |
| `wire [7:0] x;` + `assign x = ...;` | - | **조합 논리** |

→ `reg`로 선언했다고 flip-flop 아님. **`posedge clk`에서 쓰였는가**가 관건.

---

## 2. `always @(posedge clk)` vs `always @(*)`

### 2.1 Sequential: `always @(posedge clk)`
- 클럭 edge에서만 LHS 업데이트.
- **반드시 `<=` (non-blocking)** 사용.
- 합성 시 LHS마다 flip-flop 생성.

```verilog
always @(posedge clk) begin
    if (rst) count <= 8'd0;
    else     count <= count + 1;
end
```

### 2.2 Combinational: `always @(*)`
- sensitivity가 자동 추론 (`*`).
- **`=` (blocking)** 사용.
- 합성 시 조합 게이트.
- LHS는 조건문 **모든 경로에서 할당**되어야 함 (안 그러면 latch 추론됨 — 버그).

```verilog
always @(*) begin
    case (op)
        2'b01: y = a + b;
        2'b10: y = a - b;
        default: y = a;       // ← default 빠지면 latch 생김
    endcase
end
```

---

## 3. Blocking `=` vs Non-blocking `<=` — 철칙

### 왜 중요한가
시뮬레이터의 이벤트 큐 모델 때문에, sequential 블록에서 `=`를 쓰면:
- 시뮬레이션 결과가 블록 순서에 의존 (race).
- 실제 하드웨어(병렬로 flip-flop이 동시 샘플)와 다르게 동작 가능.
- **합성과 시뮬레이션이 다른 결과** → 디버깅 지옥.

### 규칙
| 블록 종류 | 연산자 |
|---|---|
| `always @(posedge clk)` (sequential) | `<=` **non-blocking** |
| `always @(*)` (combinational) | `=` **blocking** |
| `initial` (TB 전용) | `=` 아무거나 가능 (시뮬레이션 편의) |

### 직관 (CUDA 쪽 비유)
- `<=`는 _"이 사이클 끝(클럭 edge)에서 모두 동시에 커밋"_ — 모든 lane이 같은 시점에 register 업데이트하는 lockstep과 동일한 의미론.
- `=`는 _"즉시 값 반영, 다음 줄에서 바로 보임"_ — 순차 실행 (C처럼).

---

## 4. 시뮬레이션 전용 시스템 태스크

합성 안 됨. TB에서만 사용.

| 태스크 | 용도 |
|---|---|
| `$display("...", a, b);` | `printf` 비슷. 시뮬 시간에 출력. |
| `$monitor(...)` | 인자 중 하나라도 바뀌면 출력 (watch-style). |
| `$dumpfile("waves/x.vcd");` | VCD 파일 경로 지정. |
| `$dumpvars(0, tb);` | `tb` 계층 **전체** (0 = 모든 하위) 덤프. |
| `$readmemh("file.hex", mem);` | 파일에서 hex 값 읽어 메모리 초기화. |
| `$finish;` | 시뮬레이션 종료. |
| `$time` | 현재 시뮬 시간 (timescale 단위). |

---

## 5. Synthesizable subset 경계 — 합성 가능 vs 시뮬레이션 전용

miniGPU-v0는 시뮬레이션만 목표라 엄격히 지킬 필요 없지만, 습관 형성 차원에서:

### 합성 가능
- `always @(posedge clk)`, `always @(*)`, `assign`
- `if/else`, `case`
- `for` (unroll됨 — loop bound이 compile-time 상수일 때만)
- `generate ... endgenerate`
- 산술/논리 연산자 (`+ - * & | ^ ~` 등)

### 합성 불가 (TB 전용)
- `initial` (ASIC 불가, FPGA 제한적)
- `#delay` (`#10 clk = ~clk;` 같은 것)
- `$display`, `$dumpvars` 등 시스템 태스크
- `force`/`release`
- 파일 I/O (`$readmemh`는 FPGA bitstream에선 특수 처리)

---

## 6. 흔한 함정 체크리스트

1. `reg`는 flip-flop이 아님 (§1).
2. Sequential에서 `=` 쓰면 race. 항상 `<=` (§3).
3. Combinational `case`에서 `default` 빠뜨리면 **latch 생김** (§2.2).
4. `wire`는 무조건 driver 필요. 미연결이면 `z` (high-impedance).
5. `always` 블록 **두 개**가 같은 변수에 쓰면 multi-driver 에러.
6. TB에서 `$dumpfile`을 `initial`에서 설정 안 하면 VCD 안 나옴.
7. `for` 루프는 combinational에서 unroll. 시뮬-only loop는 zero-time 실행 (시간 경과 없음).

---

## 7. miniGPU에서 앞으로 쓸 패턴 3개

### 7.1 동기 reset + counter (Phase 0)
```verilog
always @(posedge clk) begin
    if (rst) count <= 0;
    else     count <= count + 1;
end
```

### 7.2 Combinational ALU (Phase 1)
```verilog
always @(*) begin
    case (op)
        2'b01: y = a + b;
        2'b10: y = a - b;
        2'b11: y = a * b;
        default: y = a;
    endcase
end
```

### 7.3 Generate으로 lane 복제 (Phase 3)
```verilog
genvar i;
generate
    for (i = 0; i < NUM_LANES; i = i + 1) begin : lanes
        lane u_lane (.lane_id(i[31:0]), ...);
    end
endgenerate
```

이 세 가지 패턴이 miniGPU 전체의 90%를 차지함.
