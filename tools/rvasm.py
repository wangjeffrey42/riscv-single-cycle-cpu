#!/usr/bin/env python3
"""rvasm.py: a small RV32I assembler, written for this project.

It turns RISC-V assembly (.s) into a hex file the CPU's memories load with
$readmemh: one 32-bit word per line, starting at address 0.

    python3 tools/rvasm.py programs/fib.s -o build/programs/fib.hex

It also writes <output>.map.json, which maps each instruction address back to
its source line. The visualizer and the debugger use it to show the program.

Supported:
  * All 37 RV32I instructions, plus ecall, ebreak, and fence
  * Register names x0..x31 and ABI names (zero, ra, sp, a0, t0, s0/fp, ...)
  * Labels, # comments, numbers in decimal, hex (0x), binary (0b), 'c' chars
  * Simple expressions: label+4, (1<<12)-1, CONST*2
  * Pseudo-instructions: nop li la mv not neg seqz snez sltz sgtz j jr ret
    call tail beqz bnez blez bgez bltz bgtz bgt ble bgtu bleu
  * Directives: .text .data .word .half .byte .ascii .asciz/.string
    .space/.zero .align .equ/.set .globl (ignored) .macro/.endm .include
  * .text is placed at address 0; .data follows it, word-aligned

Why not use GCC? The GNU toolchain is a large install. A self-contained
assembler keeps the project easy to set up and lets CI run in seconds.
"""

import argparse
import json
import os
import re
import sys

MEM_BYTES = 64 * 1024  # must match WORDS * 4 in rtl/imem.sv and rtl/dmem.sv

ABI_NAMES = [
    "zero", "ra", "sp", "gp", "tp", "t0", "t1", "t2",
    "s0", "s1", "a0", "a1", "a2", "a3", "a4", "a5",
    "a6", "a7", "s2", "s3", "s4", "s5", "s6", "s7",
    "s8", "s9", "s10", "s11", "t3", "t4", "t5", "t6",
]
REGS = {f"x{i}": i for i in range(32)}
REGS.update({name: i for i, name in enumerate(ABI_NAMES)})
REGS["fp"] = 8

# mnemonic -> (funct3, funct7)
R_TYPE = {
    "add": (0, 0x00), "sub": (0, 0x20), "sll": (1, 0x00), "slt": (2, 0x00),
    "sltu": (3, 0x00), "xor": (4, 0x00), "srl": (5, 0x00), "sra": (5, 0x20),
    "or": (6, 0x00), "and": (7, 0x00),
}
I_ARITH = {"addi": 0, "slti": 2, "sltiu": 3, "xori": 4, "ori": 6, "andi": 7}
I_SHIFT = {"slli": (1, 0x00), "srli": (5, 0x00), "srai": (5, 0x20)}
LOADS = {"lb": 0, "lh": 1, "lw": 2, "lbu": 4, "lhu": 5}
STORES = {"sb": 0, "sh": 1, "sw": 2}
BRANCHES = {"beq": 0, "bne": 1, "blt": 4, "bge": 5, "bltu": 6, "bgeu": 7}

OP = {
    "LUI": 0x37, "AUIPC": 0x17, "JAL": 0x6F, "JALR": 0x67, "BRANCH": 0x63,
    "LOAD": 0x03, "STORE": 0x23, "IMM": 0x13, "REG": 0x33, "FENCE": 0x0F,
    "SYSTEM": 0x73,
}


class AsmError(Exception):
    pass


# ---------------------------------------------------------------- encoding

def check_range(value, lo, hi, what):
    if not lo <= value <= hi:
        raise AsmError(f"{what} {value} out of range [{lo}, {hi}]")


def enc_r(f7, rs2, rs1, f3, rd, op):
    return (f7 << 25) | (rs2 << 20) | (rs1 << 15) | (f3 << 12) | (rd << 7) | op


def enc_i(imm, rs1, f3, rd, op):
    check_range(imm, -2048, 2047, "immediate")
    return ((imm & 0xFFF) << 20) | (rs1 << 15) | (f3 << 12) | (rd << 7) | op


def enc_s(imm, rs2, rs1, f3, op):
    check_range(imm, -2048, 2047, "store offset")
    return (((imm >> 5) & 0x7F) << 25) | (rs2 << 20) | (rs1 << 15) | (f3 << 12) \
        | ((imm & 0x1F) << 7) | op


def enc_b(imm, rs2, rs1, f3, op):
    check_range(imm, -4096, 4094, "branch offset")
    if imm & 1:
        raise AsmError(f"branch offset {imm} is odd")
    return (((imm >> 12) & 1) << 31) | (((imm >> 5) & 0x3F) << 25) | (rs2 << 20) \
        | (rs1 << 15) | (f3 << 12) | (((imm >> 1) & 0xF) << 8) \
        | (((imm >> 11) & 1) << 7) | op


def enc_u(imm20, rd, op):
    check_range(imm20, -(1 << 19), (1 << 20) - 1, "upper immediate")
    return ((imm20 & 0xFFFFF) << 12) | (rd << 7) | op


def enc_j(imm, rd, op):
    check_range(imm, -(1 << 20), (1 << 20) - 2, "jump offset")
    if imm & 1:
        raise AsmError(f"jump offset {imm} is odd")
    return (((imm >> 20) & 1) << 31) | (((imm >> 1) & 0x3FF) << 21) \
        | (((imm >> 11) & 1) << 20) | (((imm >> 12) & 0xFF) << 12) | (rd << 7) | op


def to_signed32(v):
    v &= 0xFFFFFFFF
    return v - (1 << 32) if v & 0x80000000 else v


def split_hi_lo(v):
    """Split a 32-bit value into (hi20, lo12) with (hi20 << 12) + lo12 == v.
    lo12 is signed, so hi20 is rounded up when lo12 would be negative."""
    v &= 0xFFFFFFFF
    lo = ((v & 0xFFF) ^ 0x800) - 0x800
    hi = ((v - lo) >> 12) & 0xFFFFF
    return hi, lo


# ---------------------------------------------------------------- parsing

def strip_comment(line):
    """Remove a # comment, but not a # inside a string or character literal."""
    out, quote = [], None
    i = 0
    while i < len(line):
        c = line[i]
        if quote:
            out.append(c)
            if c == "\\" and i + 1 < len(line):
                out.append(line[i + 1])
                i += 1
            elif c == quote:
                quote = None
        elif c in "\"'":
            quote = c
            out.append(c)
        elif c == "#":
            break
        else:
            out.append(c)
        i += 1
    return "".join(out).strip()


def split_operands(text):
    """Split on commas that are not inside quotes or parentheses."""
    parts, cur, depth, quote = [], [], 0, None
    for i, c in enumerate(text):
        if quote:
            cur.append(c)
            if c == quote and text[i - 1] != "\\":
                quote = None
            continue
        if c in "\"'":
            quote = c
        elif c == "(":
            depth += 1
        elif c == ")":
            depth -= 1
        elif c == "," and depth == 0:
            parts.append("".join(cur).strip())
            cur = []
            continue
        cur.append(c)
    if cur or parts:
        parts.append("".join(cur).strip())
    return [p for p in parts if p != ""]


ESCAPES = {"n": "\n", "t": "\t", "0": "\0", "\\": "\\", "'": "'", '"': '"', "r": "\r"}


def parse_string(text):
    text = text.strip()
    if len(text) < 2 or text[0] != '"' or text[-1] != '"':
        raise AsmError(f"expected a string in double quotes, got {text}")
    out, i, body = bytearray(), 0, text[1:-1]
    while i < len(body):
        c = body[i]
        if c == "\\" and i + 1 < len(body):
            nxt = body[i + 1]
            if nxt not in ESCAPES:
                raise AsmError(f"unknown escape \\{nxt}")
            out += ESCAPES[nxt].encode()
            i += 2
        else:
            out += c.encode()
            i += 1
    return bytes(out)


TOKEN_RE = re.compile(r"\s*(0[xX][0-9a-fA-F_]+|0[bB][01_]+|\d+|'(?:\\.|[^'])'|[A-Za-z_.$][\w.$]*|<<|>>|[-+*/%&|^~()])")


def eval_expr(text, symbols, where):
    """Evaluate a small integer expression. Symbols are labels and .equ names."""
    pos, parts = 0, []
    text = text.strip()
    while pos < len(text):
        m = TOKEN_RE.match(text, pos)
        if not m:
            raise AsmError(f"can't parse expression '{text}'")
        tok = m.group(1)
        pos = m.end()
        if tok[0].isdigit():
            parts.append(str(int(tok.replace("_", ""), 0)))
        elif tok[0] == "'":
            ch = tok[1:-1]
            ch = ESCAPES.get(ch[1], ch[1]) if ch.startswith("\\") else ch
            parts.append(str(ord(ch)))
        elif tok[0].isalpha() or tok[0] in "_.$":
            if tok not in symbols:
                raise AsmError(f"undefined symbol '{tok}'{where}")
            parts.append(f"({symbols[tok]})")
        elif tok == "/":
            parts.append("//")
        else:
            parts.append(tok)
    try:
        return int(eval(" ".join(parts), {"__builtins__": {}}, {}))
    except Exception as exc:  # syntax errors, division by zero
        raise AsmError(f"bad expression '{text}': {exc}") from None


def parse_reg(text):
    name = text.strip().lower()
    if name not in REGS:
        raise AsmError(f"unknown register '{text}'")
    return REGS[name]


def parse_mem(text):
    """Parse 'offset(reg)' or '(reg)'. Returns (offset_text, reg)."""
    m = re.fullmatch(r"(.*)\(\s*([\w]+)\s*\)", text.strip())
    if not m:
        raise AsmError(f"expected offset(register), got '{text}'")
    return (m.group(1).strip() or "0"), parse_reg(m.group(2))


# ---------------------------------------------------------------- source lines

class Loc:
    """Where a line came from: file and line number (prints as file:line)."""

    def __init__(self, file, line):
        self.file, self.line = file, line

    def __str__(self):
        return f"{self.file}:{self.line}"


def read_includes(source, filename, depth=0):
    """Return [(Loc, text)] for every line, with each `.include "file"` line
    replaced by that file's lines (path relative to the including file)."""
    out = []
    for n, line in enumerate(source.splitlines(), 1):
        m = re.match(r'\s*\.include\s+"([^"]+)"', line)
        if m:
            if depth > 10:
                raise AsmError(f"{filename}:{n}: .include nested too deep")
            path = os.path.join(os.path.dirname(filename), m.group(1))
            try:
                with open(path) as f:
                    out += read_includes(f.read(), path, depth + 1)
            except OSError as e:
                raise AsmError(f"{filename}:{n}: can't include {m.group(1)}: {e.strerror}") from None
        else:
            out.append((Loc(filename, n), line))
    return out


# ---------------------------------------------------------------- macros

def expand_macros(lines):
    """GNU-style .macro NAME a, b ... .endm with \\a substitution and \\@ counter.
    Takes [(Loc, text)]; returns [(Loc, text, origin_text)]."""
    macros, out, counter = {}, [], [0]

    def expand(lineno, text, origin, depth):
        if depth > 50:
            raise AsmError(f"{lineno}: macro recursion too deep")
        stripped = strip_comment(text)
        m = re.match(r"([A-Za-z_][\w]*)\s*(.*)$", stripped)
        if m and m.group(1) in macros:
            params, body = macros[m.group(1)]
            args = split_operands(m.group(2))
            if len(args) != len(params):
                raise AsmError(f"{lineno}: macro {m.group(1)} takes {len(params)} arguments, got {len(args)}")
            counter[0] += 1
            for bline in body:
                for p, a in sorted(zip(params, args), key=lambda pa: -len(pa[0])):
                    bline = bline.replace("\\" + p, a)
                bline = bline.replace("\\@", str(counter[0]))
                expand(lineno, bline, origin, depth + 1)
        else:
            out.append((lineno, text, origin))

    i = 0
    while i < len(lines):
        lineno, text = lines[i]
        s = strip_comment(text)
        m = re.match(r"\.macro\s+([A-Za-z_]\w*)\s*(.*)$", s)
        if m:
            params = [p.strip() for p in re.split(r"[,\s]+", m.group(2)) if p.strip()]
            body, i = [], i + 1
            while i < len(lines) and strip_comment(lines[i][1]) != ".endm":
                body.append(lines[i][1])
                i += 1
            if i == len(lines):
                raise AsmError(f"{lineno}: .macro {m.group(1)} has no .endm")
            macros[m.group(1)] = (params, body)
        else:
            expand(lineno, text, text, 0)
        i += 1
    return out


# ---------------------------------------------------------------- assembler

class Item:
    """One instruction or data directive, with its section and size."""

    def __init__(self, lineno, src, section, kind, name, ops, size):
        self.lineno, self.src, self.section = lineno, src, section
        self.kind, self.name, self.ops, self.size = kind, name, ops, size
        self.offset = 0
        self.addr = 0


def li_size(value):
    v = to_signed32(value)
    if -2048 <= v <= 2047:
        return 1
    _, lo = split_hi_lo(v)
    return 1 if lo == 0 else 2


INSTR_NAMES = (set(R_TYPE) | set(I_ARITH) | set(I_SHIFT) | set(LOADS) | set(STORES)
               | set(BRANCHES) | {"lui", "auipc", "jal", "jalr", "ecall", "ebreak", "fence"})
PSEUDO_1 = {"nop", "mv", "not", "neg", "seqz", "snez", "sltz", "sgtz", "j", "jr", "ret",
            "call", "tail", "beqz", "bnez", "blez", "bgez", "bltz", "bgtz", "bgt", "ble",
            "bgtu", "bleu"}


def assemble(source, filename="<input>"):
    expanded = expand_macros(read_includes(source, filename))

    symbols, labels = {}, {}  # labels: name -> (section, offset)
    items = []
    section = "text"
    offsets = {"text": 0, "data": 0}

    def err(loc, msg):
        return AsmError(f"{loc}: {msg}")

    # ---- Pass 1: sizes and label offsets ----
    for lineno, text, origin in expanded:
        s = strip_comment(text)
        while True:  # labels, possibly several, possibly followed by more
            m = re.match(r"([A-Za-z_.$][\w.$]*)\s*:(.*)$", s)
            if not m:
                break
            name = m.group(1)
            if name in labels or name in symbols:
                raise err(lineno, f"label '{name}' defined twice")
            labels[name] = (section, offsets[section])
            s = m.group(2).strip()
        if not s:
            continue
        m = re.match(r"(\S+)\s*(.*)$", s)
        name, rest = m.group(1).lower(), m.group(2)
        try:
            if name.startswith("."):
                if name in (".text", ".data"):
                    section = name[1:]
                    continue
                if name in (".globl", ".global", ".section", ".type", ".size", ".file", ".option"):
                    continue
                if name in (".equ", ".set"):
                    ops = split_operands(rest)
                    known = dict(symbols)
                    symbols[ops[0]] = eval_expr(ops[1], known, "")
                    continue
                if name == ".align":  # power of two, like GNU as on RISC-V
                    align = 1 << eval_expr(rest, symbols, "")
                    pad = (-offsets[section]) % align
                    item = Item(lineno, origin, section, "data", ".space", [str(pad)], pad)
                elif name == ".word":
                    n = len(split_operands(rest))
                    item = Item(lineno, origin, section, "data", name, split_operands(rest), 4 * n)
                elif name == ".half":
                    n = len(split_operands(rest))
                    item = Item(lineno, origin, section, "data", name, split_operands(rest), 2 * n)
                elif name == ".byte":
                    n = len(split_operands(rest))
                    item = Item(lineno, origin, section, "data", name, split_operands(rest), n)
                elif name in (".ascii", ".asciz", ".string"):
                    data = parse_string(rest)
                    if name != ".ascii":
                        data += b"\0"
                    item = Item(lineno, origin, section, "data", ".bytes", data, len(data))
                elif name in (".space", ".zero", ".skip"):
                    n = eval_expr(rest, symbols, "")
                    item = Item(lineno, origin, section, "data", ".space", [str(n)], n)
                else:
                    raise AsmError(f"unknown directive {name}")
            else:
                ops = split_operands(rest)
                if name == "li":
                    if len(ops) != 2:
                        raise AsmError("li takes 2 operands")
                    try:
                        size = 4 * li_size(eval_expr(ops[1], symbols, ""))
                    except AsmError:
                        size = 8  # refers to a label: address unknown yet, use lui + addi
                    item = Item(lineno, origin, section, "instr", name, ops, size)
                elif name == "la":
                    item = Item(lineno, origin, section, "instr", name, ops, 8)
                elif name in INSTR_NAMES or name in PSEUDO_1:
                    item = Item(lineno, origin, section, "instr", name, ops, 4)
                else:
                    raise AsmError(f"unknown instruction '{name}'")
                if offsets[section] % 4:
                    raise AsmError("instruction is not 4-byte aligned (add .align 2)")
        except AsmError as e:
            raise err(lineno, e) from None
        item.offset = offsets[section]
        offsets[section] += item.size
        items.append(item)

    # ---- Place sections: text at 0, data right after (word-aligned) ----
    base = {"text": 0, "data": (offsets["text"] + 3) & ~3}
    total = base["data"] + offsets["data"]
    if total > MEM_BYTES:
        raise AsmError(f"{filename}: program is {total} bytes; memory is {MEM_BYTES}")
    for name, (sec, off) in labels.items():
        symbols[name] = base[sec] + off
    for item in items:
        item.addr = base[item.section] + item.offset

    # ---- Pass 2: encode ----
    image = bytearray(total)
    line_map = {}

    for item in items:
        try:
            if item.kind == "data":
                data = encode_data(item, symbols)
            else:
                words = encode_instr(item, symbols)
                data = b"".join(w.to_bytes(4, "little") for w in words)
                for k in range(len(words)):
                    # "line" first: tb/cpu_top_sim.cpp's small reader expects it there
                    line_map[item.addr + 4 * k] = {
                        "line": item.lineno.line, "file": os.path.basename(item.lineno.file),
                        "src": item.src.strip(), "cont": k > 0}
        except AsmError as e:
            raise err(item.lineno, e) from None
        assert len(data) == item.size, (item.name, len(data), item.size)
        image[item.addr:item.addr + item.size] = data

    label_addrs = {name: symbols[name] for name in labels}
    return bytes(image), line_map, label_addrs


def encode_data(item, symbols):
    if item.name == ".bytes":
        return item.ops
    if item.name == ".space":
        return bytes(int(item.ops[0]))
    width = {".word": 4, ".half": 2, ".byte": 1}[item.name]
    out = bytearray()
    for op in item.ops:
        v = eval_expr(op, symbols, "")
        out += (v & ((1 << (8 * width)) - 1)).to_bytes(width, "little")
    return bytes(out)


def encode_instr(item, symbols):
    name, ops, pc = item.name, item.ops, item.addr

    def need(n):
        if len(ops) != n:
            raise AsmError(f"{name} takes {n} operand(s), got {len(ops)}")

    def imm(text):
        return eval_expr(text, symbols, "")

    def target(text):  # branch / jump target: a label or expression -> pc-relative offset
        return eval_expr(text, symbols, "") - pc

    # ---- pseudo-instructions: rewrite and recurse ----
    pseudo = {
        "nop": lambda: [("addi", ["x0", "x0", "0"])],
        "mv": lambda: [("addi", [ops[0], ops[1], "0"])],
        "not": lambda: [("xori", [ops[0], ops[1], "-1"])],
        "neg": lambda: [("sub", [ops[0], "x0", ops[1]])],
        "seqz": lambda: [("sltiu", [ops[0], ops[1], "1"])],
        "snez": lambda: [("sltu", [ops[0], "x0", ops[1]])],
        "sltz": lambda: [("slt", [ops[0], ops[1], "x0"])],
        "sgtz": lambda: [("slt", [ops[0], "x0", ops[1]])],
        "j": lambda: [("jal", ["x0", ops[0]])],
        "jr": lambda: [("jalr", ["x0", f"0({ops[0]})"])],
        "ret": lambda: [("jalr", ["x0", "0(ra)"])],
        "call": lambda: [("jal", ["ra", ops[0]])],
        "tail": lambda: [("jal", ["x0", ops[0]])],
        "beqz": lambda: [("beq", [ops[0], "x0", ops[1]])],
        "bnez": lambda: [("bne", [ops[0], "x0", ops[1]])],
        "blez": lambda: [("bge", ["x0", ops[0], ops[1]])],
        "bgez": lambda: [("bge", [ops[0], "x0", ops[1]])],
        "bltz": lambda: [("blt", [ops[0], "x0", ops[1]])],
        "bgtz": lambda: [("blt", ["x0", ops[0], ops[1]])],
        "bgt": lambda: [("blt", [ops[1], ops[0], ops[2]])],
        "ble": lambda: [("bge", [ops[1], ops[0], ops[2]])],
        "bgtu": lambda: [("bltu", [ops[1], ops[0], ops[2]])],
        "bleu": lambda: [("bgeu", [ops[1], ops[0], ops[2]])],
    }
    if name in pseudo:
        words = []
        for k, (n2, o2) in enumerate(pseudo[name]()):
            sub = Item(item.lineno, item.src, item.section, "instr", n2, o2, 4)
            sub.addr = pc + 4 * k
            words += encode_instr(sub, symbols)
        return words

    if name == "li":
        need(2)
        rd = parse_reg(ops[0])
        v = to_signed32(imm(ops[1]))
        if item.size == 8:  # sized in pass 1 as two instructions (label operand)
            hi, lo = split_hi_lo(v)
            return [enc_u(hi, rd, OP["LUI"]), enc_i(lo, rd, 0, rd, OP["IMM"])]
        if -2048 <= v <= 2047:
            return [enc_i(v, 0, 0, rd, OP["IMM"])]
        hi, lo = split_hi_lo(v)
        words = [enc_u(hi, rd, OP["LUI"])]
        if lo != 0:
            words.append(enc_i(lo, rd, 0, rd, OP["IMM"]))
        return words

    if name == "la":  # pc-relative, so the program works wherever it's loaded
        need(2)
        rd = parse_reg(ops[0])
        hi, lo = split_hi_lo(imm(ops[1]) - pc)
        return [enc_u(hi, rd, OP["AUIPC"]), enc_i(lo, rd, 0, rd, OP["IMM"])]

    # ---- real instructions ----
    if name in R_TYPE:
        need(3)
        f3, f7 = R_TYPE[name]
        return [enc_r(f7, parse_reg(ops[2]), parse_reg(ops[1]), f3, parse_reg(ops[0]), OP["REG"])]
    if name in I_ARITH:
        need(3)
        return [enc_i(imm(ops[2]), parse_reg(ops[1]), I_ARITH[name], parse_reg(ops[0]), OP["IMM"])]
    if name in I_SHIFT:
        need(3)
        f3, f7 = I_SHIFT[name]
        shamt = imm(ops[2])
        check_range(shamt, 0, 31, "shift amount")
        return [enc_r(f7, shamt, parse_reg(ops[1]), f3, parse_reg(ops[0]), OP["IMM"])]
    if name in LOADS:
        need(2)
        off, rs1 = parse_mem(ops[1])
        return [enc_i(imm(off), rs1, LOADS[name], parse_reg(ops[0]), OP["LOAD"])]
    if name in STORES:
        need(2)
        off, rs1 = parse_mem(ops[1])
        return [enc_s(imm(off), parse_reg(ops[0]), rs1, STORES[name], OP["STORE"])]
    if name in BRANCHES:
        need(3)
        return [enc_b(target(ops[2]), parse_reg(ops[1]), parse_reg(ops[0]), BRANCHES[name], OP["BRANCH"])]
    if name == "lui":
        need(2)
        return [enc_u(imm(ops[1]), parse_reg(ops[0]), OP["LUI"])]
    if name == "auipc":
        need(2)
        return [enc_u(imm(ops[1]), parse_reg(ops[0]), OP["AUIPC"])]
    if name == "jal":
        if len(ops) == 1:
            return [enc_j(target(ops[0]), 1, OP["JAL"])]
        need(2)
        return [enc_j(target(ops[1]), parse_reg(ops[0]), OP["JAL"])]
    if name == "jalr":
        if len(ops) == 1:                      # jalr rs
            return [enc_i(0, parse_reg(ops[0]), 0, 1, OP["JALR"])]
        if len(ops) == 2:                      # jalr rd, off(rs)
            off, rs1 = parse_mem(ops[1])
            return [enc_i(imm(off), rs1, 0, parse_reg(ops[0]), OP["JALR"])]
        need(3)                                # jalr rd, rs, off
        return [enc_i(imm(ops[2]), parse_reg(ops[1]), 0, parse_reg(ops[0]), OP["JALR"])]
    if name == "ecall":
        return [OP["SYSTEM"]]
    if name == "ebreak":
        return [(1 << 20) | OP["SYSTEM"]]
    if name == "fence":
        return [0x0FF0000F]
    raise AsmError(f"unknown instruction '{name}'")


def write_hex(image, path):
    padded = image + bytes((-len(image)) % 4)
    with open(path, "w") as f:
        for i in range(0, len(padded), 4):
            f.write(f"{int.from_bytes(padded[i:i + 4], 'little'):08x}\n")


def main():
    ap = argparse.ArgumentParser(description="Assemble RV32I assembly into a $readmemh hex file.")
    ap.add_argument("source")
    ap.add_argument("-o", "--output", required=True, help="output .hex file")
    ap.add_argument("-l", "--listing", action="store_true", help="print a listing")
    args = ap.parse_args()

    with open(args.source) as f:
        source = f.read()
    try:
        image, line_map, labels = assemble(source, args.source)
    except AsmError as e:
        print(f"error: {e}", file=sys.stderr)
        sys.exit(1)

    write_hex(image, args.output)
    with open(args.output + ".map.json", "w") as f:
        json.dump({"source": source, "lines": {str(k): v for k, v in line_map.items()},
                   "labels": labels}, f)

    if args.listing:
        for addr in sorted(line_map):
            word = int.from_bytes(image[addr:addr + 4], "little")
            info = line_map[addr]
            print(f"{addr:08x}  {word:08x}  {'' if info['cont'] else info['src']}")


if __name__ == "__main__":
    main()
