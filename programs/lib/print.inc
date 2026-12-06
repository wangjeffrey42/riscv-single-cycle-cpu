# print.inc: console output for the demo programs.
#
# This CPU has no screen. Storing a byte to the console address 0x10000000
# prints it; the simulator watches for those stores.
#
#   print_char   a0 = a character
#   print_str    a0 = address of a string ending in a 0 byte
#   print_dec    a0 = a number (unsigned), printed in decimal
#
# They change only a0 and t0-t5, so callers keep their values in s registers.

.equ CONSOLE, 0x10000000

.text
print_char:
        li   t0, CONSOLE
        sb   a0, 0(t0)
        ret

print_str:
        li   t0, CONSOLE
ps_loop:
        lbu  t1, 0(a0)              # next character
        beqz t1, ps_done            # 0 marks the end
        sb   t1, 0(t0)
        addi a0, a0, 1
        j    ps_loop
ps_done:
        ret

# There's no divide instruction, so each digit is found by subtracting a power
# of ten (1000000000, 100000000, ..., 10, 1) as many times as it fits.
print_dec:
        la   t0, powers_of_ten      # t0 -> the current power of ten
        li   t3, 0                  # t3 = 1 once the first nonzero digit is printed
        li   t4, CONSOLE
pd_next:
        lw   t1, 0(t0)              # t1 = power of ten
        beqz t1, pd_done            # the table ends with 0
        li   t2, 0                  # t2 = this digit
pd_sub:
        bltu a0, t1, pd_digit       # doesn't fit any more
        sub  a0, a0, t1
        addi t2, t2, 1
        j    pd_sub
pd_digit:
        or   t3, t3, t2             # skip leading zeros...
        bnez t3, pd_print
        li   t5, 1
        bne  t1, t5, pd_skip        # ...but always print the ones digit
pd_print:
        addi t2, t2, '0'            # digit -> ASCII character
        sb   t2, 0(t4)
pd_skip:
        addi t0, t0, 4
        j    pd_next
pd_done:
        ret

.data
.align 2
powers_of_ten:
        .word 1000000000, 100000000, 10000000, 1000000, 100000
        .word 10000, 1000, 100, 10, 1, 0
.text
