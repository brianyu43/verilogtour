//=============================================================================
// dmem.v — Data memory (multi-port, N_LANES simultaneous read + write)
//
//  Role      : 각 lane이 같은 사이클에 서로 다른 주소를 read/write 가능한
//              "이상화된 메모리". 진짜 SRAM의 port N개는 면적 N² 증가로
//              비현실적이지만, 시뮬레이션/miniGPU-v0에서는 그냥 병렬 수행.
//
//  Ports (unpacked arrays — Icarus -g2012 지원)
//  -------------------------------------------
//    clk                                : 공통 클럭 (write 동기용)
//    we    [0:N_LANES-1]                : per-lane write enable
//    addr  [0:N_LANES-1][31:0]          : per-lane 주소 (하위 8비트만 사용)
//    wdata [0:N_LANES-1][31:0]          : per-lane write data
//    rdata [0:N_LANES-1][31:0]          : per-lane read data (비동기)
//
//  Semantics
//  ---------
//    · Read  : 비동기. 모든 lane의 rdata는 같은 사이클에 combinational
//              lookup 결과 반환.
//    · Write : 동기 (posedge clk). we[i]=1인 lane만 자기 addr/wdata로 write.
//    · 같은 주소에 여러 lane이 write 시 behavior undefined
//      (miniGPU-v0 가정: 프로그래머가 bank conflict 없는 주소 사용).
//
//  CUDA mapping
//  ------------
//    Global memory의 "이상화된" 버전 — latency 1 cycle, coalescing은 공짜,
//    bank conflict 없음. 진짜 H100은 HBM + L1/L2 + memory controller가
//    lane 요청을 transaction으로 묶고, bank 분할로 병렬성 획득.
//    이 모듈은 그 모든 복잡성을 "포트 N개"로 축소한 것.
//=============================================================================
module dmem #(
    parameter integer N_LANES = 4,
    parameter integer DEPTH   = 256
) (
    input  wire                clk,
    input  wire                we    [0:N_LANES-1],
    input  wire [31:0]         addr  [0:N_LANES-1],
    input  wire [31:0]         wdata [0:N_LANES-1],
    output wire [31:0]         rdata [0:N_LANES-1]
);

    reg [31:0] mem [0:DEPTH-1];

    // ---- Synchronous multi-port write ----
    integer i;
    always @(posedge clk) begin
        for (i = 0; i < N_LANES; i = i + 1) begin
            if (we[i]) mem[addr[i][7:0]] <= wdata[i];
        end
    end

    // ---- Asynchronous multi-port read ----
    genvar j;
    generate
        for (j = 0; j < N_LANES; j = j + 1) begin : rd_port
            assign rdata[j] = mem[addr[j][7:0]];
        end
    endgenerate

endmodule
