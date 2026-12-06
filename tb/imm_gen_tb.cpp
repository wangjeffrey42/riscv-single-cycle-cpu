// imm_gen_tb.cpp: tests rtl/imm_gen.sv with real RISC-V instruction encodings.
//
// 1. Hand-checked instructions of all five formats (I, S, B, U, J), with
//    encodings from the GNU assembler.
// 2. The largest and smallest immediate of each format.
// 3. 1,000 random instructions of each format, checked against the C++
//    decoders in disasm.h.
//
// Writes build/imm_gen.vcd.

#include <cstdio>
#include <cstdlib>
#include <random>

#include "Vimm_gen.h"
#include "disasm.h"
#include "verilated.h"
#include "verilated_vcd_c.h"

// Created in main(), not as a global object: globals in different files are
// constructed in no fixed order, and Verilator needs its own globals first.
static VerilatedContext* ctx;
static Vimm_gen* dut;
static VerilatedVcdC* wave;
static int passed = 0, total = 0;

static void check(uint32_t instr, uint32_t expected, const char* what) {
  dut->instr = instr;
  dut->eval();
  wave->dump(ctx->time());
  ctx->timeInc(1);
  total++;
  if (dut->imm == expected) {
    passed++;
  } else {
    printf("FAIL %s: instr=0x%08x expected=0x%08x actual=0x%08x\n", what, instr, expected, dut->imm);
  }
}

// Reference model: which format each opcode uses, then decode it.
static uint32_t imm_model(uint32_t in) {
  switch (in & 0x7F) {
    case 0x13: case 0x03: case 0x67: return imm_i(in);
    case 0x23: return imm_s(in);
    case 0x63: return imm_b(in);
    case 0x37: case 0x17: return in & 0xFFFFF000;
    case 0x6F: return imm_j(in);
    default: return 0;
  }
}

int main(int argc, char** argv) {
  ctx = new VerilatedContext;
  ctx->commandArgs(argc, argv);
  ctx->traceEverOn(true);
  dut = new Vimm_gen{ctx};
  wave = new VerilatedVcdC;
  dut->trace(wave, 99);
  wave->open("build/imm_gen.vcd");

  // 1. Real instructions.
  check(0x00500093, 0x00000005, "I: addi x1, x0, 5");
  check(0xFFB00093, 0xFFFFFFFB, "I: addi x1, x0, -5");
  check(0x00000013, 0x00000000, "I: nop");
  check(0x00812283, 0x00000008, "I: lw x5, 8(x2)");
  check(0xFFC50067, 0xFFFFFFFC, "I: jalr x0, -4(x10)");
  check(0x00112423, 0x00000008, "S: sw x1, 8(x2)");
  check(0xFE112E23, 0xFFFFFFFC, "S: sw x1, -4(x2)");
  check(0x00208463, 0x00000008, "B: beq x1, x2, +8");
  check(0xFC000CE3, 0xFFFFFFD8, "B: beq x0, x0, -40");
  check(0x123452B7, 0x12345000, "U: lui t0, 0x12345");
  check(0xFFFFF517, 0xFFFFF000, "U: auipc a0, 0xFFFFF");
  check(0x008000EF, 0x00000008, "J: jal ra, +8");
  check(0xFD5FF0EF, 0xFFFFFFD4, "J: jal ra, -44");
  check(0x002081B3, 0x00000000, "R: add has no immediate");

  // 2. Range limits of each format.
  check(0x7FF00093, 0x000007FF, "I: max 2047");
  check(0x80000093, 0xFFFFF800, "I: min -2048");
  check(0x7E000FA3, 0x000007FF, "S: max 2047");
  check(0x80000023, 0xFFFFF800, "S: min -2048");
  check(0x7E000FE3, 0x00000FFE, "B: max 4094");
  check(0x80000063, 0xFFFFF000, "B: min -4096");
  check(0x7FFFF06F, 0x000FFFFE, "J: max 1048574");
  check(0x8000006F, 0xFFF00000, "J: min -1048576");

  // 3. Random instructions of every format.
  static const uint32_t OPCODES[] = {0x13, 0x03, 0x67, 0x23, 0x63, 0x37, 0x17, 0x6F, 0x33};
  unsigned seed = 1;
  if (const char* s = getenv("SEED")) seed = strtoul(s, nullptr, 0);
  std::mt19937 rng(seed);
  for (uint32_t op : OPCODES) {
    for (int i = 0; i < 1000; i++) {
      uint32_t instr = (rng() & ~0x7Fu) | op;
      check(instr, imm_model(instr), "random");
    }
  }

  wave->close();
  dut->final();
  printf("IMM_GEN: %d/%d passed (seed %u)\n", passed, total, seed);
  return passed == total ? 0 : 1;
}
