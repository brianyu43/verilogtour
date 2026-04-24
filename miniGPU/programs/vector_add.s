; C[i] = A[i] + B[i]
; A[0..3] at DMEM[0..3], B[0..3] at DMEM[16..19], C[0..3] at DMEM[32..35].

    MOVLID R1
    LD     R2, R1, 0
    LD     R3, R1, 16
    ADD    R4, R2, R3
    ST     R4, R1, 32
    HALT
