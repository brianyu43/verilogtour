//=============================================================================
// tb_regfile.v — testbench for rtl/regfile.v
//
//  Scenarios
//  ---------
//    A. R1..R7에 각각 다른 값 write → 이후 두 포트로 동시 read 검증.
//    B. R0 write 시도 → R0가 여전히 0인지 확인 (RISC-V 규약).
//    C. we=0 상태에서 rd_addr/rd_data를 바꿔도 write 되지 않는지 확인.
//    D. 같은 레지스터에 read/write가 같은 사이클에 올라왔을 때,
//       비동기 read는 **업데이트 이전 값** 을 본다 (write는 posedge clk에서 반영).
//
//  Verilog 팁
//  ----------
//    · 입력은 negedge에서 바꾸고, write는 posedge에서 일어나게 해서
//      race를 피함. 이게 "TB 기본 스켈레톤" 패턴.
//=============================================================================
`timescale 1ns/1ps

module tb_regfile;

    reg         clk;
    reg  [2:0]  rs1_addr, rs2_addr, rd_addr;
    reg  [31:0] rd_data;
    reg         we;
    wire [31:0] rs1_data, rs2_data;

    regfile u_dut (
        .clk      (clk),
        .rs1_addr (rs1_addr),
        .rs2_addr (rs2_addr),
        .rd_addr  (rd_addr),
        .rd_data  (rd_data),
        .we       (we),
        .rs1_data (rs1_data),
        .rs2_data (rs2_data)
    );

    initial clk = 1'b0;
    always #5 clk = ~clk;

    integer errors = 0;

    task do_write(input [2:0] addr, input [31:0] data);
        begin
            @(negedge clk);
            rd_addr = addr;
            rd_data = data;
            we      = 1'b1;
            @(posedge clk);
            @(negedge clk);
            we      = 1'b0;
        end
    endtask

    task check_read(input [255:0] tag,
                    input [2:0]   a1, input [2:0] a2,
                    input [31:0]  e1, input [31:0] e2);
        begin
            rs1_addr = a1;
            rs2_addr = a2;
            #1;
            if (rs1_data !== e1 || rs2_data !== e2) begin
                $display("[FAIL] %0s: read R%0d=%h R%0d=%h (expected %h, %h)",
                         tag, a1, rs1_data, a2, rs2_data, e1, e2);
                errors = errors + 1;
            end else begin
                $display("[ OK ] %0s: R%0d=%h R%0d=%h", tag, a1, rs1_data, a2, rs2_data);
            end
        end
    endtask

    initial begin
        $dumpfile("waves/regfile.vcd");
        $dumpvars(0, tb_regfile);

        // 초기화
        rs1_addr = 0; rs2_addr = 0;
        rd_addr  = 0; rd_data  = 0;
        we       = 0;

        // ---- A: 여러 레지스터에 write + dual-port read ----
        do_write(3'd1, 32'hAAAA_0001);
        do_write(3'd2, 32'hBBBB_0002);
        do_write(3'd3, 32'hCCCC_0003);
        do_write(3'd7, 32'hDDDD_0007);

        check_read("A1 (R1,R2)", 3'd1, 3'd2, 32'hAAAA_0001, 32'hBBBB_0002);
        check_read("A2 (R3,R7)", 3'd3, 3'd7, 32'hCCCC_0003, 32'hDDDD_0007);
        check_read("A3 same reg both ports", 3'd7, 3'd7, 32'hDDDD_0007, 32'hDDDD_0007);

        // ---- B: R0 write 시도 무시 ----
        do_write(3'd0, 32'hDEAD_BEEF);
        check_read("B  R0 read must stay 0", 3'd0, 3'd1, 32'h0, 32'hAAAA_0001);

        // ---- C: we=0 이면 write 안 됨 ----
        @(negedge clk);
        rd_addr = 3'd1;
        rd_data = 32'h1234_5678;
        we      = 1'b0;              // write enable OFF
        @(posedge clk);
        @(negedge clk);
        check_read("C  we=0 no write", 3'd1, 3'd2, 32'hAAAA_0001, 32'hBBBB_0002);

        // ---- D: 같은 사이클 read/write — 비동기 read는 옛 값 ----
        // posedge 직전에 read를 찍으면 old 값. posedge 이후 (#1)엔 new 값.
        @(negedge clk);
        rs1_addr = 3'd3;
        rd_addr  = 3'd3;
        rd_data  = 32'hFEED_FACE;
        we       = 1'b1;
        #1;  // still before posedge — read must show OLD value (CCCC_0003)
        if (rs1_data !== 32'hCCCC_0003) begin
            $display("[FAIL] D-pre: expected OLD CCCC_0003, got %h", rs1_data);
            errors = errors + 1;
        end else begin
            $display("[ OK ] D-pre: read OLD value %h before posedge", rs1_data);
        end
        @(posedge clk);
        #1;  // after write commits
        if (rs1_data !== 32'hFEED_FACE) begin
            $display("[FAIL] D-post: expected NEW FEED_FACE, got %h", rs1_data);
            errors = errors + 1;
        end else begin
            $display("[ OK ] D-post: read NEW value %h after posedge", rs1_data);
        end
        @(negedge clk);
        we = 1'b0;

        // ---- Summary ----
        if (errors == 0)
            $display("==== TEST PASSED (regfile) ====");
        else
            $display("==== TEST FAILED: %0d error(s) ====", errors);

        $finish;
    end

    initial begin
        #10000;
        $display("[TIMEOUT]"); $finish;
    end

endmodule
