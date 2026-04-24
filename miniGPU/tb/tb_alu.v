//=============================================================================
// tb_alu.v — directed testbench for rtl/alu.v
//
//  Coverage
//  --------
//    · PASS_A : default path
//    · ADD    : positive, mixed sign (underflow-like), zero
//    · SUB    : positive, producing negative, zero
//    · MUL    : positive × positive, negative × negative, overflow (lower 32b)
//
//  Notes
//  -----
//    · ALU는 pure combinational이라 clk 없이 assign처럼 바뀜. 그래도 #1 delay는
//      시뮬레이터 이벤트 큐가 입력을 확실히 퍼뜨리도록 넣음.
//    · task check(...)로 반복 패턴 정리. $signed(...)로 음수 비교 시 유용.
//=============================================================================
`timescale 1ns/1ps

module tb_alu;

    reg  [3:0]  op;
    reg  [31:0] a, b;
    wire [31:0] y;

    alu u_dut (.op(op), .a(a), .b(b), .y(y));

    integer errors = 0;

    task check(input [255:0] tag,
               input [31:0] expected);
        begin
            #1;
            if (y !== expected) begin
                $display("[FAIL] %0s: op=%b a=%0d b=%0d y=%0d (expected %0d)",
                         tag, op, $signed(a), $signed(b),
                         $signed(y), $signed(expected));
                errors = errors + 1;
            end else begin
                $display("[ OK ] %0s: op=%b a=%0d b=%0d y=%0d",
                         tag, op, $signed(a), $signed(b), $signed(y));
            end
        end
    endtask

    initial begin
        $dumpfile("waves/alu.vcd");
        $dumpvars(0, tb_alu);

        // -------- PASS_A --------
        op = 4'b0000;
        a = 32'hDEAD_BEEF; b = 32'h1234_5678;
        check("PASS_A", 32'hDEAD_BEEF);

        // -------- ADD --------
        op = 4'b0001;
        a = 32'd100; b = 32'd250;
        check("ADD_pos", 32'd350);

        a = -32'sd5; b = 32'd5;
        check("ADD_mix", 32'd0);

        a = 32'hFFFF_FFFF; b = 32'd1;
        check("ADD_wrap", 32'd0);            // 2^32 wrap → 0

        // -------- SUB --------
        op = 4'b0010;
        a = 32'd300; b = 32'd100;
        check("SUB_pos", 32'd200);

        a = 32'd10; b = 32'd25;
        check("SUB_neg", -32'sd15);          // two's complement

        a = 32'd42; b = 32'd42;
        check("SUB_zero", 32'd0);

        // -------- MUL --------
        op = 4'b0011;
        a = 32'd6; b = 32'd7;
        check("MUL_pos", 32'd42);

        a = -32'sd3; b = -32'sd4;
        check("MUL_negneg", 32'd12);

        // 32b overflow: 0x10000 * 0x10000 = 0x1_0000_0000 → lower 32b = 0
        a = 32'h0001_0000; b = 32'h0001_0000;
        check("MUL_overflow_low32", 32'h0000_0000);

        // -------- op 상위 비트 무시 확인 (decoder가 4-bit opcode 그대로 보낼 수 있음) --------
        op = 4'b1101;                       // 하위 2비트 = 01 = ADD
        a = 32'd11; b = 32'd22;
        check("ADD_via_op1101", 32'd33);

        // -------- Summary --------
        if (errors == 0)
            $display("==== TEST PASSED (alu) ====");
        else
            $display("==== TEST FAILED: %0d error(s) ====", errors);

        $finish;
    end

    initial begin
        #10000;
        $display("[TIMEOUT]"); $finish;
    end

endmodule
