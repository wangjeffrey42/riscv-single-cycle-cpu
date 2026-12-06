// dmem_tb.cpp: tests rtl/dmem.sv against a plain C++ byte array.
//
// 1. Store a word, read it back as bytes and halfwords (little-endian).
// 2. Sign extension: lb/lh vs lbu/lhu.
// 3. Byte and halfword stores change only their own bytes.
// 4. Addresses outside memory: loads return 0, stores are ignored.
// 5. 5,000 random stores and loads of every size, compared with the model.
//
// Writes build/dmem.vcd.

#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <random>

#include "Vdmem.h"
#include "verilated.h"
#include "verilated_vcd_c.h"

static VerilatedContext* ctx;
static Vdmem* dut;
static VerilatedVcdC* wave;
static int passed = 0, total = 0;

static const uint32_t MEM_BYTES = 64 * 1024;
static uint8_t model[MEM_BYTES];

enum { LB = 0, LH = 1, LW = 2, LBU = 4, LHU = 5 };
enum { SB = 0, SH = 1, SW = 2 };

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

static void store(uint32_t addr, uint32_t value, int f3) {
  dut->we = 1;
  dut->addr = addr;
  dut->wd = value;
  dut->funct3 = f3;
  tick();
  dut->we = 0;
  int size = f3 == SB ? 1 : f3 == SH ? 2 : 4;
  if (addr < MEM_BYTES)
    for (int i = 0; i < size; i++) model[addr + i] = (value >> (8 * i)) & 0xFF;
}

static uint32_t model_load(uint32_t addr, int f3) {
  if (addr >= MEM_BYTES) return 0;
  uint32_t b = model[addr];
  uint32_t h = model[addr] | (model[addr + 1] << 8);
  uint32_t w = h | (model[addr + 2] << 16) | ((uint32_t)model[addr + 3] << 24);
  switch (f3) {
    case LB: return (uint32_t)(int32_t)(int8_t)b;
    case LH: return (uint32_t)(int32_t)(int16_t)h;
    case LBU: return b;
    case LHU: return h;
    default: return w;
  }
}

static void check_load(uint32_t addr, int f3, const char* what) {
  dut->addr = addr;
  dut->funct3 = f3;
  dut->eval();
  uint32_t expected = model_load(addr, f3);
  total++;
  if (dut->rd == expected) passed++;
  else printf("FAIL %s: addr=0x%08x funct3=%d expected=0x%08x actual=0x%08x\n", what, addr, f3, expected, dut->rd);
}

int main(int argc, char** argv) {
  ctx = new VerilatedContext;
  ctx->commandArgs(argc, argv);
  ctx->traceEverOn(true);
  dut = new Vdmem{ctx};
  wave = new VerilatedVcdC;
  dut->trace(wave, 99);
  wave->open("build/dmem.vcd");
  memset(model, 0, sizeof model);

  // 1. Little-endian: 0x12345678 at address 0x100 is bytes 78 56 34 12.
  store(0x100, 0x12345678, SW);
  check_load(0x100, LW, "lw");
  for (int i = 0; i < 4; i++) check_load(0x100 + i, LBU, "lbu each byte");
  check_load(0x100, LHU, "lhu low half");
  check_load(0x102, LHU, "lhu high half");

  // 2. Sign extension.
  store(0x200, 0x80FF7F01, SW);
  for (int i = 0; i < 4; i++) {
    check_load(0x200 + i, LB, "lb sign-extends");
    check_load(0x200 + i, LBU, "lbu zero-extends");
  }
  check_load(0x200, LH, "lh positive");
  check_load(0x202, LH, "lh negative");
  check_load(0x202, LHU, "lhu");

  // 3. Partial stores leave the other bytes alone.
  store(0x300, 0xFFFFFFFF, SW);
  store(0x301, 0x000000AA, SB);
  check_load(0x300, LW, "sb changes one byte");
  store(0x302, 0x12345678, SH);
  check_load(0x300, LW, "sh changes two bytes");

  // 4. Outside memory.
  store(0x10000000, 0xDEADBEEF, SW);
  check_load(0x10000000, LW, "load outside memory is 0");
  check_load(0x00000000, LW, "store outside memory didn't wrap to 0");

  // 5. Random.
  unsigned seed = 1;
  if (const char* s = getenv("SEED")) seed = strtoul(s, nullptr, 0);
  std::mt19937 rng(seed);
  static const int SIZES[3] = {1, 2, 4};
  static const int LOADS[5] = {LB, LH, LW, LBU, LHU};
  for (int i = 0; i < 5000; i++) {
    // One rng() call per line so the same seed gives the same test everywhere.
    int s = rng() % 3;
    uint32_t addr = (rng() % 1024) & ~(SIZES[s] - 1);  // a small area so loads hit stores
    uint32_t value = rng();
    store(addr, value, s);
    int l = LOADS[rng() % 5];
    int lsize = (l == LB || l == LBU) ? 1 : (l == LH || l == LHU) ? 2 : 4;
    uint32_t laddr = (rng() % 1024) & ~(lsize - 1);
    check_load(laddr, l, "random");
  }

  wave->close();
  dut->final();
  printf("DMEM:    %d/%d passed (seed %u)\n", passed, total, seed);
  return passed == total ? 0 : 1;
}
