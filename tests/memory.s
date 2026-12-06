# memory.s: tests the 5 loads and 3 stores.
# lb lh lw lbu lhu sb sh sw: sizes, sign extension, and little-endian byte order.
.include "framework.inc"

    # words:    +0: 0x12345678   bytes 78 56 34 12 (little-endian: low byte first)
    #           +4: 0x80FF7F01   bytes 01 7F FF 80
    TEST_LD  1, lw,  0, 0x12345678
    TEST_LD  2, lw,  4, 0x80FF7F01

    # lb sign-extends, lbu zero-extends
    TEST_LD  3, lb,  0, 0x78
    TEST_LD  4, lb,  3, 0x12
    TEST_LD  5, lb,  5, 0x7F
    TEST_LD  6, lb,  6, 0xFFFFFFFF
    TEST_LD  7, lb,  7, 0xFFFFFF80
    TEST_LD  8, lbu, 6, 0xFF
    TEST_LD  9, lbu, 7, 0x80

    # lh sign-extends, lhu zero-extends
    TEST_LD 10, lh,  0, 0x5678
    TEST_LD 11, lh,  2, 0x1234
    TEST_LD 12, lh,  4, 0x7F01
    TEST_LD 13, lh,  6, 0xFFFF80FF
    TEST_LD 14, lhu, 6, 0x80FF

    # sw then lw
    la   x5, words
    li   x1, 0xDEADBEEF
    sw   x1, 8(x5)
    TEST_LD 15, lw, 8, 0xDEADBEEF

    # sb changes one byte only
    li   x1, 0xAA
    sb   x1, 9(x5)
    TEST_LD 16, lw, 8, 0xDEADAAEF

    # sh changes two bytes only
    li   x1, 0x1234
    sh   x1, 10(x5)
    TEST_LD 17, lw, 8, 0x1234AAEF

    # sb stores only the low byte of the register
    li   x1, 0x123456CC
    sb   x1, 12(x5)
    TEST_LD 18, lw, 12, 0x000000CC

    # negative offsets
    la   x6, words + 8
    lw   x14, -8(x6)
    TEST_EQ 19, x14, 0x12345678

    # little-endian: the low byte of a word sits at the lowest address
    li   x1, 0x01020304
    sw   x1, 12(x5)
    TEST_LD 20, lbu, 12, 0x04
    TEST_LD 21, lbu, 15, 0x01

    # loads into x0 are thrown away
    lw   x0, 0(x5)
    TEST_EQ 22, x0, 0

    # a store must not change a register
    li   x14, 77
    sw   x14, 0(x5)
    TEST_EQ 23, x14, 77

    PASS_FAIL

.data
words:
    .word 0x12345678, 0x80FF7F01, 0, 0
