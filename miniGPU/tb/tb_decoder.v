//=============================================================================
// tb_decoder.v — directed test for rtl/decoder.v
//
//  Per opcode: 대표 instr 한 개를 넣고 (reg_we, mem_we, mem_re, alu_op,
//  use_imm, is_movlid, is_halt, is_branch, branch_eq_expected, is_jump,
//  is_jalr, is_shfl) 묶음이 기대대로 나오는지 검사.
//=============================================================================
`timescale 1ns/1ps

module tb_decoder;

    reg  [31:0] instr;
    wire [3:0]  opcode;
    wire [2:0]  rd_addr, rs1_addr, rs2_addr;
    wire [31:0] imm_ext;
    wire        reg_we, mem_we, mem_re, use_imm, is_movlid, is_halt;
    wire [3:0]  alu_op;
    // v1/v2 additions
    wire        is_branch, branch_eq_expected, is_jump, is_jalr, is_shfl;

    decoder u_dut (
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
        .is_jalr            (is_jalr),
        .is_shfl            (is_shfl)
    );

    integer errors = 0;

    // Expected signal bundle — v0 fields + v1 control-flow fields.
    // SHFL is checked separately below; this task expects is_shfl=0.
    task check(input [255:0] tag,
               input         e_reg_we,
               input         e_mem_we,
               input         e_mem_re,
               input [3:0]   e_alu_op,
               input         e_use_imm,
               input         e_is_movlid,
               input         e_is_halt,
               input         e_is_branch,
               input         e_bx_eq,
               input         e_is_jump,
               input         e_is_jalr);
        begin
            #1;
            if (reg_we             !== e_reg_we     ||
                mem_we             !== e_mem_we     ||
                mem_re             !== e_mem_re     ||
                alu_op             !== e_alu_op    ||
                use_imm            !== e_use_imm    ||
                is_movlid          !== e_is_movlid  ||
                is_halt            !== e_is_halt    ||
                is_branch          !== e_is_branch  ||
                branch_eq_expected !== e_bx_eq      ||
                is_jump            !== e_is_jump    ||
                is_jalr            !== e_is_jalr    ||
                is_shfl            !== 1'b0) begin
                $display("[FAIL] %0s:", tag);
                $display("   got    we=%b mw=%b mr=%b alu=%b ui=%b ml=%b h=%b br=%b bxe=%b j=%b jr=%b shfl=%b",
                         reg_we, mem_we, mem_re, alu_op, use_imm, is_movlid, is_halt,
                         is_branch, branch_eq_expected, is_jump, is_jalr, is_shfl);
                $display("   expect we=%b mw=%b mr=%b alu=%b ui=%b ml=%b h=%b br=%b bxe=%b j=%b jr=%b shfl=0",
                         e_reg_we, e_mem_we, e_mem_re, e_alu_op, e_use_imm, e_is_movlid, e_is_halt,
                         e_is_branch, e_bx_eq, e_is_jump, e_is_jalr);
                errors = errors + 1;
            end else begin
                $display("[ OK ] %0s: we=%b mw=%b mr=%b alu=%b ui=%b ml=%b h=%b br=%b bxe=%b j=%b jr=%b shfl=%b",
                         tag, reg_we, mem_we, mem_re, alu_op, use_imm, is_movlid, is_halt,
                         is_branch, branch_eq_expected, is_jump, is_jalr, is_shfl);
            end
        end
    endtask

    initial begin
        $dumpfile("waves/decoder.vcd");
        $dumpvars(0, tb_decoder);

        // Layout: {opcode[4], rd[4], rs1[4], rs2[4], imm[16]}

        // ============ v0 opcodes (control-flow fields all 0) ============

        // NOP
        instr = 32'h0000_0000;
        check("NOP",    0, 0, 0, 4'b0000, 0, 0, 0,  0, 0, 0, 0);

        // ADD  R3, R1, R2
        instr = 32'h1312_0000;
        check("ADD",    1, 0, 0, 4'b0001, 0, 0, 0,  0, 0, 0, 0);

        // SUB  R3, R1, R2
        instr = 32'h2312_0000;
        check("SUB",    1, 0, 0, 4'b0010, 0, 0, 0,  0, 0, 0, 0);

        // MUL  R3, R1, R2
        instr = 32'h3312_0000;
        check("MUL",    1, 0, 0, 4'b0011, 0, 0, 0,  0, 0, 0, 0);

        // ADDI R1, R0, 5
        instr = 32'h4100_0005;
        check("ADDI",   1, 0, 0, 4'b0001, 1, 0, 0,  0, 0, 0, 0);

        // LD   R2, R1, 16   (rd=R2, rs1=R1, rs2 unused, imm=16)
        instr = 32'h5210_0010;
        check("LD",     1, 0, 1, 4'b0001, 1, 0, 0,  0, 0, 0, 0);

        // ST   _, R1, R4, 32  (rd 필드 unused, rs1=R1, rs2=R4, imm=32)
        instr = 32'h6014_0020;
        check("ST",     0, 1, 0, 4'b0001, 1, 0, 0,  0, 0, 0, 0);

        // MOVLID R1
        instr = 32'h7100_0000;
        check("MOVLID", 1, 0, 0, 4'b0000, 0, 1, 0,  0, 0, 0, 0);

        // HALT
        instr = 32'hF000_0000;
        check("HALT",   0, 0, 0, 4'b0000, 0, 0, 1,  0, 0, 0, 0);

        // ============ v1 opcodes ============

        // BEQ R1, R2, +4  (rd unused, rs1=R1, rs2=R2, imm=4)
        // opcode=1000=8, rd=0, rs1=1, rs2=2, imm=0x0004
        instr = 32'h8012_0004;
        check("BEQ_fwd", 0, 0, 0, 4'b0000, 0, 0, 0,  1, 1, 0, 0);

        // BEQ R3, R3, -8 (backward branch; rs1=rs2 → taken at runtime)
        // opcode=8, rd=0, rs1=3, rs2=3, imm=0xFFF8 (= -8)
        instr = 32'h8033_FFF8;
        check("BEQ_back", 0, 0, 0, 4'b0000, 0, 0, 0,  1, 1, 0, 0);

        // BNE R1, R0, +16
        // opcode=9, rd=0, rs1=1, rs2=0, imm=0x10
        instr = 32'h9010_0010;
        check("BNE_fwd", 0, 0, 0, 4'b0000, 0, 0, 0,  1, 0, 0, 0);

        // JAL R7, +32  (link→R7, target = pc+32)
        // opcode=A=1010, rd=7, rs1=0, rs2=0, imm=0x0020
        instr = 32'hA700_0020;
        check("JAL",    1, 0, 0, 4'b0000, 0, 0, 0,  0, 0, 1, 0);

        // JALR R5, R2, 0  (link→R5, target = R2+0)
        // opcode=B=1011, rd=5, rs1=2, rs2=0, imm=0
        instr = 32'hB520_0000;
        check("JALR",   1, 0, 0, 4'b0000, 0, 0, 0,  0, 0, 1, 1);

        // ============ v2 opcodes ============

        // SHFL R3, R2, 1  (rd=R3, rs1=R2, imm selects XOR lane)
        // opcode=C=1100, rd=3, rs1=2, rs2=0, imm=1
        instr = 32'hC320_0001;
        #1;
        if (reg_we !== 1'b1 || mem_we !== 1'b0 || mem_re !== 1'b0 ||
            alu_op !== 4'b0000 || use_imm !== 1'b0 || is_movlid !== 1'b0 ||
            is_halt !== 1'b0 || is_branch !== 1'b0 || is_jump !== 1'b0 ||
            is_jalr !== 1'b0 || is_shfl !== 1'b1) begin
            $display("[FAIL] SHFL:");
            $display("   got we=%b mw=%b mr=%b alu=%b ui=%b ml=%b h=%b br=%b j=%b jr=%b shfl=%b",
                     reg_we, mem_we, mem_re, alu_op, use_imm, is_movlid, is_halt,
                     is_branch, is_jump, is_jalr, is_shfl);
            errors = errors + 1;
        end else begin
            $display("[ OK ] SHFL: we=1 mw=0 mr=0 alu=0000 ui=0 ml=0 h=0 br=0 j=0 jr=0 shfl=1");
        end

        // ============ Field extraction spot-check ============

        // ADDI R5, R3, -1 → signed imm sign-extension
        instr = 32'h4530_FFFF;
        #1;
        if (rd_addr !== 3'd5 || rs1_addr !== 3'd3 || imm_ext !== 32'hFFFF_FFFF) begin
            $display("[FAIL] field-extract ADDI: rd=%0d rs1=%0d imm_ext=%h",
                     rd_addr, rs1_addr, imm_ext);
            errors = errors + 1;
        end else begin
            $display("[ OK ] field-extract ADDI: rd=5 rs1=3 imm_ext=0xFFFF_FFFF (sign-extended -1)");
        end

        // BEQ negative imm test: imm=0xFF00 (-256)
        instr = 32'h8012_FF00;
        #1;
        if (imm_ext !== 32'hFFFF_FF00) begin
            $display("[FAIL] field-extract BEQ neg-imm: imm_ext=%h (expected FFFFFF00)", imm_ext);
            errors = errors + 1;
        end else begin
            $display("[ OK ] field-extract BEQ neg-imm: imm_ext=0xFFFF_FF00 (sign-extended -256)");
        end

        // ============ Undefined opcode defaults (e.g. 1101..1110) ============

        instr = 32'hD000_0000;  // opcode=1101, undefined
        check("undef_D", 0, 0, 0, 4'b0000, 0, 0, 0,  0, 0, 0, 0);

        instr = 32'hE000_0000;  // opcode=1110, undefined
        check("undef_E", 0, 0, 0, 4'b0000, 0, 0, 0,  0, 0, 0, 0);

        if (errors == 0)
            $display("==== TEST PASSED (decoder) ====");
        else
            $display("==== TEST FAILED: %0d error(s) ====", errors);

        $finish;
    end

    initial begin #10000; $display("[TIMEOUT]"); $finish; end

endmodule
