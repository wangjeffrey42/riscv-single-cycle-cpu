# alu_imm.s: tests the 9 register-immediate instructions (I-type).
# addi slti sltiu xori ori andi slli srli srai
# Immediates are 12 bits, sign-extended: -2048 .. 2047.
.include "framework.inc"

    # addi
    TEST_IMM  1, addi, 0,          0, 0
    TEST_IMM  2, addi, 2,          1, 1
    TEST_IMM  3, addi, -4,         3, -7
    TEST_IMM  4, addi, 0x80000000, 0x7FFFFFFF, 1
    TEST_IMM  5, addi, 2047,       0, 2047
    TEST_IMM  6, addi, 0xFFFFF800, 0, -2048
    TEST_IMM  7, addi, 0xFFFFFFFE, 0xFFFFFFFF, -1

    # slti (signed)
    TEST_IMM  8, slti, 1,          -1, 0
    TEST_IMM  9, slti, 0,          0, -1
    TEST_IMM 10, slti, 0,          5, 5
    TEST_IMM 11, slti, 1,          0x80000000, -2048

    # sltiu (unsigned; the immediate is sign-extended first, so -1 = 0xFFFFFFFF)
    TEST_IMM 12, sltiu, 1,         0, 1
    TEST_IMM 13, sltiu, 0,         5, 1
    TEST_IMM 14, sltiu, 1,         1, -1
    TEST_IMM 15, sltiu, 0,         0xFFFFFFFF, -1

    # logic
    TEST_IMM 16, xori, 0x00FF080F, 0x00FF0F00, 0x70F
    TEST_IMM 17, xori, 0xEDCBA987, 0x12345678, -1
    TEST_IMM 18, ori,  0xFF00FFF0, 0xFF00FF00, 0x0F0
    TEST_IMM 19, ori,  0xFFFFF800, 0, -2048
    TEST_IMM 20, andi, 0x00000700, 0xFF00FF00, 0x70F
    TEST_IMM 21, andi, 0x12345678, 0x12345678, -1
    TEST_IMM 22, andi, 0x78,       0x12345678, 0xFF

    # shifts by a constant
    TEST_IMM 23, slli, 1,          1, 0
    TEST_IMM 24, slli, 0x80000000, 1, 31
    TEST_IMM 25, slli, 0x34567800, 0x12345678, 8
    TEST_IMM 26, srli, 1,          0x80000000, 31
    TEST_IMM 27, srli, 0x7FFFFFFF, 0xFFFFFFFF, 1
    TEST_IMM 28, srai, 0xFFFFFFFF, 0x80000000, 31
    TEST_IMM 29, srai, 0xC0000000, 0x80000000, 1
    TEST_IMM 30, srai, 0x3FFFFFFF, 0x7FFFFFFF, 1
    TEST_IMM 31, srai, -1,         -1, 0

    # -1024 sets instruction bit 30, the same bit that makes srai/sub.
    # addi must ignore it (there is no "subi").
    TEST_IMM 32, addi, -1019,      5, -1024

    # writes to x0 are thrown away
    addi x0, x0, 5
    TEST_EQ 33, x0, 0

    PASS_FAIL
