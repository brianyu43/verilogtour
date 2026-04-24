; 4-lane XOR-shuffle reduction.
; Input DMEM[0..3] = {1,2,3,4}. Every lane computes sum = 10.

    MOVLID R1
    LD     R2, R1, 0
    SHFL   R3, R2, 1
    ADD    R2, R2, R3
    SHFL   R3, R2, 2
    ADD    R2, R2, R3
    ST     R2, R1, 16
    HALT
