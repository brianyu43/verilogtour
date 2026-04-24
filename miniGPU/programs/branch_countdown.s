; R3 = lane_id * 5 via a 5-iteration BNE loop.

    MOVLID R1
    ADDI   R2, R0, 5
    ADDI   R3, R0, 0
loop:
    ADD    R3, R3, R1
    ADDI   R2, R2, -1
    BNE    R2, R0, loop
    HALT
