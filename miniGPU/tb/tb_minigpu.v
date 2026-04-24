//=============================================================================
// tb_minigpu.v — Phase 4 final test: vector add on 4-lane SIMT
//
//  CUDA-equivalent kernel:  C[i] = A[i] + B[i]   with <<<1, 4>>>
//
//  Flow
//  ----
//    1. vadd_init.hex 를 DMEM에 로드 (A, B 초기값, C=0).
//    2. vector_add.hex 를 IMEM에 로드.
//    3. reset → run → halted.
//    4. DMEM[32..35] == {11, 22, 33, 44} 확인.
//
//  Key cycles to observe in VCD:
//    · pc=0 (MOVLID)  : 4 lane이 동시에 R1에 {0,1,2,3} 씀
//    · pc=1 (LD A)    : DMEM read addr가 lane마다 {0,1,2,3}
//    · pc=2 (LD B)    : DMEM read addr가 lane마다 {16,17,18,19}
//    · pc=3 (ADD)     : 4 lane이 동시에 R4 계산
//    · pc=4 (ST)      : 4 lane이 동시에 DMEM write enable high (★)
//    · pc=5 (HALT)
//=============================================================================
`timescale 1ns/1ps

module tb_minigpu;

    localparam integer NUM_LANES = 4;

    reg  clk, rst;
    wire halted;

    minigpu_top #(.NUM_LANES(NUM_LANES)) u_dut (
        .clk    (clk),
        .rst    (rst),
        .halted (halted)
    );

    initial clk = 1'b0;
    always #5 clk = ~clk;

    // ---- Cycle-by-cycle trace ----
    always @(posedge clk) begin
        if (!rst && !halted) begin
            $display("t=%0t pc=%0d instr=%h | R1={%0d %0d %0d %0d} R4={%0d %0d %0d %0d} | mem_we=%b",
                $time, u_dut.pc, u_dut.instr,
                u_dut.lanes[0].u_lane.u_rf.regs[1],
                u_dut.lanes[1].u_lane.u_rf.regs[1],
                u_dut.lanes[2].u_lane.u_rf.regs[1],
                u_dut.lanes[3].u_lane.u_rf.regs[1],
                u_dut.lanes[0].u_lane.u_rf.regs[4],
                u_dut.lanes[1].u_lane.u_rf.regs[4],
                u_dut.lanes[2].u_lane.u_rf.regs[4],
                u_dut.lanes[3].u_lane.u_rf.regs[4],
                u_dut.mem_we_common);
        end
    end

    integer errors = 0;
    integer i;

    // Expected results
    integer exp_C [0:3];

    initial begin
        exp_C[0] = 11;  // 10 + 1
        exp_C[1] = 22;  // 20 + 2
        exp_C[2] = 33;  // 30 + 3
        exp_C[3] = 44;  // 40 + 4

        $dumpfile("waves/minigpu.vcd");
        $dumpvars(0, tb_minigpu);

        // ---- Load initial DMEM + program ----
        $readmemh("programs/vadd_init.hex",  u_dut.u_dmem.mem);
        $readmemh("programs/vector_add.hex", u_dut.u_imem.mem);

        // ---- Reset ----
        rst = 1'b1;
        @(posedge clk); @(posedge clk);
        @(negedge clk);
        rst = 1'b0;

        // ---- Run until halt ----
        wait (halted);
        @(posedge clk); #1;

        // ---- Verify C[0..3] in DMEM[32..35] ----
        $display("");
        $display("---- DMEM[32..35] (C[]) check ----");
        for (i = 0; i < 4; i = i + 1) begin
            if (u_dut.u_dmem.mem[32 + i] !== exp_C[i]) begin
                $display("[FAIL] C[%0d] = DMEM[%0d] = %0d (expected %0d)",
                         i, 32 + i, u_dut.u_dmem.mem[32 + i], exp_C[i]);
                errors = errors + 1;
            end else begin
                $display("[ OK ] C[%0d] = DMEM[%0d] = %0d", i, 32 + i, u_dut.u_dmem.mem[32 + i]);
            end
        end

        // ---- Also verify per-lane R4 inside RF (should equal C) ----
        $display("");
        $display("---- Per-lane R4 check ----");
        if (u_dut.lanes[0].u_lane.u_rf.regs[4] !== 32'd11 ||
            u_dut.lanes[1].u_lane.u_rf.regs[4] !== 32'd22 ||
            u_dut.lanes[2].u_lane.u_rf.regs[4] !== 32'd33 ||
            u_dut.lanes[3].u_lane.u_rf.regs[4] !== 32'd44) begin
            $display("[FAIL] R4 per lane mismatch");
            errors = errors + 1;
        end else begin
            $display("[ OK ] R4 per lane = {11, 22, 33, 44}");
        end

        $display("");
        if (errors == 0)
            $display("==== TEST PASSED (vector_add) ====");
        else
            $display("==== TEST FAILED: %0d error(s) ====", errors);

        $finish;
    end

    initial begin #20000; $display("[TIMEOUT]"); $finish; end

endmodule
