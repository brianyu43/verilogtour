# miniGPU Tools

## `asm.py` — miniGPU assembler

`asm.py` converts a small assembly syntax into the 32-bit `.hex` files loaded by
`$readmemh`.

```bash
python3 tools/asm.py programs/vector_add.s -o build/asm/vector_add.hex
make asm-check
```

Supported instructions:

```asm
NOP
ADD    R3, R1, R2
SUB    R3, R1, R2
MUL    R3, R1, R2
ADDI   R2, R0, -1
LD     R2, R1, 16
ST     R4, R1, 32
MOVLID R1
BEQ    R2, R0, done
BNE    R2, R0, loop
JAL    R7, subroutine
JALR   R0, R7, 0
SHFL   R3, R2, 1
HALT
```

Notes:
- Registers are `R0..R7`.
- Immediates accept decimal, hex (`0x10`), and negative values.
- `BEQ`, `BNE`, and `JAL` labels assemble to `target_pc - current_pc`.
- `ST Rsrc, Rbase, imm` encodes `rd=0`, `rs1=Rbase`, `rs2=Rsrc`.
- `SHFL Rdst, Rsrc, imm` uses XOR lane selection: `src_lane = lane_id ^ imm[1:0]`.

`make asm-check` assembles all tracked `.s` programs and compares the generated
instruction words against the checked-in `.hex` files.

## `unpack2pack.py` — Verilog unpacked-array port flattener

> Source-to-source transformer that rewrites unpacked array ports and wires
> into packed-vector equivalents, for yosys/OpenLane compatibility.

## 왜 만들었나

[Yosys](https://yosyshq.net/yosys/) 는 IEEE 1800 SystemVerilog의 unpacked array
port 문법(`input wire [31:0] addr [0:3]`)을 파싱하지 못합니다 (2026년 기준
여전히 미지원). 상업 툴(Synopsys DC, Cadence Genus) 은 완벽 지원. 

miniGPU-v0 프로젝트에서 `dmem.v` 가 multi-port 메모리 의도를 명확히
드러내려 unpacked array로 선언됐기에, 오픈소스 합성 flow로 가려면 변환이
필요했습니다. 이 도구가 그 변환을 자동화합니다.

## 무슨 일을 하나

### 선언 변환
```verilog
// before (unpacked, pretty)
input  wire [31:0] addr [0:3]

// after (packed, yosys-friendly)
input  wire [127:0] addr
```

### 참조 변환
```verilog
addr[i]           →  addr[(i)*32 +: 32]
addr[i][7:0]      →  addr[(i)*32 +: 8]
addr[i][3]        →  addr[(i)*32+3]
```

### `W=1` 최적화
1-bit unpacked array (`wire X [0:3]`) 는 선언만 `wire [3:0] X` 로 바꾸고
참조 `X[i]` 는 그대로 둠 (packed 1-bit bus에서 bit-select와 syntactically 동일).

### 메모리 보호
`reg [W-1:0] X [0:D-1]` 는 메모리로 인식, 손대지 않음. Yosys는 이 패턴을
RAM으로 정확히 추론하므로 변환 불필요.

## 사용법

```bash
# 단일 파일 → stdout
python3 unpack2pack.py rtl/dmem.v

# 단일 파일 → 지정 경로
python3 unpack2pack.py rtl/dmem.v -o rtl_flat/dmem.v

# 여러 파일을 각각 foo_flat.v 로
python3 unpack2pack.py -i rtl/*.v
```

Makefile 통합 (miniGPU):
```bash
make flat         # rtl/*.v → rtl_flat/*.v 생성
make minigpu-flat # flat 버전으로 시뮬 (결과 동일 검증)
make yosys-top    # 전체 minigpu_top 합성 schematic 생성
```

## 스코프

### 처리 가능
- 1차원 unpacked array (`[A:B]`)
- packed width가 리터럴(`[31:0]`) 또는 심볼릭(`[W-1:0]`) 모두 OK
- 포트 선언 + 모듈 스코프 `wire` 선언
- 모듈 인스턴스화의 named-port 연결 (`.port(array_name[i])`)
- 공백·주석 보존 (round-trip 가능한 lexer)

### 처리 안 함
- 다차원 unpacked (`X [0:3][0:1]`) — miniGPU에서 불필요
- `package`, `class`, `interface`, `struct`, `union`
- `generate`-조건부 포트 모양
- `reg` 배열을 포트로 (메모리 추정이라 의도적 제외)
- 전처리기 지시어 (\`ifdef 등)

## 구현

약 500 줄의 Python 단일 파일. 의존성 없음 (표준 라이브러리만).

구조:
1. **Tokenizer** (정규식 기반, 공백·주석 보존)
2. **Module scanner** (`module`/`endmodule`, 포트 리스트, body 스팬 파악)
3. **Declaration parser** (포트 + body 순회, 각 `, ; separated` 선언 분석)
4. **Symbol table** (unpacked array 이름 → `(packed_W, unpacked_range)`)
5. **Rewriter** (선언 + 참조 편집 엣지 생성)
6. **Emitter** (토큰 스트림을 편집 적용 후 재직렬화)

### 테스트 케이스

miniGPU-v0 전체 flow가 end-to-end 검증:

```bash
make minigpu       # 원본 (unpacked) 시뮬
make minigpu-flat  # flat 버전 시뮬
# 둘 다 TEST PASSED (vector_add) 출력 → behavioral equivalence 확인

make yosys-top     # yosys가 이제 전체 top을 합성 → docs/figures/yosys_minigpu_top.svg
```

## 확장 아이디어

- `rewrite_references` 에 에일리어스 추적 추가 (`wire [31:0] alias = addr[i];`)
- 다차원 unpacked 지원
- 파일에 `// unpack2pack: preserve` 같은 pragma로 예외 지정
- 품질: AST 기반 파서로 교체 (현재는 토큰 스트림 + 깊이 추적)

## 라이선스

MIT — 자유롭게 사용·수정·재배포. `tools/unpack2pack.py` 한 파일만 복사하면 독립 사용 가능.
