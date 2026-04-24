//=============================================================================
// tb_simt.v — Phase 3 test: MOVLID-based lane divergence in value space
//
//  Program: movlid_test.hex
//    R1 = lane_id
//    R2 = 100
//    R3 = R1 + R2 = lane_id + 100
//
//  Verification
//  ------------
//    HALT 후 각 lane의 R3가 {100, 101, 102, 103}인지 hierarchy 접근으로 확인.
//    `u_dut.lanes[i].u_lane.u_rf.regs[3]` 로 접근 — Icarus SystemVerilog 모드 지원.
//=============================================================================
`timescale 1ns/1ps

module tb_simt;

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

    // cycle-by-cycle trace for the first few cycles
    always @(posedge clk) begin
        if (!rst && !halted) begin
            $display("t=%0t cyc: pc=%0d instr=%h  R1[0..3]=%0d %0d %0d %0d  R3[0..3]=%0d %0d %0d %0d",
                $time, u_dut.pc, u_dut.instr,
                u_dut.lanes[0].u_lane.u_rf.regs[1],
                u_dut.lanes[1].u_lane.u_rf.regs[1],
                u_dut.lanes[2].u_lane.u_rf.regs[1],
                u_dut.lanes[3].u_lane.u_rf.regs[1],
                u_dut.lanes[0].u_lane.u_rf.regs[3],
                u_dut.lanes[1].u_lane.u_rf.regs[3],
                u_dut.lanes[2].u_lane.u_rf.regs[3],
                u_dut.lanes[3].u_lane.u_rf.regs[3]);
        end
    end

    integer errors = 0;
    integer i;

    initial begin
        $dumpfile("waves/simt.vcd");
        $dumpvars(0, tb_simt);

        // program load
        $readmemh("programs/movlid_test.hex", u_dut.u_imem.mem);

        rst = 1'b1;
        @(posedge clk); @(posedge clk);
        @(negedge clk);
        rst = 1'b0;

        wait (halted);
        @(posedge clk); #1;

        // check R1 (== lane_id) per lane
        for (i = 0; i < NUM_LANES; i = i + 1) begin
            if (lane_r1(i) !== i[31:0]) begin
                $display("[FAIL] lane %0d: R1=%0d (expected %0d)", i, lane_r1(i), i);
                errors = errors + 1;
            end else begin
                $display("[ OK ] lane %0d: R1=%0d (lane_id)", i, lane_r1(i));
            end
        end

        // check R3 (== lane_id + 100) per lane
        for (i = 0; i < NUM_LANES; i = i + 1) begin
            if (lane_r3(i) !== (i + 100)) begin
                $display("[FAIL] lane %0d: R3=%0d (expected %0d)", i, lane_r3(i), i + 100);
                errors = errors + 1;
            end else begin
                $display("[ OK ] lane %0d: R3=%0d", i, lane_r3(i));
            end
        end

        if (u_dut.pc !== 8'd3) begin
            $display("[FAIL] PC = %0d (expected 3 = HALT addr)", u_dut.pc);
            errors = errors + 1;
        end else begin
            $display("[ OK ] PC froze at %0d (HALT)", u_dut.pc);
        end

        if (errors == 0)
            $display("==== TEST PASSED (simt) ====");
        else
            $display("==== TEST FAILED: %0d error(s) ====", errors);

        $finish;
    end

    // ---- hierarchy helpers (Icarus SV mode는 상수-index 필요. case로 우회) ----
    function [31:0] lane_r1(input integer idx);
        case (idx)
            0: lane_r1 = u_dut.lanes[0].u_lane.u_rf.regs[1];
            1: lane_r1 = u_dut.lanes[1].u_lane.u_rf.regs[1];
            2: lane_r1 = u_dut.lanes[2].u_lane.u_rf.regs[1];
            3: lane_r1 = u_dut.lanes[3].u_lane.u_rf.regs[1];
            default: lane_r1 = 32'hDEAD_BEEF;
        endcase
    endfunction

    function [31:0] lane_r3(input integer idx);
        case (idx)
            0: lane_r3 = u_dut.lanes[0].u_lane.u_rf.regs[3];
            1: lane_r3 = u_dut.lanes[1].u_lane.u_rf.regs[3];
            2: lane_r3 = u_dut.lanes[2].u_lane.u_rf.regs[3];
            3: lane_r3 = u_dut.lanes[3].u_lane.u_rf.regs[3];
            default: lane_r3 = 32'hDEAD_BEEF;
        endcase
    endfunction

    initial begin #10000; $display("[TIMEOUT]"); $finish; end

endmodule
