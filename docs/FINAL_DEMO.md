# Final Demo

**Video:** [final demo recording](PASTE-VIDEO-LINK-HERE)
**Release:** [v1.0.0](PASTE-RELEASE-LINK-HERE)

A complete single-cycle RV32I CPU: all 37 instructions, running six demo programs, verified instruction by instruction against a reference model, with an interactive visualizer.

## Before you present

```bash
make clean && make test     # ~20 s; should end with "All tests passed."
make viz                    # opens build/viz/index.html; leave the tab open
```

- Open the visualizer on **Hello**. Zoom the browser so the circuit fills the screen width.
- Have a terminal open in the repo, font size large enough to read from the back of the room.
- Have the GitHub page open in another tab, scrolled to the green CI badge.
- If the projector is low-resolution, the page also works at 1280 px wide; the program moves below the circuit under 1000 px.

## Script (about 6 minutes)

**1. What it is (30 s).** "This is a processor I designed from scratch. It runs RISC-V, a real instruction set that's used in microcontrollers and research chips. It's written in SystemVerilog, a hardware description language, so this is a circuit, not a program. I simulate it with Verilator, which turns the circuit into C++ that I can clock one cycle at a time."

**2. It runs real programs (45 s).** In the terminal: `make demo`. "Six programs, all running on the hardware. Hello world, a loop, Fibonacci, bubble sort, primes, factorials. The CPU has no multiply or divide instruction, so the factorial program multiplies in software with shifts and adds, and printing a number finds its digits by repeated subtraction."

**3. Inside one instruction (2 min).** Switch to the visualizer, still on Hello.
- Press → a few times. "Every clock cycle runs one instruction. Here's the line of code, here's what it does in plain English, and here's the circuit. Highlighted parts are in use this cycle; faded parts are idle."
- Step to the `lbu` (load byte): "Load: the ALU computes an address, data memory reads the letter H, and it's written to a register." Point at the data memory block lighting up.
- Step to `beqz`: "Branch: the comparator checks if we hit the end of the string. No, so we continue."
- Step to `sb`: "Store to the console address. That's how it prints: H appears in the console."
- Click the speed button to 50/s, press play, and let the message print.

**4. A bigger program (1 min).** Click **Bubble sort**, set the speed to 500/s, press play. "Every swap is two store instructions. Watch the highlighted path into data memory each time it swaps." Let it finish and point at the sorted output.

**5. How I know it's correct (1 min).** Terminal: `make test` (or show the last run). "Four layers. Lint with all warnings. A unit test for every module, about 40,000 checks. Self-checking tests for all 37 instructions. And the strongest one: I wrote a separate reference simulator in Python, straight from the spec, and every program, including 40 random ones, runs on both. Their records of every instruction must match exactly: about 32,000 instructions per run. I also planted bugs on purpose, like a broken sign extension, to prove the tests catch them. This runs on GitHub on every push." Point at the green CI badge.

**6. Wrap up (30 s).** "Next steps would be pipelining, so five instructions are in flight at once (the visualizer would show them overlapping), and hardware multiply and divide."

## Likely questions

- **Why single-cycle?** It's the clearest design: one instruction, one cycle, nothing overlapping. The cost is speed: the clock has to be slow enough for the longest instruction (a load) to finish.
- **What is the clock speed?** It's a simulation, so there's no physical clock. On an FPGA a single-cycle design like this would typically run at tens of MHz; pipelining is how real CPUs go faster.
- **Why your own assembler instead of GCC?** It keeps setup to one `brew install` and lets CI finish in under a minute. The assembler's output was checked against GNU assembler encodings.
- **How do the values in the visualizer get there?** `make viz` runs each program on the Verilator model with `--json`, which records every datapath signal every cycle through debug ports on `cpu_top`. The page only displays the recording.
- **What happens on an illegal instruction?** The control unit raises `illegal`, the CPU blocks all writes and stops, and the simulator reports the address.

## If something goes wrong

- Visualizer won't open: open `build/viz/index.html` directly in a browser. It's a single file with no server needed.
- A slide-free fallback: `make debug PROG=hello`, then `s` to step and `d` to show the datapath signals for the current instruction.
