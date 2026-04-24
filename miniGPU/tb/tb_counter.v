//=============================================================================
// tb_counter.v — testbench for rtl/counter.v
//
//  Flow
//  ----
//    1. clk 10 time-unit period (5 high / 5 low).
//    2. rst=1 for 2 cycles → count은 0에 고정되어야 함.
//    3. rst=0 풀고 20 사이클 run → count이 1..20까지 증가해야 함.
//    4. mid-run에서 rst pulse 한 번 → 0으로 복귀.
//    5. VCD dump → GTKWave에서 학습자가 파형 직접 확인.
//=============================================================================
`timescale 1ns/1ps

module tb_counter;

    reg        clk;
    reg        rst;
    wire [7:0] count;

    // DUT
    counter u_dut (
        .clk   (clk),
        .rst   (rst),
        .count (count)
    );

    // 10ns period clock
    initial clk = 1'b0;
    always #5 clk = ~clk;

    integer errors = 0;

    initial begin
        // ---- VCD 덤프 (GTKWave용) ----
        $dumpfile("waves/counter.vcd");
        $dumpvars(0, tb_counter);

        // ---- Phase A: reset hold ----
        rst = 1'b1;
        @(posedge clk); @(posedge clk);  // 2 cycles with rst=1
        if (count !== 8'd0) begin
            $display("[FAIL] A: rst high but count=%0d (expected 0)", count);
            errors = errors + 1;
        end else begin
            $display("[ OK ] A: rst high → count held at 0");
        end

        // ---- Phase B: release reset, count 1..20 ----
        @(negedge clk);
        rst = 1'b0;

        repeat (20) @(posedge clk);
        // 20 cycles 지난 뒤 count는 20이어야 함 (release 후 첫 edge에서 1).
        #1;  // allow non-blocking updates to settle before sampling
        if (count !== 8'd20) begin
            $display("[FAIL] B: after 20 cycles count=%0d (expected 20)", count);
            errors = errors + 1;
        end else begin
            $display("[ OK ] B: 20 cycles → count=%0d", count);
        end

        // ---- Phase C: mid-run sync reset pulse ----
        @(negedge clk);
        rst = 1'b1;
        @(posedge clk);       // sync reset kicks in here
        @(negedge clk);
        rst = 1'b0;
        #1;
        if (count !== 8'd0) begin
            $display("[FAIL] C: mid-run rst → count=%0d (expected 0)", count);
            errors = errors + 1;
        end else begin
            $display("[ OK ] C: mid-run rst pulse → count=0");
        end

        // ---- Phase D: a few more cycles to make waveform interesting ----
        repeat (8) @(posedge clk);

        // ---- Summary ----
        if (errors == 0)
            $display("==== TEST PASSED (counter) ====");
        else
            $display("==== TEST FAILED: %0d error(s) ====", errors);

        $finish;
    end

    // 안전장치: 너무 길어지면 강제 종료
    initial begin
        #10000;
        $display("[TIMEOUT] testbench exceeded 10000ns");
        $finish;
    end

endmodule
