// branch_unit_tb.cpp: tests rtl/branch_unit.sv.
//
// 1. Edge cases where signed and unsigned comparisons disagree.
// 2. 10,000 random comparisons of every branch type against a C++ model.
//
// Writes build/branch_unit.vcd.

#include <cstdio>
#include <cstdlib>
#include <random>

#include "Vbranch_unit.h"
#include "verilated.h"
#include "verilated_vcd_c.h"

static VerilatedContext* ctx;
static Vbranch_unit* dut;
static VerilatedVcdC* wave;
static int passed = 0, total = 0;

static const char* NAMES[8] = {"beq", "bne", "(010)", "(011)", "blt", "bge", "bltu", "bgeu"};

static int model(int f3, uint32_t a, uint32_t b) {
  switch (f3) {
    case 0: return a == b;
    case 1: return a != b;
    case 4: return (int32_t)a < (int32_t)b;
    case 5: return (int32_t)a >= (int32_t)b;
    case 6: return a < b;
    case 7: return a >= b;
    default: return 0;  // not a valid branch
  }
}

static void check(int f3, uint32_t a, uint32_t b) {
  dut->funct3 = f3;
  dut->a = a;
  dut->b = b;
  dut->eval();
  wave->dump(ctx->time());
  ctx->timeInc(1);
  int expected = model(f3, a, b);
  total++;
  if (dut->taken == expected) passed++;
  else printf("FAIL %s a=0x%08x b=0x%08x: expected %d actual %d\n", NAMES[f3], a, b, expected, dut->taken);
}

int main(int argc, char** argv) {
  ctx = new VerilatedContext;
  ctx->commandArgs(argc, argv);
  ctx->traceEverOn(true);
  dut = new Vbranch_unit{ctx};
  wave = new VerilatedVcdC;
  dut->trace(wave, 99);
  wave->open("build/branch_unit.vcd");

  // 1. Edge cases, for every funct3 (including the two invalid ones).
  static const uint32_t EDGE[] = {0, 1, 0xFFFFFFFF, 0x7FFFFFFF, 0x80000000, 5};
  for (int f3 = 0; f3 < 8; f3++)
    for (uint32_t a : EDGE)
      for (uint32_t b : EDGE) check(f3, a, b);

  // 2. Random. Half the time a == b, so beq/bge/bgeu get exercised on equality.
  unsigned seed = 1;
  if (const char* s = getenv("SEED")) seed = strtoul(s, nullptr, 0);
  std::mt19937 rng(seed);
  for (int i = 0; i < 10000; i++) {
    int f3 = rng() % 8;
    uint32_t a = rng();
    uint32_t b = (rng() % 2) ? a : rng();
    check(f3, a, b);
  }

  wave->close();
  dut->final();
  printf("BRANCH:  %d/%d passed (seed %u)\n", passed, total, seed);
  return passed == total ? 0 : 1;
}
