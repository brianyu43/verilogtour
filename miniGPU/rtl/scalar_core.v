//=============================================================================
// scalar_core.v — 1-lane in-order core (PC + IMem + Decoder + RegFile + ALU)
//
//  Role      : Phase 2에서 사용하는 "SIMT가 아닌 그냥 CPU 한 대". Phase 3에서
//              datapath만 복제해 SIMT로 확장. scalar_core 자체는 그 시점에서
//              더 이상 쓰이지 않지만 기능 검증/디버깅 레퍼런스로 남긴다.
//
//  Pipeline  : 1-cycle-per-instruction. 파이프라이닝 없음.
//  Execution flow (매 사이클):
//    PC → imem.instr → decoder → RF read → ALU → RF write (posedge)
//                                        └→ (write-back mux: MOVLID→lane_id)
//    LD/ST 경로는 Phase 2에선 활성화되지 않음 (DMEM이 아직 없음).
//    scalar_sum.hex는 ADDI + HALT만 사용하므로 무관.
//
//  Ports
//  -----
//    clk    : clock
//    rst    : synchronous active-high reset (PC=0, halted=0으로 복귀)
//    halted : HALT 도달 후 latch. TB가 이걸 보고 종료.
//
//  Design notes
//  ------------
//    · `initial` 블록으로 pc/halted_r 를 0으로 세팅 → 시뮬 0시점 X 전파 방지.
//      (ASIC 합성은 rst로만 복귀 — initial은 시뮬 전용.)
//    · rd_data 경로에 combinational loop 없음: RF read는 주소 기반이고,
//      rd_data는 ALU/lane_id에서만 옴.
//    · Phase 4에서 LD/ST 활성화 시 write-back mux에 mem_rdata 경로 추가 필요.
//=============================================================================
module scalar_core (
    input  wire clk,
    input  wire rst,
    output wire halted
);

    // ---- 1-lane에서는 lane_id = 0 (상수) ----
    localparam [31:0] LANE_ID = 32'd0;

    // ---- PC + halt state ----
    reg  [7:0] pc;
    reg        halted_r;
    initial begin
        pc       = 8'd0;
        halted_r = 1'b0;
    end

    // ---- Instruction memory ----
    wire [31:0] instr;
    imem u_imem (
        .addr  (pc),
        .instr (instr)
    );

    // ---- Decoder ----
    wire [3:0]  opcode;
    wire [2:0]  rd_addr, rs1_addr, rs2_addr;
    wire [31:0] imm_ext;
    wire        reg_we, mem_we, mem_re;
    wire [3:0]  alu_op;
    wire        use_imm, is_movlid, is_halt;
    // v1/v2 control-flow signals
    wire        is_branch, branch_eq_expected, is_jump, is_jalr, is_shfl;

    decoder u_dec (
        .instr              (instr),
        .opcode             (opcode),
        .rd_addr            (rd_addr),
        .rs1_addr           (rs1_addr),
        .rs2_addr           (rs2_addr),
        .imm_ext            (imm_ext),
        .reg_we             (reg_we),
        .mem_we             (mem_we),
        .mem_re             (mem_re),
        .alu_op             (alu_op),
        .use_imm            (use_imm),
        .is_movlid          (is_movlid),
        .is_halt            (is_halt),
        .is_branch          (is_branch),
        .branch_eq_expected (branch_eq_expected),
        .is_jump            (is_jump),
        .is_jalr            (is_jalr),
        .is_shfl            (is_shfl)
    );

    // ---- Register file ----
    wire [31:0] rs1_data, rs2_data;
    wire [31:0] rd_data;
    // halted 또는 rst 동안 RF write 게이트 (X 오염 방지)
    wire        rf_we = reg_we & ~halted_r & ~rst;

    regfile u_rf (
        .clk      (clk),
        .rs1_addr (rs1_addr),
        .rs2_addr (rs2_addr),
        .rd_addr  (rd_addr),
        .rd_data  (rd_data),
        .we       (rf_we),
        .rs1_data (rs1_data),
        .rs2_data (rs2_data)
    );

    // ---- ALU ----
    wire [31:0] alu_b = use_imm ? imm_ext : rs2_data;
    wire [31:0] alu_y;

    alu u_alu (
        .op (alu_op),
        .a  (rs1_data),
        .b  (alu_b),
        .y  (alu_y)
    );

    // ---- v1: link value (PC+1) for JAL/JALR write-back ----
    wire [31:0] link_val = {24'd0, pc + 8'd1};

    // ---- Write-back mux ----
    //   우선순위: JUMP > SHFL > MOVLID > ALU (LD는 Phase 4에서)
    //   scalar SHFL degenerates to reading the single lane's rs1 value.
    assign rd_data = is_jump   ? link_val
                   : is_shfl   ? rs1_data
                   : is_movlid ? LANE_ID
                               : alu_y;

    // ---- v1: branch comparison (scalar_core는 단일 lane, uniform 자동 성립) ----
    wire branch_eq    = (rs1_data == rs2_data);
    wire branch_taken = is_branch & (branch_eq == branch_eq_expected);

    // ---- v1: PC next-value logic ----
    wire [7:0] pc_plus_imm = pc + imm_ext[7:0];
    wire [7:0] jalr_target = rs1_data[7:0] + imm_ext[7:0];  // scalar: rs1+imm

    wire [7:0] pc_next =
          (is_jump   & is_jalr)  ? jalr_target
        : (is_jump)               ? pc_plus_imm
        : (branch_taken)          ? pc_plus_imm
        :                           (pc + 8'd1);

    // ---- PC advance + halt latch ----
    always @(posedge clk) begin
        if (rst) begin
            pc       <= 8'd0;
            halted_r <= 1'b0;
        end else if (!halted_r) begin
            if (is_halt) halted_r <= 1'b1;    // freeze PC, latch halt
            else         pc       <= pc_next; // 1 instr / cycle (v1: branch/jump aware)
        end
    end

    assign halted = halted_r;

endmodule
