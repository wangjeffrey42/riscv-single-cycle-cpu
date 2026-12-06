// cpu_top_tb.cpp: a first end-to-end test of the whole CPU, with a program
// written in raw machine code (no assembler involved).
//
// This is the README's example, `add x3, x1, x2` with x1 = 5 and x2 = 7,
// followed by a store, a load, a branch, and ecall. After each clock cycle
// the test checks the PC and the register that should have changed, reading
// the registers through the hardware's debug port.
//
// The much larger program tests (tools/run_tests.py) run through
// tb/cpu_top_sim.cpp; this test just proves the pieces are wired together.
//
// Writes build/cpu_top.vcd.

#include <cstdio>

#include "Vcpu_top.h"
#include "verilated.h"
#include "verilated_vcd_c.h"

static VerilatedContext* ctx;
static Vcpu_top* dut;
static VerilatedVcdC* wave;
static int passed = 0, total = 0;

static void tick() {
  dut->clk = 0;
  dut->eval();
  wave->dump(ctx->time());
  ctx->timeInc(5);
  dut->clk = 1;
  dut->eval();
  wave->dump(ctx->time());
  ctx->timeInc(5);
}

static uint32_t reg(int r) {
  dut->dbg_reg_sel = r;
  dut->eval();
  return dut->dbg_reg_val;
}

static void expect(bool ok, const char* what) {
  total++;
  if (ok) passed++;
  else printf("FAIL %s (pc=0x%08x)\n", what, dut->pc);
}

int main(int, char**) {
  //  addr  machine code   assembly
  static const uint32_t PROGRAM[] = {
    0x00500093,  // 0x00  addi x1, x0, 5      x1 = 5
    0x00700113,  // 0x04  addi x2, x0, 7      x2 = 7
    0x002081B3,  // 0x08  add  x3, x1, x2     x3 = 12
    0x10302023,  // 0x0C  sw   x3, 256(x0)    mem[256] = 12
    0x10002203,  // 0x10  lw   x4, 256(x0)    x4 = 12
    0x00418463,  // 0x14  beq  x3, x4, +8     taken: skip the next instruction
    0x06300293,  // 0x18  addi x5, x0, 99     (skipped)
    0x00000073,  // 0x1C  ecall               stop
  };
  const char* path = "build/cpu_top_test.hex";
  FILE* f = fopen(path, "w");
  if (!f) { perror(path); return 1; }
  for (uint32_t w : PROGRAM) fprintf(f, "%08x\n", w);
  fclose(f);

  ctx = new VerilatedContext;
  const char* args[] = {"sim", "+prog=build/cpu_top_test.hex"};
  ctx->commandArgs(2, args);
  ctx->traceEverOn(true);
  dut = new Vcpu_top{ctx};
  wave = new VerilatedVcdC;
  dut->trace(wave, 99);
  wave->open("build/cpu_top.vcd");

  dut->rst = 1;
  tick();
  dut->rst = 0;
  expect(dut->pc == 0x00, "reset sets pc = 0");

  tick();
  expect(reg(1) == 5 && dut->pc == 0x04, "addi x1, x0, 5");
  tick();
  expect(reg(2) == 7 && dut->pc == 0x08, "addi x2, x0, 7");
  dut->eval();
  expect(dut->dbg_alu_result == 12, "ALU computes 5 + 7 during the add cycle");
  tick();
  expect(reg(3) == 12 && dut->pc == 0x0C, "add x3, x1, x2");
  dut->eval();
  expect(dut->mem_we && dut->mem_addr == 256 && dut->mem_wdata == 12, "sw drives the memory write port");
  tick();
  dut->dbg_mem_addr = 256;
  dut->eval();
  expect(dut->dbg_mem_val == 12 && dut->pc == 0x10, "sw x3, 256(x0)");
  tick();
  expect(reg(4) == 12 && dut->pc == 0x14, "lw x4, 256(x0)");
  tick();
  expect(dut->pc == 0x1C, "beq taken: pc jumps over the next instruction");
  expect(reg(5) == 0, "skipped instruction didn't run");
  dut->eval();
  expect(dut->halt, "ecall raises halt");
  tick();
  expect(dut->pc == 0x1C, "pc stays on ecall while halted");
  expect(reg(0) == 0, "x0 is still 0");

  wave->close();
  dut->final();
  printf("CPU_TOP: %d/%d passed\n", passed, total);
  return passed == total ? 0 : 1;
}
