//=============================================================================
// tb_scalar_core.v — Phase 2 integration test
//
//  Flow
//  ----
//    1. scalar_sum.hex를 imem에 hierarchy로 로드.
//    2. 2 cycles 동안 rst=1 hold.
//    3. rst=0 후 halted 신호가 뜰 때까지 run.
//    4. R1 == 15 (0xF)인지 확인.
//    5. PC 진행 + R1 변화 log 출력 (waveform 대신 텍스트 추적용).
//=============================================================================
`timescale 1ns/1ps

module tb_scalar_core;

    reg  clk;
    reg  rst;
    wire halted;

    scalar_core u_dut (
        .clk    (clk),
        .rst    (rst),
        .halted (halted)
    );

    initial clk = 1'b0;
    always #5 clk = ~clk;

    // Cycle-by-cycle trace
    always @(posedge clk) begin
        if (!rst) begin
            $display("t=%0t cyc: pc=%0d instr=%h r1=%h halted=%b",
                     $time, u_dut.pc, u_dut.instr, u_dut.u_rf.regs[1], u_dut.halted);
        end
    end

    integer errors = 0;

    initial begin
        $dumpfile("waves/scalar_core.vcd");
        $dumpvars(0, tb_scalar_core);

        // ---- Program load (hierarchy write before sim starts fetching) ----
        $readmemh("programs/scalar_sum.hex", u_dut.u_imem.mem);

        // ---- Reset sequence ----
        rst = 1'b1;
        @(posedge clk); @(posedge clk);
        @(negedge clk);
        rst = 1'b0;

        // ---- Run until halt ----
        wait (halted);
        @(posedge clk);      // allow last write-back to settle (defensive)
        #1;

        // ---- Check R1 ----
        if (u_dut.u_rf.regs[1] !== 32'd15) begin
            $display("[FAIL] R1 = %0d (expected 15)", u_dut.u_rf.regs[1]);
            errors = errors + 1;
        end else begin
            $display("[ OK ] R1 = 15  (0+1+2+3+4+5)");
        end

        // ---- Check that PC froze at HALT (address 6) ----
        if (u_dut.pc !== 8'd6) begin
            $display("[FAIL] PC = %0d (expected 6)", u_dut.pc);
            errors = errors + 1;
        end else begin
            $display("[ OK ] PC froze at %0d (HALT address)", u_dut.pc);
        end

        if (errors == 0)
            $display("==== TEST PASSED (scalar_core) ====");
        else
            $display("==== TEST FAILED: %0d error(s) ====", errors);

        $finish;
    end

    initial begin #10000; $display("[TIMEOUT]"); $finish; end

endmodule
