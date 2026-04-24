//=============================================================================
// imem.v — Instruction memory (read-only ROM, 256 x 32-bit, async read)
//
//  Role      : PC가 가리키는 word를 combinational하게 반환.
//  Init      : TB에서 hierarchy로 `$readmemh("...", u_dut.u_imem.mem);` 로 로드.
//              (모듈 내부에 initial $readmemh를 넣으면 파일 경로가 고정되어
//              다양한 프로그램으로 바꿔 테스트하기 불편하므로 TB 쪽에서 주입.)
//
//  Ports
//  -----
//    addr  [7:0]   : PC (word 주소, 0..255)
//    instr [31:0]  : 해당 주소의 32-bit instruction
//
//  Design notes
//  ------------
//    · 비동기 read → 시뮬레이션상 PC 바뀌자마자 instr 바뀜 (같은 사이클 내 decoder 진입).
//    · 실제 SRAM은 동기 read가 일반적이지만, miniGPU v0는 단일-cycle 파이프라인이라
//      비동기 read로 단순화. 합성 타겟이 아니므로 문제 없음.
//
//  CUDA mapping
//  ------------
//    GPU의 I-cache에 해당. NVIDIA에서는 warp scheduler가 한 사이클마다
//    한 warp의 한 instruction을 fetch. 여기서는 PC가 곧 warp 하나의 fetch pointer.
//=============================================================================
module imem #(parameter DEPTH = 256) (
    input  wire [7:0]  addr,
    output wire [31:0] instr
);

    reg [31:0] mem [0:DEPTH-1];

    assign instr = mem[addr];

endmodule
