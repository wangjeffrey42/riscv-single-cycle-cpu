# alu_reg.s: tests the 10 register-register instructions (R-type).
# add sub sll srl sra slt sltu xor or and
.include "framework.inc"

    # add: wraps around on overflow, like uint32_t
    TEST_RR  1, add, 0,          0, 0
    TEST_RR  2, add, 2,          1, 1
    TEST_RR  3, add, 10,         3, 7
    TEST_RR  4, add, 0,          0xFFFFFFFF, 1
    TEST_RR  5, add, 0x80000000, 0x7FFFFFFF, 1
    TEST_RR  6, add, -2,         -5, 3

    # sub
    TEST_RR  7, sub, 7,          10, 3
    TEST_RR  8, sub, -7,         3, 10
    TEST_RR  9, sub, 0xFFFFFFFF, 0, 1
    TEST_RR 10, sub, 0x7FFFFFFF, 0x80000000, 1

    # sll: only the low 5 bits of rs2 are the shift amount
    TEST_RR 11, sll, 1,          1, 0
    TEST_RR 12, sll, 0x80000000, 1, 31
    TEST_RR 13, sll, 0x23456780, 0x12345678, 4
    TEST_RR 14, sll, 2,          1, 33
    TEST_RR 15, sll, 0xFFFFFFFF, 0xFFFFFFFF, 32

    # srl: fills with zeros
    TEST_RR 16, srl, 1,          0x80000000, 31
    TEST_RR 17, srl, 0x0FFFFFFF, 0xFFFFFFFF, 4
    TEST_RR 18, srl, 0x12345678, 0x12345678, 0

    # sra: fills with the sign bit
    TEST_RR 19, sra, 0xFFFFFFFF, 0x80000000, 31
    TEST_RR 20, sra, 0xFFFFFFFC, 0xFFFFFFF0, 2
    TEST_RR 21, sra, 1,          0x7FFFFFFF, 30
    TEST_RR 22, sra, -1,         -16, 36

    # slt: signed compare
    TEST_RR 23, slt, 1,          -1, 1
    TEST_RR 24, slt, 0,          1, -1
    TEST_RR 25, slt, 0,          5, 5
    TEST_RR 26, slt, 1,          0x80000000, 0x7FFFFFFF

    # sltu: unsigned compare (0xFFFFFFFF is the biggest number)
    TEST_RR 27, sltu, 0,         0xFFFFFFFF, 1
    TEST_RR 28, sltu, 1,         1, 0xFFFFFFFF
    TEST_RR 29, sltu, 0,         0, 0

    # logic
    TEST_RR 30, xor, 0xF0F0F0F0, 0xFF00FF00, 0x0FF00FF0
    TEST_RR 31, xor, 0,          0x12345678, 0x12345678
    TEST_RR 32, or,  0xFFF0FFF0, 0xFF00FF00, 0x0FF00FF0
    TEST_RR 33, and, 0x0F000F00, 0xFF00FF00, 0x0FF00FF0
    TEST_RR 34, and, 0x12345678, 0xFFFFFFFF, 0x12345678

    # destination is also a source: reads the old value, writes the new one
    li   x5, 7
    add  x5, x5, x5
    TEST_EQ 35, x5, 14

    # writes to x0 are thrown away
    li   x1, 5
    add  x0, x1, x1
    TEST_EQ 36, x0, 0

    # x0 as a source reads 0
    li   x1, 9
    sub  x14, x0, x1
    TEST_EQ 37, x14, -9

    # a chain of dependent instructions: each uses the one before
    li   x1, 1
    add  x1, x1, x1     # 2
    add  x1, x1, x1     # 4
    add  x1, x1, x1     # 8
    sub  x1, x1, x0     # 8
    TEST_EQ 38, x1, 8

    PASS_FAIL
