//=============================================================================
// minigpu_top.v — 4-lane SIMT top (Phase 3: no DMEM yet)
//
//  구조
//  ----
//    ┌───────── control path (SINGLETON, broadcast) ─────────┐
//    │   pc   → imem → instr → decoder ─── control signals ──┼──► broadcast
//    │                                                       │
//    │   halted_r latch                                      │
//    └───────────────────────────────────────────────────────┘
//                              │  ▼ broadcast to every lane
//    ┌──── datapath (REPLICATED, NUM_LANES copies) ──────────┐
//    │   ┌────────┐  ┌────────┐  ┌────────┐  ┌────────┐      │
//    │   │ lane 0 │  │ lane 1 │  │ lane 2 │  │ lane 3 │      │
//    │   │ RF+ALU │  │ RF+ALU │  │ RF+ALU │  │ RF+ALU │      │
//    │   └────────┘  └────────┘  └────────┘  └────────┘      │
//    └───────────────────────────────────────────────────────┘
//                              │  ▼ per-lane mem_addr/wdata (Phase 4 연결)
//                         (DMEM 자리, 비워둠)
//
//  Phase 3 범위
//  ------------
//    · DMEM 없음. LD/ST 실제 동작 안 함 (decoder는 이미 준비되어 있음).
//    · Phase 4에서 이 파일에 dmem 인스턴스 + 배열 포트 배선 추가.
//
//  CUDA mapping
//  ------------
//    pc/imem/decoder = warp 하나 (warp size = NUM_LANES)의 fetch+dispatch.
//    lanes = warp의 N threads의 execute unit.
//    실제 GPU SM은 이런 warp을 여러 개 돌리지만, miniGPU-v0는 1 warp.
//=============================================================================
module minigpu_top #(
    parameter integer NUM_LANES = 4
) (
    input  wire clk,
    input  wire rst,
    output wire halted
);

    // ---- Program counter + halt latch (SINGLETON) ----
    reg  [7:0] pc;
    reg        halted_r;
    initial begin pc = 8'd0; halted_r = 1'b0; end
    assign halted = halted_r;

    // ---- Instruction fetch (SINGLETON) ----
    wire [31:0] instr;
    imem u_imem (.addr(pc), .instr(instr));

    // ---- Decode (SINGLETON, broadcast) ----
    wire [3:0]  opcode;
    wire [2:0]  rd_addr, rs1_addr, rs2_addr;
    wire [31:0] imm_ext;
    wire        reg_we, mem_we, mem_re;
    wire [3:0]  alu_op;
    wire        use_imm, is_movlid, is_halt;
    // v1 control-flow signals
    wire        is_branch, branch_eq_expected, is_jump, is_jalr;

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
        .is_jalr            (is_jalr)
    );

    // ---- 공통 게이트 (rst/halted 동안 write 억제) ----
    wire rf_we_common = reg_we & ~halted_r & ~rst;

    // ---- Lane array (REPLICATED) ----
    wire [32*NUM_LANES-1:0] lane_mem_addr;
    wire [32*NUM_LANES-1:0] lane_mem_wdata;
    wire [32*NUM_LANES-1:0] lane_mem_rdata;
    wire        [NUM_LANES-1:0] lane_mem_we;
    // v1: per-lane branch comparison outputs
    wire        [NUM_LANES-1:0] lane_branch_eq;

    // v1: link value (PC+1) broadcast to all lanes for JAL/JALR write-back
    wire [31:0] link_val = {24'd0, pc + 8'd1};

    // mem_we broadcast: decoder 출력(ST일 때만 high) + rst/halt 게이트
    wire mem_we_common = mem_we & ~halted_r & ~rst;

    genvar g;
    generate
        for (g = 0; g < NUM_LANES; g = g + 1) begin : mem_we_broadcast
            assign lane_mem_we[g] = mem_we_common;
        end
    endgenerate

    // ---- Phase 4: 4-port DMEM (모든 lane이 같은 사이클에 독립 주소 접근) ----
    dmem #(.N_LANES(NUM_LANES)) u_dmem (
        .clk   (clk),
        .we    (lane_mem_we),
        .addr  (lane_mem_addr),
        .wdata (lane_mem_wdata),
        .rdata (lane_mem_rdata)
    );

    genvar i;
    generate
        for (i = 0; i < NUM_LANES; i = i + 1) begin : lanes
            lane #(.LANE_ID(i[31:0])) u_lane (
                .clk       (clk),
                .rst       (rst),
                .rs1_addr  (rs1_addr),
                .rs2_addr  (rs2_addr),
                .rd_addr   (rd_addr),
                .imm_ext   (imm_ext),
                .alu_op    (alu_op),
                .reg_we    (rf_we_common),
                .use_imm   (use_imm),
                .is_movlid (is_movlid),
                .is_mem_re (mem_re),
                .is_jump   (is_jump),
                .link_val  (link_val),
                .mem_rdata (lane_mem_rdata[(i)*32 +: 32]),
                .mem_addr  (lane_mem_addr[(i)*32 +: 32]),
                .mem_wdata (lane_mem_wdata[(i)*32 +: 32]),
                .branch_eq (lane_branch_eq[i])
            );
        end
    endgenerate

    // ---- v1 PC next-value logic ----
    //   Priority (highest first):
    //     halted                  -> freeze
    //     is_branch & taken       -> pc + imm
    //     is_jump  & is_jalr      -> rs1 + imm  (lane[0].mem_addr — uniform)
    //     is_jump  & ~is_jalr     -> pc + imm   (JAL pc-relative)
    //     otherwise               -> pc + 1
    //
    //   Uniform-branch policy: branch_taken uses lane[0]'s branch_eq.
    //   Lane-divergent branches yield undefined behavior in v1.
    wire        branch_eq_0  = lane_branch_eq[0];
    wire        branch_taken = is_branch & (branch_eq_0 == branch_eq_expected);
    wire [7:0]  pc_plus_imm  = pc + imm_ext[7:0];
    wire [7:0]  jalr_target  = lane_mem_addr[(0)*32 +: 8];   // rs1 + imm (lane[0] representative)

    wire [7:0]  pc_next =
          (is_jump   & is_jalr)   ? jalr_target
        : (is_jump)                ? pc_plus_imm
        : (branch_taken)           ? pc_plus_imm
        :                            (pc + 8'd1);

    always @(posedge clk) begin
        if (rst) begin
            pc       <= 8'd0;
            halted_r <= 1'b0;
        end else if (!halted_r) begin
            if (is_halt) halted_r <= 1'b1;
            else         pc       <= pc_next;
        end
    end

endmodule
