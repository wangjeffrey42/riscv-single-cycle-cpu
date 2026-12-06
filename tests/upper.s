# upper.s: tests lui and auipc (U-type: a 20-bit immediate in the top bits).
.include "framework.inc"

    # lui: rd = imm << 12
    lui  x14, 0
    TEST_EQ 1, x14, 0
    lui  x14, 0x12345
    TEST_EQ 2, x14, 0x12345000
    lui  x14, 0xFFFFF
    TEST_EQ 3, x14, 0xFFFFF000
    lui  x14, 0x80000
    TEST_EQ 4, x14, 0x80000000

    # lui + addi builds any 32-bit constant (this is what `li` does)
    lui  x14, 0x12345
    addi x14, x14, 0x678
    TEST_EQ 5, x14, 0x12345678

    # auipc: rd = pc + (imm << 12). Compare against the label's address.
here1:
    auipc x14, 0
    TEST_EQ 6, x14, here1
here2:
    auipc x14, 1
    TEST_EQ 7, x14, here2 + 0x1000
here3:
    auipc x14, 0xFFFFF               # pc - 0x1000, wraps around below 0
    TEST_EQ 8, x14, here3 - 0x1000

    PASS_FAIL
