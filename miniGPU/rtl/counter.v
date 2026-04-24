//=============================================================================
// counter.v — 8-bit up-counter (synchronous active-high reset)
//
//  Role      : Phase 0 툴체인 smoke test. miniGPU 파이프라인 자체와는 무관.
//  Purpose   : iverilog/vvp/VCD/GTKWave 파이프라인이 end-to-end 동작하는지 확인.
//
//  Ports
//  -----
//    clk    : clock (posedge)
//    rst    : synchronous active-high reset
//    count  : 8-bit 출력 카운터 값 (0..255, wraparound)
//
//  Notes
//  -----
//    · reg [7:0] count 은 posedge clk 블록에서 assign되므로 flip-flop 8개로 합성.
//    · reset은 동기 (clk edge에서만 반영). 코드 스타일 규칙 §4.
//    · non-blocking `<=` 사용 — sequential 블록 철칙.
//=============================================================================
module counter (
    input  wire       clk,
    input  wire       rst,
    output reg  [7:0] count
);

    always @(posedge clk) begin
        if (rst) count <= 8'd0;
        else     count <= count + 8'd1;
    end

endmodule
