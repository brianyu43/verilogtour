//=============================================================================
// regfile.v — 8-entry × 32-bit register file (per-lane)
//
//  Role      : 한 lane의 범용 레지스터 파일 (R0..R7).
//  Style     : RISC-V like — R0 hard-wired zero, 동기 write, 비동기 read.
//
//  Ports
//  -----
//    clk                   : write 동기화용 clock
//    rs1_addr [2:0]        : read port 1 주소 (비동기 read)
//    rs2_addr [2:0]        : read port 2 주소 (비동기 read)
//    rd_addr  [2:0]        : write port 주소
//    rd_data  [31:0]       : write data
//    we                    : write enable (이 사이클에 write 수행 여부)
//    rs1_data [31:0]       : read port 1 data (combinational)
//    rs2_data [31:0]       : read port 2 data (combinational)
//
//  Semantics
//  ---------
//    · Write : posedge clk에서 we=1 AND rd_addr != 0 일 때만 regs[rd_addr] <= rd_data.
//    · Read  : 순수 combinational mux. rs_addr == 0이면 항상 32'h0.
//    · R0 규약: write는 무시, read는 0. 이 덕분에 ADDI R?, R0, imm 으로 상수 로드 가능.
//
//  Note — reset 없음
//  -----------------
//    Spec상 rst 포트 없음. R1..R7 초기값은 X (unknown). 실제 프로그램은
//    read 전에 반드시 write 하므로 문제 없음. 시뮬 편의를 위해 TB에서
//    필요 시 $readmemh 또는 명시적 write로 초기화.
//
//  CUDA mapping
//  ------------
//    한 thread의 register allocation. SIMT에서는 이 모듈이 lane 수만큼 복제.
//    read/write 주소는 decoder에서 broadcast(모든 lane 공유),
//    오직 데이터 값만 lane마다 다름 → 이게 GPU RF가 커지는 구조적 원인.
//=============================================================================
module regfile (
    input  wire        clk,
    input  wire [2:0]  rs1_addr,
    input  wire [2:0]  rs2_addr,
    input  wire [2:0]  rd_addr,
    input  wire [31:0] rd_data,
    input  wire        we,
    output wire [31:0] rs1_data,
    output wire [31:0] rs2_data
);

    reg [31:0] regs [0:7];

    // ---- Write port (synchronous) ----
    // R0(주소 000)은 쓰기 무시. we가 내려와 있으면 아예 write 자체 안 함.
    always @(posedge clk) begin
        if (we && (rd_addr != 3'b000))
            regs[rd_addr] <= rd_data;
    end

    // ---- Read ports (asynchronous) ----
    // R0 read는 항상 0. 다른 주소는 regs 배열에서 바로 indexing.
    assign rs1_data = (rs1_addr == 3'b000) ? 32'h0 : regs[rs1_addr];
    assign rs2_data = (rs2_addr == 3'b000) ? 32'h0 : regs[rs2_addr];

endmodule
