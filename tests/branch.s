# branch.s: tests the 6 conditional branches (B-type).
# beq bne blt bge bltu bgeu, both taken and not taken, signed and unsigned.
.include "framework.inc"

    TEST_BR_TAKEN  1, beq,  0, 0
    TEST_BR_NOT    2, beq,  1, 0
    TEST_BR_TAKEN  3, beq,  -1, -1

    TEST_BR_TAKEN  4, bne,  0, 1
    TEST_BR_NOT    5, bne,  5, 5

    TEST_BR_TAKEN  6, blt,  -1, 1
    TEST_BR_NOT    7, blt,  1, -1
    TEST_BR_NOT    8, blt,  5, 5
    TEST_BR_TAKEN  9, blt,  0x80000000, 0x7FFFFFFF

    TEST_BR_TAKEN 10, bge,  1, -1
    TEST_BR_TAKEN 11, bge,  5, 5
    TEST_BR_NOT   12, bge,  -1, 1

    # unsigned: 0xFFFFFFFF is the largest value, not -1
    TEST_BR_TAKEN 13, bltu, 1, 0xFFFFFFFF
    TEST_BR_NOT   14, bltu, 0xFFFFFFFF, 1
    TEST_BR_NOT   15, bltu, 5, 5
    TEST_BR_TAKEN 16, bgeu, 0xFFFFFFFF, 1
    TEST_BR_TAKEN 17, bgeu, 5, 5
    TEST_BR_NOT   18, bgeu, 1, 0xFFFFFFFF

    # a backward branch makes a loop: count to 10
    li   gp, 19
    li   t0, 0
    li   t1, 10
loop:
    addi t0, t0, 1
    blt  t0, t1, loop
    TEST_EQ 19, t0, 10

    # a branch must not write a register (its "rd" bits hold part of the offset)
    li   gp, 20
    li   x1, 1
    li   x2, 1
    li   x9, 0x55
    beq  x1, x2, skip
    j    fail
skip:
    TEST_EQ 20, x9, 0x55

    PASS_FAIL
