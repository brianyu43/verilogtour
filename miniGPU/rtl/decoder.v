//=============================================================================
// decoder.v — 32-bit instruction decoder (combinational)
//
//  Role      : 한 개 instruction을 제어 신호 묶음으로 분해.
//              모든 lane에 broadcast될 신호이므로 Phase 3에서 그대로 재사용.
//
//  Instruction format
//  ------------------
//    [31:28] opcode (4b)
//    [27:24] rd     (4b — 하위 3비트만 의미 있음)
//    [23:20] rs1    (4b — 하위 3비트만 의미 있음)
//    [19:16] rs2    (4b — 하위 3비트만 의미 있음)
//    [15: 0] imm16  (signed)
//
//  Opcode table (v0)
//  -----------------
//    0000 NOP      | 0001 ADD    | 0010 SUB    | 0011 MUL
//    0100 ADDI     | 0101 LD     | 0110 ST     | 0111 MOVLID
//    1111 HALT
//
//  Opcode additions (v1: branches + jumps)
//  ---------------------------------------
//    1000 BEQ  rs1, rs2, imm    : if (rs1 == rs2) pc <- pc + sext(imm)
//    1001 BNE  rs1, rs2, imm    : if (rs1 != rs2) pc <- pc + sext(imm)
//    1010 JAL  rd,  imm         : rd <- pc+1;  pc <- pc + sext(imm)
//    1011 JALR rd,  rs1, imm    : rd <- pc+1;  pc <- rs1 + sext(imm)
//
//  Opcode additions (v2: warp shuffle)
//  ------------------------------------
//    1100 SHFL rd, rs1, imm     : rd[lane] <- rs1[lane ^ imm[1:0]]
//
//  v1 divergence policy: "uniform branches only" — all lanes must produce the
//  same branch decision. Runtime violations are undefined (later versions will
//  add execution masks).
//
//  Output control signals
//  ----------------------
//    opcode             : 원본 opcode (디버깅 편의)
//    rd_addr            : RF write port 주소 (3b)
//    rs1_addr           : RF read port 1 주소 (3b)
//    rs2_addr           : RF read port 2 주소 (3b)
//    imm_ext            : 32-bit sign-extended immediate
//    reg_we             : RF write enable (이 instr이 rd에 쓰는가)
//    mem_we             : DMEM write enable (ST)
//    mem_re             : DMEM read enable (LD)
//    alu_op             : ALU 제어 (ALU는 op[1:0]만 봄; ADD/ADDI/LD/ST 모두 ADD로 매핑)
//    use_imm            : ALU B 오퍼랜드로 rs2 대신 imm_ext 사용
//    is_movlid          : RF write 소스 = lane_id
//    is_halt            : PC 정지 신호
//    is_branch          : BEQ or BNE (이 사이클에 조건부 분기 판정)
//    branch_eq_expected : BEQ=1, BNE=0. 분기 성립 조건 판단용.
//    is_jump            : JAL or JALR (무조건 분기; rd에 link 저장)
//    is_jalr            : JALR 전용 (target = rs1 + imm 대신 pc-relative)
//    is_shfl            : SHFL crossbar write-back 사용
//=============================================================================
module decoder (
    input  wire [31:0] instr,

    output wire [3:0]  opcode,
    output wire [2:0]  rd_addr,
    output wire [2:0]  rs1_addr,
    output wire [2:0]  rs2_addr,
    output wire [31:0] imm_ext,

    output reg         reg_we,
    output reg         mem_we,
    output reg         mem_re,
    output reg  [3:0]  alu_op,
    output reg         use_imm,
    output reg         is_movlid,
    output reg         is_halt,

    // ---- v1 control-flow signals ----
    output reg         is_branch,          // BEQ or BNE
    output reg         branch_eq_expected, // 1 for BEQ, 0 for BNE
    output reg         is_jump,            // JAL or JALR
    output reg         is_jalr,            // JALR (target from rs1+imm)
    output reg         is_shfl             // SHFL (write-back from lane crossbar)
);

    // ---- Field extraction (pure wire) ----
    assign opcode   = instr[31:28];
    assign rd_addr  = instr[26:24];
    assign rs1_addr = instr[22:20];
    assign rs2_addr = instr[18:16];
    assign imm_ext  = {{16{instr[15]}}, instr[15:0]};

    // ---- Opcode constants ----
    localparam [3:0] OP_NOP    = 4'b0000;
    localparam [3:0] OP_ADD    = 4'b0001;
    localparam [3:0] OP_SUB    = 4'b0010;
    localparam [3:0] OP_MUL    = 4'b0011;
    localparam [3:0] OP_ADDI   = 4'b0100;
    localparam [3:0] OP_LD     = 4'b0101;
    localparam [3:0] OP_ST     = 4'b0110;
    localparam [3:0] OP_MOVLID = 4'b0111;
    localparam [3:0] OP_BEQ    = 4'b1000;   // v1
    localparam [3:0] OP_BNE    = 4'b1001;   // v1
    localparam [3:0] OP_JAL    = 4'b1010;   // v1
    localparam [3:0] OP_JALR   = 4'b1011;   // v1
    localparam [3:0] OP_SHFL   = 4'b1100;   // v2
    localparam [3:0] OP_HALT   = 4'b1111;

    // ---- ALU op encodings (ALU looks at alu_op[1:0]) ----
    localparam [3:0] ALU_PASS = 4'b0000;
    localparam [3:0] ALU_ADD  = 4'b0001;
    localparam [3:0] ALU_SUB  = 4'b0010;
    localparam [3:0] ALU_MUL  = 4'b0011;

    // ---- Combinational control logic ----
    always @(*) begin
        // Safe defaults: no writes, no side effects.
        reg_we             = 1'b0;
        mem_we             = 1'b0;
        mem_re             = 1'b0;
        alu_op             = ALU_PASS;
        use_imm            = 1'b0;
        is_movlid          = 1'b0;
        is_halt            = 1'b0;
        is_branch          = 1'b0;
        branch_eq_expected = 1'b0;
        is_jump            = 1'b0;
        is_jalr            = 1'b0;
        is_shfl            = 1'b0;

        case (opcode)
            OP_ADD: begin
                reg_we = 1'b1;
                alu_op = ALU_ADD;
            end
            OP_SUB: begin
                reg_we = 1'b1;
                alu_op = ALU_SUB;
            end
            OP_MUL: begin
                reg_we = 1'b1;
                alu_op = ALU_MUL;
            end
            OP_ADDI: begin
                reg_we  = 1'b1;
                alu_op  = ALU_ADD;
                use_imm = 1'b1;
            end
            OP_LD: begin
                reg_we  = 1'b1;
                mem_re  = 1'b1;
                alu_op  = ALU_ADD;   // addr = rs1 + imm
                use_imm = 1'b1;
            end
            OP_ST: begin
                mem_we  = 1'b1;
                alu_op  = ALU_ADD;   // addr = rs1 + imm, store rs2
                use_imm = 1'b1;
            end
            OP_MOVLID: begin
                reg_we    = 1'b1;
                is_movlid = 1'b1;    // write-back src = lane_id, ALU bypassed
            end
            OP_BEQ: begin
                // Conditional branch. PC logic in top uses per-lane (rs1==rs2)
                // and the uniform-branch policy. No RF write; no ALU result used.
                is_branch          = 1'b1;
                branch_eq_expected = 1'b1;
            end
            OP_BNE: begin
                is_branch          = 1'b1;
                branch_eq_expected = 1'b0;
            end
            OP_JAL: begin
                // Unconditional jump, link return PC to rd. Target = pc + imm.
                reg_we  = 1'b1;          // write-back src = link (pc+1), top broadcasts
                is_jump = 1'b1;
            end
            OP_JALR: begin
                // Unconditional jump via register. Target = rs1 + imm.
                reg_we  = 1'b1;
                is_jump = 1'b1;
                is_jalr = 1'b1;
            end
            OP_SHFL: begin
                // v2 warp shuffle. Top-level crossbar computes the source lane;
                // lane write-back mux selects the crossbar result.
                reg_we  = 1'b1;
                is_shfl = 1'b1;
            end
            OP_HALT: begin
                is_halt = 1'b1;
            end
            default: ; // NOP 및 미정의 opcode → 전부 default (no-op)
        endcase
    end

endmodule
