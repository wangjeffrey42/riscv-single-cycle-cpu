# primes.s: find every prime number below 100 with the Sieve of Eratosthenes.
#
# Start with every number unmarked. Take the next unmarked number p: it's
# prime. Mark 2p, 3p, 4p, ... as "not prime" by adding p again and again
# (no multiplication needed). Repeat up to 100.

.equ LIMIT, 100

        la   s0, sieve          # s0 = one byte per number: 0 = maybe prime, 1 = not
        li   s1, 2              # s1 = p, the number being checked
        li   s2, LIMIT
next:
        add  t0, s0, s1
        lbu  t1, 0(t0)          # is p marked?
        bnez t1, advance        # yes: not prime, skip it

        mv   a0, s1             # p is prime: print it
        call print_dec
        li   a0, ' '
        call print_char

        add  s3, s1, s1         # s3 = 2p, the first multiple
cross_out:
        bge  s3, s2, advance    # past the end of the sieve
        add  t0, s0, s3
        li   t1, 1
        sb   t1, 0(t0)          # mark the multiple as not prime
        add  s3, s3, s1         # next multiple
        j    cross_out
advance:
        addi s1, s1, 1
        blt  s1, s2, next

        li   a0, '\n'
        call print_char
        li   a0, 0
        ecall

.data
sieve:
        .space LIMIT

.include "lib/print.inc"
