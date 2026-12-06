// imem_tb.cpp: tests rtl/imem.sv.
//
// Writes a small hex file, starts the simulation with +prog=<that file> (the
// same way real programs are loaded), and checks every word reads back at
// the right byte address, and that unwritten memory reads as 0.
//
// Writes build/imem.vcd.

#include <cstdio>

#include "Vimem.h"
#include "verilated.h"
#include "verilated_vcd_c.h"

static VerilatedContext* ctx;
static Vimem* dut;
static VerilatedVcdC* wave;
static int passed = 0, total = 0;

static void check(uint32_t addr, uint32_t expected, const char* what) {
  dut->addr = addr;
  dut->eval();
  wave->dump(ctx->time());
  ctx->timeInc(1);
  total++;
  if (dut->instr == expected) passed++;
  else printf("FAIL %s: addr=0x%08x expected=0x%08x actual=0x%08x\n", what, addr, expected, dut->instr);
}

int main(int, char**) {
  static const uint32_t WORDS[] = {0x00500093, 0x00700113, 0x002081B3, 0x00000073, 0xDEADBEEF};
  const char* path = "build/imem_test.hex";
  FILE* f = fopen(path, "w");
  if (!f) { perror(path); return 1; }
  for (uint32_t w : WORDS) fprintf(f, "%08x\n", w);
  fclose(f);

  ctx = new VerilatedContext;
  const char* args[] = {"sim", "+prog=build/imem_test.hex"};
  ctx->commandArgs(2, args);
  ctx->traceEverOn(true);
  dut = new Vimem{ctx};
  wave = new VerilatedVcdC;
  dut->trace(wave, 99);
  wave->open("build/imem.vcd");

  for (uint32_t i = 0; i < 5; i++) check(4 * i, WORDS[i], "word i at address 4*i");
  check(0x102, 0x00000000, "unwritten memory is 0 (and low address bits are ignored)");
  check(0x0000000A, WORDS[2], "address 10 is inside word 2");
  check(0x00010004, WORDS[1], "addresses past 64 KiB wrap around");

  wave->close();
  dut->final();
  printf("IMEM:    %d/%d passed\n", passed, total);
  return passed == total ? 0 : 1;
}
