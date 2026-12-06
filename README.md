# riscv-single-cycle-cpu

[![CI](https://github.com/wangjeffrey42/riscv-single-cycle-cpu/actions/workflows/ci.yml/badge.svg)](https://github.com/wangjeffrey42/riscv-single-cycle-cpu/actions/workflows/ci.yml)

A 32-bit RISC-V processor designed from scratch in SystemVerilog. It runs all 37 RV32I instructions, one instruction per clock cycle, and runs real programs: it prints text, sorts lists, finds primes, and multiplies in software. Every instruction it executes is checked against an independent reference model.

![The visualizer showing the CPU in the middle of a bubble sort](docs/images/visualizer.png)

*The interactive visualizer (`make viz`). The CPU is executing `sw t0, 4(s0)` during a bubble sort. Highlighted wires and parts are in use this cycle, and every value was recorded from the hardware simulation.*

## Try it in one minute

You need Verilator 5 and Python 3.

```bash
brew install verilator          # macOS   (Linux/WSL: sudo apt-get install verilator)
git clone https://github.com/wangjeffrey42/riscv-single-cycle-cpu.git
cd riscv-single-cycle-cpu

make viz          # build the interactive visualizer and open it in your browser
make demo         # run every showcase program on the CPU, in the terminal
make test         # lint + unit tests + every program checked against the reference model
```

| Command | What it does |
| --- | --- |
| `make viz` | Runs each demo on the CPU, records every signal of every cycle, and opens a web page where you can step through it: the circuit, the code, the output, and a plain-English sentence for each instruction |
| `make demo` | Runs all six showcase programs on the hardware and prints their output (`--pause` in `tools/demo.py` waits between programs, for a live demo) |
| `make sim PROG=fib` | Runs one program from `programs/` (add `REGS=1` to print the registers at the end) |
| `make debug PROG=fib` | An interactive debugger on the real hardware: `s` step, `d` show every datapath signal, `r` registers, `m` memory, `b` breakpoint, `c` continue |
| `make wave PROG=fib` | Opens the whole CPU's waveform in Surfer or GTKWave |
| `make test` | Everything below under [Verification](#verification), in about 20 seconds |
| `make run` | The interactive ALU calculator from milestone 1 |

## The demo programs

All in [`programs/`](programs/), written in RISC-V assembly with comments on every line.

| Program | What it shows | Cycles |
| --- | --- | ---: |
| [`hello.s`](programs/hello.s) | Loops over a string and prints it through a memory-mapped console | 227 |
| [`sum.s`](programs/sum.s) | The simplest loop: 1 + 2 + ... + 10 | 291 |
| [`fib.s`](programs/fib.s) | Fibonacci numbers, printed and saved to an array in memory | 3,158 |
| [`sort.s`](programs/sort.s) | Bubble sort on a list in memory, with function calls and a stack | 3,498 |
| [`primes.s`](programs/primes.s) | Sieve of Eratosthenes: every prime below 100 | 5,121 |
| [`factorial.s`](programs/factorial.s) | 1! to 12!, using a shift-and-add multiply because RV32I has no multiply instruction | 4,172 |

Printing works by storing a byte to address `0x10000000`. The CPU has no screen; the simulator watches that address. Printing numbers is done by [`programs/lib/print.inc`](programs/lib/print.inc), which finds decimal digits by repeated subtraction, since RV32I has no divide instruction either.

## How it works

A single-cycle CPU does all five steps of an instruction within one clock tick. The wires settle from left to right during the cycle; at the rising clock edge the register file, data memory, and program counter all update at once.

```mermaid
flowchart LR
    F["<b>1. Fetch</b><br/>PC + Instruction Memory"]
    D["<b>2. Decode</b><br/>Control + Registers<br/>+ Immediate Gen"]
    E["<b>3. Execute</b><br/>ALU + Branch compare"]
    M["<b>4. Memory</b><br/>Data Memory"]
    W["<b>5. Write back</b><br/>save the result"]

    F --> D --> E --> M --> W
    W -. "result goes into a register" .-> D
    E -. "next PC: PC + 4, a branch target, or a jump" .-> F
```

| Step | What happens | Modules |
| --- | --- | --- |
| **1. Fetch** | Read the instruction at the address in the PC | [`pc_reg`](rtl/pc_reg.sv), [`imem`](rtl/imem.sv) |
| **2. Decode** | Work out what the instruction is, read its two source registers, pull out its constant | [`control`](rtl/control.sv), [`regfile`](rtl/regfile.sv), [`imm_gen`](rtl/imm_gen.sv) |
| **3. Execute** | Do the math, compute an address, or compare two values for a branch | [`alu`](rtl/alu.sv), [`alu_control`](rtl/alu_control.sv), [`branch_unit`](rtl/branch_unit.sv) |
| **4. Memory** | Loads read data memory; stores write it (other instructions skip this) | [`dmem`](rtl/dmem.sv) |
| **5. Write back** | Save the result into the destination register; move the PC to the next instruction | [`regfile`](rtl/regfile.sv), [`pc_reg`](rtl/pc_reg.sv) |

[`cpu_top.sv`](rtl/cpu_top.sv) wires them together. Only three modules hold state (`pc_reg`, `regfile`, `dmem`); everything else is combinational logic between them. Every module is a short, commented file you can read on its own.

**Example:** `add x3, x1, x2` with `x1 = 5`, `x2 = 7`. The PC points at the instruction; the control unit sees an R-type add; the register file reads 5 and 7; the ALU computes 12; memory is skipped; at the clock edge 12 goes into `x3` and the PC moves to the next instruction. This exact program is the first test in [`tb/cpu_top_tb.cpp`](tb/cpu_top_tb.cpp).

### Module hierarchy

```mermaid
flowchart TD
    TOP["<b>cpu_top</b><br/>connects all modules"]

    TOP --> STATE["<b>Storage</b><br/>holds values between cycles"]
    TOP --> COMPUTE["<b>Compute</b><br/>does the work"]
    TOP --> CONTROL["<b>Control</b><br/>tells everything what to do"]

    STATE --> pc_reg["pc_reg<br/>current instruction address"]
    STATE --> regfile["regfile<br/>32 registers"]
    STATE --> imem["imem<br/>program instructions"]
    STATE --> dmem["dmem<br/>program data"]

    COMPUTE --> alu["alu<br/>math and logic"]
    COMPUTE --> imm_gen["imm_gen<br/>constants from the instruction"]
    COMPUTE --> branch_unit["branch_unit<br/>branch or not?"]

    CONTROL --> control["control<br/>reads the opcode"]
    CONTROL --> alu_control["alu_control<br/>picks the ALU operation"]
```

### Design decisions

- **Separate instruction and data memories** (a Harvard design), each 64 KiB, so fetch and a load can happen in the same cycle. Both start with the same program image, so a program can read constants and strings stored after its code.
- **A branch comparator separate from the ALU.** Branches compare in `branch_unit` while the target is computed by its own adder, which keeps every branch type to one line of logic.
- **`ecall` / `ebreak` halt the CPU.** The PC stops advancing and the testbench ends the run; register `a0` is the exit code, so test programs report pass (0) or the number of the failing check.
- **Debug ports.** `cpu_top` brings its internal signals out as `dbg_*` ports, and the register file and data memory each have an extra read-only port. The debugger and visualizer read the real hardware through them without changing its behavior.
- **A small assembler instead of GCC.** [`tools/rvasm.py`](tools/rvasm.py) supports all RV32I instructions, the common pseudo-instructions (`li`, `la`, `call`, `ret`, `beqz`, ...), labels, data directives, and macros. It keeps setup to one `brew install` and lets CI finish in under a minute.

## Verification

`make test` runs four layers of checks:

1. **Lint.** Every module passes `verilator --lint-only -Wall` with zero warnings.
2. **Unit tests**, one C++ testbench per module in [`tb/`](tb/): about 40,000 checks, including exhaustive tests of the control and ALU-control tables and randomized tests against C++ models.

   ```
   ALU_CONTROL: 48/48      ALU: 10030/10030     BRANCH: 10288/10288   CONTROL: 238/238
   CPU_TOP: 13/13          DMEM: 5022/5022      IMEM: 8/8             IMM_GEN: 9022/9022
   PC_REG: 28/28           REGFILE: 5036/5036
   ```
3. **Instruction tests** in [`tests/`](tests/): self-checking programs covering every instruction and its edge cases (overflow, sign extension, shift amounts above 31, x0 writes, misaligned `jalr` targets, little-endian byte order). Coverage is enforced: the run fails unless all 37 instructions were executed.
4. **Lockstep comparison against a reference model.** [`tools/rvsim.py`](tools/rvsim.py) is an independent, software-only RV32I simulator. Every test, every demo, and 40 random programs (generated by [`tools/randgen.py`](tools/randgen.py)) run on both, and the hardware's record of every instruction (address, instruction, register written, memory written) must match the model's line for line. About 32,000 instructions are compared on each run.

To check that the tests can actually catch bugs, I planted realistic bugs in copies of the design (shift-right-arithmetic acting as logical, `lb` not sign-extending, `jalr` not clearing bit 0, `addi` treating a negative immediate as subtract). Each one made the test suite fail.

CI runs all of this on every push and attaches the built visualizer to the run.

## Repository layout

```
rtl/        the hardware: 10 SystemVerilog modules + 2 packages
tb/         C++ testbenches (one per module), the program runner/debugger, a disassembler
programs/   demo programs in RISC-V assembly, and lib/print.inc
tests/      self-checking instruction tests
tools/      assembler, reference simulator, random program generator, test runner, visualizer builder
viz/        the visualizer page (tools/mkviz.py fills in the recorded data)
docs/       demo notes, presentation script, images
```

## Tech stack

| Technology | What it's for | Why |
| --- | --- | --- |
| **SystemVerilog** | Describing the CPU hardware | Industry-standard hardware language; cleaner than plain Verilog (`logic`, `always_ff`, `always_comb`, enums, packages) |
| **Verilator** | Simulating the design | Free, fast, used in industry and open-source RISC-V projects; compiles the design into a C++ class |
| **C++ testbenches** | Driving the clock, checking outputs, recording signals | Verilator's native interface |
| **Python** | Assembler, reference model, test runner, visualizer builder | Quick to write and read; no extra dependencies |
| **Make + GitHub Actions** | One-command builds and CI | `make test` locally is exactly what CI runs |
| **HTML/SVG/JS** | The visualizer | One self-contained page, no libraries, works offline |
| **Surfer / GTKWave** | Waveform viewing | Free waveform viewers for debugging signal timing |

## Roadmap

1. ~~Setup and design~~ (milestone 1)
2. ~~Core modules: ALU, register file, immediate generator, program counter~~ (milestone 1)
3. ~~Control: main control unit and ALU control~~
4. ~~Full datapath: memories and `cpu_top`; first programs running end to end~~
5. ~~Full ISA: loads, stores, branches, and jumps; all 37 RV32I instructions~~
6. ~~Verification: instruction tests and lockstep comparison against a reference model~~
7. ~~Real programs~~, assembled with the project's own assembler

**Possible next steps:** a 5-stage pipeline with forwarding and hazard detection (the visualizer would show instructions overlapping); the M extension (hardware multiply and divide); running the official `riscv-tests` suite and C programs compiled with the RISC-V GNU toolchain; synthesizing for an FPGA.

## License

[MIT](LICENSE.md)
