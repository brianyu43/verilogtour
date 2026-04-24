//=============================================================================
// tb_jal.v — v1 JAL/JALR integration test on 4-lane SIMT
//
//  Program: programs/jal_jalr_test.hex
//    Main calls a subroutine with JAL and returns through JALR.
//
//  Verification
//  ------------
//    · PC trace == 0,1,5,6,7,2,3
//    · R7 per lane == 2             (link/return address)
//    · R2 per lane == {0, 3, 6, 9}  (lane_id * 3)
//    · R3 per lane == {0, 6, 12, 18}
//    · PC frozen at 3 (HALT)
//=============================================================================
`timescale 1ns/1ps

module tb_jal;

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

    integer cycle;
    initial cycle = 0;
    always @(posedge clk) begin
        if (!rst && !halted) cycle = cycle + 1;
    end

    integer trace_len;
    integer pc_trace [0:15];

    always @(posedge clk) begin
        if (!rst && !halted) begin
            pc_trace[trace_len] = u_dut.pc;
            trace_len = trace_len + 1;

            $display("t=%0t cyc=%0d pc=%0d instr=%h jmp=%b jr=%b R7=%0d R2=[%0d %0d %0d %0d] R3=[%0d %0d %0d %0d]",
                $time, cycle, u_dut.pc, u_dut.instr,
                u_dut.is_jump, u_dut.is_jalr,
                u_dut.lanes[0].u_lane.u_rf.regs[7],
                u_dut.lanes[0].u_lane.u_rf.regs[2],
                u_dut.lanes[1].u_lane.u_rf.regs[2],
                u_dut.lanes[2].u_lane.u_rf.regs[2],
                u_dut.lanes[3].u_lane.u_rf.regs[2],
                u_dut.lanes[0].u_lane.u_rf.regs[3],
                u_dut.lanes[1].u_lane.u_rf.regs[3],
                u_dut.lanes[2].u_lane.u_rf.regs[3],
                u_dut.lanes[3].u_lane.u_rf.regs[3]);
        end
    end

    integer errors = 0;
    integer i;

    integer exp_pc [0:6];
    integer exp_R2 [0:3];
    integer exp_R3 [0:3];

    initial begin
        trace_len = 0;

        exp_pc[0] = 0;
        exp_pc[1] = 1;
        exp_pc[2] = 5;
        exp_pc[3] = 6;
        exp_pc[4] = 7;
        exp_pc[5] = 2;
        exp_pc[6] = 3;

        exp_R2[0] = 0;
        exp_R2[1] = 3;
        exp_R2[2] = 6;
        exp_R2[3] = 9;

        exp_R3[0] = 0;
        exp_R3[1] = 6;
        exp_R3[2] = 12;
        exp_R3[3] = 18;

        $dumpfile("waves/jal.vcd");
        $dumpvars(0, tb_jal);

        $readmemh("programs/jal_jalr_test.hex", u_dut.u_imem.mem);

        rst = 1'b1;
        @(posedge clk); @(posedge clk);
        @(negedge clk);
        rst = 1'b0;

        wait (halted);
        @(posedge clk); #1;

        $display("");
        $display("---- Post-HALT checks ----");

        if (u_dut.pc !== 8'd3) begin
            $display("[FAIL] PC = %0d (expected 3 = HALT addr)", u_dut.pc);
            errors = errors + 1;
        end else begin
            $display("[ OK ] PC froze at 3 (HALT)");
        end

        if (trace_len !== 7) begin
            $display("[FAIL] PC trace length = %0d (expected 7)", trace_len);
            errors = errors + 1;
        end else begin
            for (i = 0; i < 7; i = i + 1) begin
                if (pc_trace[i] !== exp_pc[i]) begin
                    $display("[FAIL] pc_trace[%0d] = %0d (expected %0d)", i, pc_trace[i], exp_pc[i]);
                    errors = errors + 1;
                end
            end
            if (errors == 0) begin
                $display("[ OK ] PC trace = 0 -> 1 -> 5 -> 6 -> 7 -> 2 -> 3");
            end
        end

        for (i = 0; i < NUM_LANES; i = i + 1) begin
            if (r7(i) !== 32'd2) begin
                $display("[FAIL] lane %0d: R7 = %0d (expected 2)", i, r7(i));
                errors = errors + 1;
            end else begin
                $display("[ OK ] lane %0d: R7 = 2 (return PC)", i);
            end
        end

        for (i = 0; i < NUM_LANES; i = i + 1) begin
            if (r2(i) !== exp_R2[i]) begin
                $display("[FAIL] lane %0d: R2 = %0d (expected %0d)", i, r2(i), exp_R2[i]);
                errors = errors + 1;
            end else begin
                $display("[ OK ] lane %0d: R2 = %0d (= lane_id * 3)", i, r2(i));
            end
        end

        for (i = 0; i < NUM_LANES; i = i + 1) begin
            if (r3(i) !== exp_R3[i]) begin
                $display("[FAIL] lane %0d: R3 = %0d (expected %0d)", i, r3(i), exp_R3[i]);
                errors = errors + 1;
            end else begin
                $display("[ OK ] lane %0d: R3 = %0d (= lane_id * 6)", i, r3(i));
            end
        end

        $display("");
        $display("[info] total executed cycles = %0d (expected 7)", cycle);

        if (errors == 0)
            $display("==== TEST PASSED (jal_jalr) ====");
        else
            $display("==== TEST FAILED: %0d error(s) ====", errors);

        $finish;
    end

    function [31:0] r2(input integer idx);
        case (idx)
            0: r2 = u_dut.lanes[0].u_lane.u_rf.regs[2];
            1: r2 = u_dut.lanes[1].u_lane.u_rf.regs[2];
            2: r2 = u_dut.lanes[2].u_lane.u_rf.regs[2];
            3: r2 = u_dut.lanes[3].u_lane.u_rf.regs[2];
            default: r2 = 32'hDEAD_BEEF;
        endcase
    endfunction

    function [31:0] r3(input integer idx);
        case (idx)
            0: r3 = u_dut.lanes[0].u_lane.u_rf.regs[3];
            1: r3 = u_dut.lanes[1].u_lane.u_rf.regs[3];
            2: r3 = u_dut.lanes[2].u_lane.u_rf.regs[3];
            3: r3 = u_dut.lanes[3].u_lane.u_rf.regs[3];
            default: r3 = 32'hDEAD_BEEF;
        endcase
    endfunction

    function [31:0] r7(input integer idx);
        case (idx)
            0: r7 = u_dut.lanes[0].u_lane.u_rf.regs[7];
            1: r7 = u_dut.lanes[1].u_lane.u_rf.regs[7];
            2: r7 = u_dut.lanes[2].u_lane.u_rf.regs[7];
            3: r7 = u_dut.lanes[3].u_lane.u_rf.regs[7];
            default: r7 = 32'hDEAD_BEEF;
        endcase
    endfunction

    initial begin #10000; $display("[TIMEOUT]"); $finish; end

endmodule
