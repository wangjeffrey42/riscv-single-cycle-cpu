# sum.s: add up the numbers 1 to 10, then print the answer.
#
# A loop: add the number to the total, move to the next number, and jump
# back while there are numbers left.

        li   s0, 0              # s0 = total
        li   s1, 1              # s1 = the number to add next
        li   s2, 10             # s2 = the last number
loop:
        add  s0, s0, s1         # total = total + number
        addi s1, s1, 1          # number = number + 1
        ble  s1, s2, loop       # repeat while number <= 10

        la   a0, message
        call print_str          # print "1 + 2 + ... + 10 = "
        mv   a0, s0
        call print_dec          # print the total
        li   a0, '\n'
        call print_char

        li   a0, 0              # exit code 0 = success
        ecall                   # stop the CPU

.data
message:
        .asciz "1 + 2 + ... + 10 = "

.include "lib/print.inc"
