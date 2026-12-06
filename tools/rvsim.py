#!/usr/bin/env python3
"""rvsim.py: a reference RV32I simulator (the "golden model").

It runs the same hex file as the hardware, but written the obvious software
way: decode the instruction, do what the spec says. The test suite runs every
program on both and compares them instruction by instruction. If the
hardware and this model ever disagree, one of them has a bug.

It follows the same memory rules as the hardware (rtl/dmem.sv):
  * 64 KiB of memory at address 0, loaded from the hex file
  * loads outside memory return 0, stores outside memory are ignored
  * a byte store to 0x10000000 prints a character (the console)
  * misaligned accesses use the word (or halfword) they fall in
  * ecall / ebreak halt the program; the exit code is register a0

    python3 tools/rvsim.py build/programs/fib.hex            # run, print output
    python3 tools/rvsim.py prog.hex --trace trace.log         # write a commit log
"""

import argparse
import sys

MEM_BYTES = 64 * 1024
CONSOLE_ADDR = 0x1000_0000
MASK = 0xFFFFFFFF


def sext(value, bits):
    sign = 1 << (bits - 1)
    return ((value & ((1 << bits) - 1)) ^ sign) - sign


def signed(v):
    return sext(v, 32)


def load_hex(path):
    mem = bytearray(MEM_BYTES)
    with open(path) as f:
        words = [line.strip() for line in f if line.strip() and not line.startswith("//")]
    for i, w in enumerate(words):
        mem[4 * i:4 * i + 4] = int(w, 16).to_bytes(4, "little")
    return mem


def commit_line(pc, instr, rd=None, value=None, store=None):
    """One line of the commit log. tb/cpu_top_sim.cpp writes the same format."""
    s = f"{pc:08x} {instr:08x}"
    if rd:
        s += f" x{rd}={value:08x}"
    if store:
        addr, data, size = store
        s += f" M[{addr:08x}]={data:0{2 * size}x}"
    return s


class Machine:
    def __init__(self, mem):
        self.mem = mem
        self.x = [0] * 32
        self.pc = 0
        self.halted = False
        self.output = []

    # ---- memory, following rtl/dmem.sv ----
    def word_at(self, addr):
        if addr >= MEM_BYTES:
            return 0
        a = addr & ~3
        return int.from_bytes(self.mem[a:a + 4], "little")

    def load(self, addr, funct3):
        word = self.word_at(addr)
        byte = (word >> (8 * (addr & 3))) & 0xFF
        half = (word >> (16 * ((addr >> 1) & 1))) & 0xFFFF
        if funct3 == 0:
            return sext(byte, 8) & MASK
        if funct3 == 1:
            return sext(half, 16) & MASK
        if funct3 == 4:
            return byte
        if funct3 == 5:
            return half
        return word

    def store(self, addr, value, funct3):
        size = {0: 1, 1: 2}.get(funct3 & 3, 4)
        data = value & ((1 << (8 * size)) - 1)
        if addr == CONSOLE_ADDR:
            self.output.append(chr(value & 0xFF))
        if addr < MEM_BYTES:
            if size == 1:
                shift = 8 * (addr & 3)
            elif size == 2:
                shift = 16 * ((addr >> 1) & 1)
            else:
                shift = 0
            mask = ((1 << (8 * size)) - 1) << shift
            a = addr & ~3
            old = int.from_bytes(self.mem[a:a + 4], "little")
            new = (old & ~mask) | ((data << shift) & mask)
            self.mem[a:a + 4] = new.to_bytes(4, "little")
        return (addr, data, size)

    # ---- one instruction ----
    def step(self):
        pc = self.pc
        a = pc & (MEM_BYTES - 1) & ~3
        instr = int.from_bytes(self.mem[a:a + 4], "little")
        op = instr & 0x7F
        rd = (instr >> 7) & 31
        f3 = (instr >> 12) & 7
        rs1 = (instr >> 15) & 31
        rs2 = (instr >> 20) & 31
        bit30 = (instr >> 30) & 1
        v1, v2 = self.x[rs1], self.x[rs2]

        imm_i = sext(instr >> 20, 12)
        imm_s = sext(((instr >> 25) << 5) | rd, 12)
        imm_b = sext((((instr >> 31) & 1) << 12) | (((instr >> 7) & 1) << 11)
                     | (((instr >> 25) & 0x3F) << 5) | (((instr >> 8) & 0xF) << 1), 13)
        imm_u = instr & 0xFFFFF000
        imm_j = sext((((instr >> 31) & 1) << 20) | (((instr >> 12) & 0xFF) << 12)
                     | (((instr >> 20) & 1) << 11) | (((instr >> 21) & 0x3FF) << 1), 21)

        result = None
        store = None
        next_pc = (pc + 4) & MASK

        def alu(f3, a, b, sub_or_sra):
            sh = b & 31
            if f3 == 0:
                return (a - b if sub_or_sra else a + b) & MASK
            if f3 == 1:
                return (a << sh) & MASK
            if f3 == 2:
                return int(signed(a) < signed(b))
            if f3 == 3:
                return int(a < b)
            if f3 == 4:
                return a ^ b
            if f3 == 5:
                return (signed(a) >> sh) & MASK if sub_or_sra else a >> sh
            if f3 == 6:
                return a | b
            return a & b

        if op == 0x33:                                  # R-type
            result = alu(f3, v1, v2, bit30)
        elif op == 0x13:                                # I-type arithmetic
            # addi has no "subi": bit 30 only matters for shifts (srai)
            result = alu(f3, v1, imm_i & MASK, bit30 if f3 == 5 else 0)
        elif op == 0x03:                                # loads
            result = self.load((v1 + imm_i) & MASK, f3)
        elif op == 0x23:                                # stores
            store = self.store((v1 + imm_s) & MASK, v2, f3)
        elif op == 0x63:                                # branches
            taken = {0: v1 == v2, 1: v1 != v2, 4: signed(v1) < signed(v2),
                     5: signed(v1) >= signed(v2), 6: v1 < v2, 7: v1 >= v2}.get(f3, False)
            if taken:
                next_pc = (pc + imm_b) & MASK
        elif op == 0x6F:                                # jal
            result = (pc + 4) & MASK
            next_pc = (pc + imm_j) & MASK
        elif op == 0x67:                                # jalr
            result = (pc + 4) & MASK
            next_pc = (v1 + imm_i) & MASK & ~1
        elif op == 0x37:                                # lui
            result = imm_u
        elif op == 0x17:                                # auipc
            result = (pc + imm_u) & MASK
        elif op == 0x0F:                                # fence: no-op
            pass
        elif op == 0x73:                                # ecall / ebreak
            self.halted = True
            next_pc = pc
        else:
            raise RuntimeError(f"illegal instruction {instr:08x} at pc {pc:08x}")

        written = rd if (result is not None and rd != 0) else None
        if written:
            self.x[rd] = result
        self.pc = next_pc
        return commit_line(pc, instr, written, result, store)


def run(hex_path, max_cycles=1_000_000, trace=None):
    m = Machine(load_hex(hex_path))
    lines = []
    cycles = 0
    while not m.halted:
        if cycles >= max_cycles:
            raise RuntimeError(f"no ecall after {max_cycles} instructions")
        lines.append(m.step())
        cycles += 1
    if trace:
        with open(trace, "w") as f:
            f.write("\n".join(lines) + "\n")
    return m, cycles


def main():
    ap = argparse.ArgumentParser(description="Reference RV32I simulator.")
    ap.add_argument("hex")
    ap.add_argument("--trace", help="write a commit log here")
    ap.add_argument("--max-cycles", type=int, default=1_000_000)
    args = ap.parse_args()
    try:
        m, cycles = run(args.hex, args.max_cycles, args.trace)
    except RuntimeError as e:
        print(f"rvsim: {e}", file=sys.stderr)
        sys.exit(2)
    sys.stdout.write("".join(m.output))
    print(f"\n[rvsim] halted after {cycles} instructions, exit code {m.x[10]}", file=sys.stderr)
    sys.exit(m.x[10] & 0xFF)


if __name__ == "__main__":
    main()
