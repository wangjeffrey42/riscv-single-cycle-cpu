# framework.inc: a tiny test framework for the instruction tests.
#
# Every check loads a test number into gp first. If a check fails, the
# program jumps to `fail`, which exits with a0 = gp, so the exit code says
# exactly which check failed. If every check passes, the program reaches
# `pass` and exits with a0 = 0.
#
# Registers: x1, x2 = inputs; x14 = result; x7 = expected value.

# rd = rs1 <op> rs2
.macro TEST_RR num, inst, expect, val1, val2
    li    gp, \num
    li    x1, \val1
    li    x2, \val2
    \inst x14, x1, x2
    li    x7, \expect
    bne   x14, x7, fail
.endm

# rd = rs1 <op> imm
.macro TEST_IMM num, inst, expect, val1, imm
    li    gp, \num
    li    x1, \val1
    \inst x14, x1, \imm
    li    x7, \expect
    bne   x14, x7, fail
.endm

# a register holds the expected value
.macro TEST_EQ num, reg, expect
    li    gp, \num
    li    x7, \expect
    bne   \reg, x7, fail
.endm

# the branch must be taken
.macro TEST_BR_TAKEN num, inst, val1, val2
    li    gp, \num
    li    x1, \val1
    li    x2, \val2
    \inst x1, x2, taken_\@
    j     fail
taken_\@:
.endm

# the branch must not be taken
.macro TEST_BR_NOT num, inst, val1, val2
    li    gp, \num
    li    x1, \val1
    li    x2, \val2
    \inst x1, x2, fail
.endm

# load from `words + off` (each test file defines `words`)
.macro TEST_LD num, inst, off, expect
    li    gp, \num
    la    x5, words
    \inst x14, \off(x5)
    li    x7, \expect
    bne   x14, x7, fail
.endm

# end of every test file
.macro PASS_FAIL
pass:
    li    a0, 0
    ecall
fail:
    mv    a0, gp
    ecall
.endm
