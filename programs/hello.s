# hello.s: print a message, one character at a time.
#
# The CPU has no screen. Instead, storing a byte to address 0x10000000 (the
# "console") prints it; the simulator watches for those stores.
#
#   a0  points at the next character of the message
#   a1  the console address
#   t0  the current character

        la   a0, message        # a0 = address of the first character
        li   a1, 0x10000000     # a1 = console address
loop:
        lbu  t0, 0(a0)          # load one character (a byte)
        beqz t0, done           # a 0 byte marks the end of the string
        sb   t0, 0(a1)          # print it
        addi a0, a0, 1          # move to the next character
        j    loop
done:
        li   a0, 0              # exit code 0 = success
        ecall                   # stop the CPU

.data
message:
        .asciz "Hello from a RISC-V CPU built from scratch!\n"
