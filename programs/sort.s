# sort.s: bubble sort. Walk through the list and swap any two neighbors that
# are in the wrong order. Repeat until a whole pass makes no swaps.

.equ N, 10                      # how many numbers are in the list

        li   sp, 0x10000        # the stack starts at the top of memory
        la   a0, before
        call print_str
        call print_list

outer:                          # one pass through the list
        li   s2, 0              # s2 = 1 if this pass swapped anything
        la   s0, list           # s0 -> the current number
        li   s1, N - 1          # s1 = comparisons left in this pass
inner:
        lw   t0, 0(s0)          # t0 = this number
        lw   t1, 4(s0)          # t1 = the next one
        ble  t0, t1, in_order   # already in order: leave them
        sw   t1, 0(s0)          # otherwise swap them in memory
        sw   t0, 4(s0)
        li   s2, 1
in_order:
        addi s0, s0, 4
        addi s1, s1, -1
        bnez s1, inner
        bnez s2, outer          # something moved: do another pass

        la   a0, after
        call print_str
        call print_list
        li   a0, 0
        ecall

# print_list: print the N numbers in `list` on one line.
print_list:
        addi sp, sp, -4         # save the return address on the stack,
        sw   ra, 0(sp)          # because the calls below overwrite ra
        la   s4, list
        li   s5, N
pl_loop:
        lw   a0, 0(s4)
        call print_dec
        li   a0, ' '
        call print_char
        addi s4, s4, 4
        addi s5, s5, -1
        bnez s5, pl_loop
        li   a0, '\n'
        call print_char
        lw   ra, 0(sp)
        addi sp, sp, 4
        ret

.data
before: .asciz "before: "
after:  .asciz "after:  "
.align 2
list:   .word 42, 7, 93, 18, 64, 3, 55, 21, 80, 36

.include "lib/print.inc"
