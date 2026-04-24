//=============================================================================
// lane.v — 한 lane의 datapath (RF + ALU + write-back mux)
//
//  Role      : Phase 1/2의 scalar_core에서 "datapath 부분"만 분리한 것.
//              이 모듈은 N번 복제되며 각 인스턴스는 고유한 LANE_ID를 가진다.
//              control 신호 (addr, alu_op, reg_we, use_imm, is_movlid 등)는
//              top level의 decoder에서 **broadcast** 되어 들어옴 — 모든 lane이
//              같은 값을 받음. 값이 lane마다 달라지는 유일한 근원은:
//                (1) LANE_ID 상수   (MOVLID가 이를 RF로 씀)
//                (2) 자기 RF에 누적된 과거 write 결과
//
//  Ports
//  -----
//    clk, rst                         : 공통
//    (broadcast from decoder)
//      rs1_addr, rs2_addr, rd_addr    : 3b, 모든 lane 동일
//      imm_ext                        : 32b sign-extended immediate
//      alu_op                         : 4b ALU 제어
//      reg_we                         : RF write enable (HALT 게이팅도 top에서 AND)
//      use_imm                        : ALU B = imm이면 1, rs2면 0
//      is_movlid                      : write-back source를 LANE_ID로
//      is_jump       (v1)             : JAL/JALR일 때 write-back을 link_val로
//      link_val      (v1)             : PC+1 값 (top이 계산해 broadcast)
//      is_shfl       (v2)             : write-back을 shfl_rdata로
//      shfl_rdata    (v2)             : top의 lane crossbar가 선택한 값
//
//    (per-lane, DMEM 인터페이스 — Phase 3에선 미사용, Phase 4에서 활성화)
//      mem_rdata [31:0]               : DMEM이 이 lane에 반환한 read data
//      is_mem_re                      : LD 명령이면 write-back에서 mem_rdata 선택
//      mem_addr  [31:0]               : 이 lane이 접근할 DMEM 주소 (= rs1+imm)
//                                        v1 비고: JALR 타겟 계산에도 재사용됨
//      mem_wdata [31:0]               : 이 lane이 쓸 data (= rs2)
//      rf_rs1_data [31:0]             : v2 SHFL crossbar source로 top에 노출
//
//    (per-lane, branch 결과 — v1에서 추가)
//      branch_eq                      : rs1 == rs2 (1-bit, top이 BEQ/BNE 판정에 사용)
//
//  Design notes
//  ------------
//    · LANE_ID 는 parameter. generate에서 각 인스턴스에 다른 값 전달.
//      (흔한 실수: port로 넘기면서 지연 문제 생기거나, 4개 인스턴스 모두 같은
//       값으로 굳어지는 경우. parameter가 compile-time 상수라 안전.)
//    · Phase 3의 MOVLID-only 테스트에선 mem_* 포트들은 연결만 되고 의미 없음.
//=============================================================================
module lane #(
    parameter [31:0] LANE_ID = 32'd0
) (
    input  wire        clk,
    input  wire        rst,          // 현재 미사용 (RF에 reset 없음) — 확장성 대비

    // ---- Broadcast control signals (from top-level decoder) ----
    input  wire [2:0]  rs1_addr,
    input  wire [2:0]  rs2_addr,
    input  wire [2:0]  rd_addr,
    input  wire [31:0] imm_ext,
    input  wire [3:0]  alu_op,
    input  wire        reg_we,       // top에서 이미 ~halted_r & ~rst 로 게이트됨
    input  wire        use_imm,
    input  wire        is_movlid,
    input  wire        is_mem_re,    // Phase 4용 (Phase 3에선 항상 0 들어옴)

    // ---- v1 control-flow additions ----
    input  wire        is_jump,      // JAL/JALR일 때 write-back src = link_val
    input  wire [31:0] link_val,     // top이 broadcast하는 PC+1

    // ---- v2 warp-shuffle additions ----
    input  wire        is_shfl,      // SHFL일 때 write-back src = shfl_rdata
    input  wire [31:0] shfl_rdata,   // selected source lane's rs1_data

    // ---- Per-lane DMEM interface (Phase 4에서 활성화) ----
    input  wire [31:0] mem_rdata,
    output wire [31:0] mem_addr,     // rs1+imm (DMEM addr / JALR target 공용)
    output wire [31:0] mem_wdata,
    output wire [31:0] rf_rs1_data,  // exposed for top-level SHFL crossbar

    // ---- v1 branch compare output ----
    output wire        branch_eq     // rs1_data == rs2_data
);

    // ---- Register file (lane-local) ----
    wire [31:0] rs1_data, rs2_data;
    wire [31:0] rd_data;

    regfile u_rf (
        .clk      (clk),
        .rs1_addr (rs1_addr),
        .rs2_addr (rs2_addr),
        .rd_addr  (rd_addr),
        .rd_data  (rd_data),
        .we       (reg_we),
        .rs1_data (rs1_data),
        .rs2_data (rs2_data)
    );

    // ---- ALU (lane-local) ----
    wire [31:0] alu_b = use_imm ? imm_ext : rs2_data;
    wire [31:0] alu_y;

    alu u_alu (
        .op (alu_op),
        .a  (rs1_data),
        .b  (alu_b),
        .y  (alu_y)
    );

    // ---- Write-back mux ----
    //   우선순위: JUMP > SHFL > MOVLID > LD > ALU
    //   (JAL/JALR은 모두 rd <- pc+1 이므로 최상위. MOVLID는 lane-local 상수.
    //    LD는 DMEM read 결과. 나머지는 ALU 결과.)
    assign rd_data = is_jump    ? link_val
                   : is_shfl    ? shfl_rdata
                   : is_movlid  ? LANE_ID
                   : is_mem_re  ? mem_rdata
                                : alu_y;

    // ---- DMEM 주소/데이터 (주소는 rs1+imm, 쓸 데이터는 rs2) ----
    //   mem_addr 계산을 ALU와 별도로 둠: ALU는 rd_data를 만들고,
    //   mem_addr/mem_wdata는 주소/저장 경로. 실수 방지 위해 분리.
    //   v1: 이 값은 JALR 타겟 계산에도 재사용됨 (top에서 is_jalr일 때 PC source).
    assign mem_addr  = rs1_data + imm_ext;
    assign mem_wdata = rs2_data;
    assign rf_rs1_data = rs1_data;

    // ---- v1: per-lane branch comparison ----
    //   BEQ/BNE 판정을 top이 내릴 때 사용. 모든 lane의 branch_eq가 같아야 함
    //   ("uniform branches only" 정책). 위반 시 v1에선 behavior undefined.
    assign branch_eq = (rs1_data == rs2_data);

endmodule
