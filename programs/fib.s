# fib.s: the Fibonacci sequence. Each number is the sum of the two before it:
# 0, 1, 1, 2, 3, 5, 8, 13, ...
# Prints the first 20 and also saves them in memory.

        la   s3, fibs           # s3 = where in memory to save the next number
        li   s0, 0              # s0 = current number
        li   s1, 1              # s1 = the one after it
        li   s2, 20             # s2 = how many are left to print
loop:
        sw   s0, 0(s3)          # save the current number in memory
        addi s3, s3, 4          # (each number takes 4 bytes)
        mv   a0, s0
        call print_dec          # print it
        li   a0, ' '
        call print_char

        add  t0, s0, s1         # the next Fibonacci number
        mv   s0, s1             # slide forward by one
        mv   s1, t0
        addi s2, s2, -1
        bnez s2, loop           # repeat until 20 are printed

        li   a0, '\n'
        call print_char
        li   a0, 0
        ecall

.data
.align 2
fibs:
        .space 80               # room for 20 numbers

.include "lib/print.inc"
