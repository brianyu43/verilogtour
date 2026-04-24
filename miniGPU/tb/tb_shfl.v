//=============================================================================
// tb_shfl.v — v2 XOR SHFL reduction test on 4-lane SIMT
//
//  Program: programs/shfl_reduce.hex
//    Loads DMEM[0..3] = {1,2,3,4}, performs a two-step XOR shuffle reduction,
//    and stores the total sum 10 from every lane to DMEM[16..19].
//
//  Verification
//  ------------
//    · R2 per lane == {10,10,10,10}
//    · R3 per lane == {7,7,3,3} after the second SHFL
//    · DMEM[16..19] == {10,10,10,10}
//    · PC frozen at 7 (HALT)
//=============================================================================
`timescale 1ns/1ps

module tb_shfl;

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

    always @(posedge clk) begin
        if (!rst && !halted) begin
            $display("t=%0t pc=%0d instr=%h shfl=%b R2=[%0d %0d %0d %0d] R3=[%0d %0d %0d %0d] mem_we=%b",
                $time, u_dut.pc, u_dut.instr, u_dut.is_shfl,
                u_dut.lanes[0].u_lane.u_rf.regs[2],
                u_dut.lanes[1].u_lane.u_rf.regs[2],
                u_dut.lanes[2].u_lane.u_rf.regs[2],
                u_dut.lanes[3].u_lane.u_rf.regs[2],
                u_dut.lanes[0].u_lane.u_rf.regs[3],
                u_dut.lanes[1].u_lane.u_rf.regs[3],
                u_dut.lanes[2].u_lane.u_rf.regs[3],
                u_dut.lanes[3].u_lane.u_rf.regs[3],
                u_dut.mem_we_common);
        end
    end

    integer errors = 0;
    integer i;

    initial begin
        $dumpfile("waves/shfl.vcd");
        $dumpvars(0, tb_shfl);

        $readmemh("programs/shfl_init.hex",   u_dut.u_dmem.mem);
        $readmemh("programs/shfl_reduce.hex", u_dut.u_imem.mem);

        rst = 1'b1;
        @(posedge clk); @(posedge clk);
        @(negedge clk);
        rst = 1'b0;

        wait (halted);
        @(posedge clk); #1;

        $display("");
        $display("---- Post-HALT checks ----");

        if (u_dut.pc !== 8'd7) begin
            $display("[FAIL] PC = %0d (expected 7 = HALT addr)", u_dut.pc);
            errors = errors + 1;
        end else begin
            $display("[ OK ] PC froze at 7 (HALT)");
        end

        for (i = 0; i < NUM_LANES; i = i + 1) begin
            if (r2(i) !== 32'd10) begin
                $display("[FAIL] lane %0d: R2 = %0d (expected 10)", i, r2(i));
                errors = errors + 1;
            end else begin
                $display("[ OK ] lane %0d: R2 = 10 (reduction sum)", i);
            end
        end

        if (r3(0) !== 32'd7 || r3(1) !== 32'd7 || r3(2) !== 32'd3 || r3(3) !== 32'd3) begin
            $display("[FAIL] R3 per lane mismatch (expected {7,7,3,3})");
            errors = errors + 1;
        end else begin
            $display("[ OK ] R3 per lane = {7, 7, 3, 3} (second SHFL result)");
        end

        $display("");
        $display("---- DMEM[16..19] reduction output check ----");
        for (i = 0; i < NUM_LANES; i = i + 1) begin
            if (u_dut.u_dmem.mem[16 + i] !== 32'd10) begin
                $display("[FAIL] DMEM[%0d] = %0d (expected 10)", 16 + i, u_dut.u_dmem.mem[16 + i]);
                errors = errors + 1;
            end else begin
                $display("[ OK ] DMEM[%0d] = 10", 16 + i);
            end
        end

        $display("");
        if (errors == 0)
            $display("==== TEST PASSED (shfl_reduce) ====");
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

    initial begin #20000; $display("[TIMEOUT]"); $finish; end

endmodule
