# jump.s: tests jal and jalr (unconditional jumps that save a return address).
.include "framework.inc"

    # jal: rd = address of the next instruction, then jump
    li   gp, 1
    jal  x6, target1
after1:
    j    fail
target1:
    TEST_EQ 1, x6, after1

    # jalr: jump to rs1 + imm
    li   gp, 2
    la   x5, target2
    jalr x6, 0(x5)
after2:
    j    fail
target2:
    TEST_EQ 2, x6, after2

    # jalr with an offset
    li   gp, 3
    la   x5, target3 - 8
    jalr x6, 8(x5)
    j    fail
target3:

    # jalr clears bit 0 of the target address
    li   gp, 4
    la   x5, target4
    addi x5, x5, 1
    jalr x0, 0(x5)
    j    fail
target4:

    # rd == rs1: the target uses the OLD value, then rd gets the return address
    li   gp, 5
    la   x5, target5
    jalr x5, 0(x5)
after5:
    j    fail
target5:
    TEST_EQ 5, x5, after5

    # a real function call: call (jal ra) and ret (jalr x0, 0(ra))
    li   a0, 41
    call add_one
    TEST_EQ 6, a0, 42

    # nested calls: the caller saves ra on the stack
    li   sp, 0x8000
    li   a0, 10
    call add_two
    TEST_EQ 7, a0, 12

    PASS_FAIL

add_one:
    addi a0, a0, 1
    ret

add_two:
    addi sp, sp, -4
    sw   ra, 0(sp)
    call add_one
    call add_one
    lw   ra, 0(sp)
    addi sp, sp, 4
    ret
