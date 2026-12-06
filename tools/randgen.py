#!/usr/bin/env python3
"""randgen.py: generates random RV32I programs for differential testing.

Hand-written tests only check the cases a person thought of. Random programs
throw thousands of instruction combinations at the CPU, with random values,
and the test runner checks that the hardware and the reference model agree on
every single one.

Each program:
  * fills every register with a random value
  * points x31 at a scratch data area (loads and stores use it as a base)
  * runs random instructions of every type: arithmetic, shifts, compares,
    lui/auipc, loads and stores of every size, branches, jal, and jalr
  * branches and jumps only go forward, so every program finishes
  * ends with ecall

    python3 tools/randgen.py 42 > build/rand.s
"""

import random
import sys

R_OPS = ["add", "sub", "sll", "slt", "sltu", "xor", "srl", "sra", "or", "and"]
I_OPS = ["addi", "slti", "sltiu", "xori", "ori", "andi"]
SHIFT_OPS = ["slli", "srli", "srai"]
LOAD_OPS = ["lb", "lh", "lw", "lbu", "lhu"]
STORE_OPS = ["sb", "sh", "sw"]
BRANCH_OPS = ["beq", "bne", "blt", "bge", "bltu", "bgeu"]

BASE = "x31"       # data pointer, never overwritten
TMP = "x30"        # used for jalr targets
DATA_BYTES = 4096  # scratch area size; BASE points at its middle

# Interesting values: edge cases where bugs hide, mixed with random ones.
SPECIAL = [0, 1, -1, 2, 0x7FFFFFFF, -0x80000000, 0x80000000, 0xFFFF, 0x8000, 0x7FF, -2048, 31, 32]


def rand_value(rng):
    return rng.choice(SPECIAL) if rng.random() < 0.3 else rng.getrandbits(32)


def rand_reg(rng, dest=False):
    # Destinations avoid x30/x31; sources can be anything (including x0).
    hi = 29 if dest else 31
    return f"x{rng.randint(0 if not dest else 1, hi)}"


def generate(seed, length=400):
    rng = random.Random(seed)
    out = [f"# random program, seed {seed}", ""]
    for r in range(1, 30):
        out.append(f"    li x{r}, {rand_value(rng) & 0xFFFFFFFF:#x}")
    out.append(f"    la {BASE}, data + {DATA_BYTES // 2}")

    label = 0
    pending = []  # (instructions remaining, label) for forward branches

    def emit(*lines):
        # Lines emitted together stay together: no branch label lands between them.
        for line in lines:
            out.append("    " + line)
        for p in pending:
            p[0] -= 1
        while pending and pending[0][0] <= 0:
            out.append(f"L{pending.pop(0)[1]}:")

    for _ in range(length):
        kind = rng.choices(["r", "i", "shift", "upper", "load", "store", "branch", "jal", "jalr"],
                           weights=[20, 15, 8, 4, 10, 10, 8, 3, 2])[0]
        rd, rs1, rs2 = rand_reg(rng, True), rand_reg(rng), rand_reg(rng)
        if kind == "r":
            emit(f"{rng.choice(R_OPS)} {rd}, {rs1}, {rs2}")
        elif kind == "i":
            emit(f"{rng.choice(I_OPS)} {rd}, {rs1}, {rng.randint(-2048, 2047)}")
        elif kind == "shift":
            emit(f"{rng.choice(SHIFT_OPS)} {rd}, {rs1}, {rng.randint(0, 31)}")
        elif kind == "upper":
            emit(f"{rng.choice(['lui', 'auipc'])} {rd}, {rng.getrandbits(20):#x}")
        elif kind in ("load", "store"):
            op = rng.choice(LOAD_OPS if kind == "load" else STORE_OPS)
            size = {"b": 1, "h": 2, "w": 4}[op[1]]
            off = rng.randrange(-DATA_BYTES // 2, DATA_BYTES // 2 - 4, size)
            if kind == "load":
                emit(f"{op} {rd}, {off}({BASE})")
            else:
                emit(f"{op} {rs2}, {off}({BASE})")
        elif kind == "branch":
            label += 1
            emit(f"{rng.choice(BRANCH_OPS)} {rs1}, {rs2}, L{label}")
            pending.append([rng.randint(1, 6), label])
            pending.sort()
        elif kind == "jal":
            label += 1
            emit(f"jal {rd}, L{label}")
            pending.append([rng.randint(1, 4), label])
            pending.sort()
        elif kind == "jalr":
            # auipc TMP, 0 ; jalr rd, 12(TMP) skips exactly one instruction.
            # Odd offsets check that jalr clears bit 0 of the target.
            emit(f"auipc {TMP}, 0",
                 f"jalr {rd}, {rng.choice([12, 13])}({TMP})",
                 f"addi {rd}, {rd}, 1    # skipped")

    for _, lbl in pending:
        out.append(f"L{lbl}:")
    out.append("    ecall")
    out.append("")
    out.append(".data")
    out.append("data:")
    for _ in range(DATA_BYTES // 4):
        out.append(f"    .word {rng.getrandbits(32):#x}")
    return "\n".join(out) + "\n"


if __name__ == "__main__":
    print(generate(int(sys.argv[1]) if len(sys.argv) > 1 else 1), end="")
