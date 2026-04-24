; Call a tiny subroutine with JAL and return through JALR.

    MOVLID R1
    JAL    R7, triple
after:
    ADD    R3, R2, R2
    HALT
    NOP
triple:
    ADD    R2, R1, R1
    ADD    R2, R2, R1
    JALR   R0, R7, 0
