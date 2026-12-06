# factorial.s: n! = 1 x 2 x 3 x ... x n, for n = 1 to 12.
#
# This CPU has no multiply instruction: RV32I leaves it out to keep the core
# small. So `multiply` does it in software with shifts and adds, the same
# way you multiply by hand, but in binary.

        li   s0, 1              # s0 = n
        li   s1, 1              # s1 = n!
        li   s2, 12             # s2 = the last n
loop:
        mv   a0, s1
        mv   a1, s0
        call multiply           # a0 = (n-1)! * n = n!
        mv   s1, a0

        mv   a0, s0             # print "n! = value"
        call print_dec
        la   a0, equals
        call print_str
        mv   a0, s1
        call print_dec
        li   a0, '\n'
        call print_char

        addi s0, s0, 1
        ble  s0, s2, loop
        li   a0, 0
        ecall

# multiply: a0 = a0 * a1. For every 1 bit in a1, add a0 shifted to that bit.
multiply:
        li   t0, 0              # t0 = product so far
mul_loop:
        andi t1, a1, 1          # is the lowest bit of a1 set?
        beqz t1, mul_skip
        add  t0, t0, a0         # yes: add a0
mul_skip:
        slli a0, a0, 1          # a0 * 2 for the next bit
        srli a1, a1, 1          # move to a1's next bit
        bnez a1, mul_loop
        mv   a0, t0
        ret

.data
equals: .asciz "! = "

.include "lib/print.inc"
