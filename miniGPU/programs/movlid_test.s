; Smoke-test lane-local MOVLID and per-lane arithmetic.

    MOVLID R1
    ADDI   R2, R0, 100
    ADD    R3, R1, R2
    HALT
