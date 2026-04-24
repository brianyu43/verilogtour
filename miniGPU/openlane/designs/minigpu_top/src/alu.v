//=============================================================================
// alu.v — 32-bit combinational ALU (per-lane execute unit)
//
//  Role      : miniGPU 한 lane의 datapath 말단 연산기.
//  Purpose   : op[1:0]에 따라 {ADD, SUB, MUL, PASS_A} 중 하나를 수행.
//
//  Ports
//  -----
//    op [3:0]  : operation select (decoder가 전체 opcode를 그대로 넣어도 됨;
//                실제 선택은 하위 2비트 op[1:0]로 결정)
//    a  [31:0] : operand A (rs1 값)
//    b  [31:0] : operand B (rs2 값 또는 sign-extended imm — 상위 mux에서 결정)
//    y  [31:0] : result
//
//  Op encoding (op[1:0])
//  ---------------------
//    00 : PASS_A  y = a                (default — miniGPU opcode NOP 등)
//    01 : ADD     y = a + b            (opcode 0001 ADD, 0100 ADDI, 0101/0110 LD/ST 주소계산)
//    10 : SUB     y = a - b            (opcode 0010 SUB)
//    11 : MUL     y = (a * b)[31:0]    (opcode 0011 MUL, 하위 32비트)
//
//  Design notes
//  ------------
//    · 완전 combinational. `output reg y`로 선언됐지만 flip-flop 없음 —
//      always @(*) 블록이라 합성 시 조합 게이트만 나옴.
//      (reg ≠ flip-flop. reg는 "procedural 블록에서 LHS 가능"이라는 언어 선언일 뿐.)
//    · case의 default를 둬서 latch 추론 방지.
//    · MUL은 Verilog의 *를 사용 — iverilog는 32×32→64 후 하위 32비트 자동 truncate.
//
//  CUDA mapping
//  ------------
//    SIMT에서 이 모듈은 warp size만큼 복제된다 (miniGPU v0: 4개).
//    각 인스턴스는 같은 op를 받지만 a, b는 lane별 RF에서 독립적으로 공급.
//=============================================================================
module alu (
    input  wire [3:0]  op,
    input  wire [31:0] a,
    input  wire [31:0] b,
    output reg  [31:0] y
);

    always @(*) begin
        case (op[1:0])
            2'b01:   y = a + b;
            2'b10:   y = a - b;
            2'b11:   y = a * b;
            default: y = a;         // 2'b00 = PASS_A
        endcase
    end

endmodule
