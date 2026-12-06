#!/usr/bin/env python3
"""demo.py: runs the showcase programs on the CPU, one after another.

    make demo                        # all of them
    python3 tools/demo.py --sim build/cpu/sim --pause hello fib    # wait for Enter between programs

For each program it prints what the program does (from the comment at the top
of its source file), runs it on the hardware simulation, and shows the
output and how many clock cycles it took.
"""

import argparse
import os
import subprocess
import sys
import time

BOLD, DIM, COPPER, TEAL, RESET = "\033[1m", "\033[2m", "\033[38;5;173m", "\033[38;5;73m", "\033[0m"
if not sys.stdout.isatty():
    BOLD = DIM = COPPER = TEAL = RESET = ""


def description(src):
    """The comment block at the top of the program, without the '# ' prefixes."""
    lines = []
    with open(src) as f:
        for line in f:
            if not line.startswith("#"):
                break
            lines.append(line[1:].strip())
    while lines and not lines[-1]:
        lines.pop()
    return lines


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--sim", required=True)
    ap.add_argument("--pause", action="store_true", help="wait for Enter between programs")
    ap.add_argument("programs", nargs="+")
    args = ap.parse_args()

    print(f"\n{BOLD}RISC-V single-cycle CPU{RESET}  {DIM}every program below runs on the SystemVerilog hardware,"
          f" simulated by Verilator{RESET}\n")
    total_cycles = 0
    for i, name in enumerate(args.programs):
        src = f"programs/{name}.s"
        hex_path = f"build/programs/{name}.hex"
        desc = description(src)
        title = desc[0] if desc else name
        if title.startswith(f"{name}.s:"):
            title = title[len(name) + 3:].strip()
            title = title[:1].upper() + title[1:]
        print(f"{COPPER}━━ {i + 1}/{len(args.programs)}  {BOLD}{title}{RESET}")
        for line in desc[1:]:
            print(f"   {DIM}{line}{RESET}")
        print()
        start = time.perf_counter()
        proc = subprocess.run([args.sim, f"+prog={hex_path}"], capture_output=True, text=True)
        elapsed = time.perf_counter() - start
        out = proc.stdout.rstrip("\n")
        for line in out.split("\n"):
            print(f"   {TEAL}{line}{RESET}")
        cycles = 0
        for line in proc.stderr.splitlines():
            if "halted after" in line:
                cycles = int(line.split("halted after")[1].split()[0])
        total_cycles += cycles
        status = "ok" if proc.returncode == 0 else f"exit code {proc.returncode}"
        print(f"\n   {DIM}{cycles:,} clock cycles ({cycles:,} instructions) · {elapsed * 1000:.0f} ms · {status}{RESET}\n")
        if args.pause and i + 1 < len(args.programs):
            try:
                input(f"   {DIM}press Enter for the next program{RESET}")
            except EOFError:
                pass
            print()
    print(f"{BOLD}{total_cycles:,}{RESET} instructions executed in total. "
          f"Try {BOLD}make debug PROG=fib{RESET} to step through one, or {BOLD}make viz{RESET} to watch it.\n")


if __name__ == "__main__":
    main()
