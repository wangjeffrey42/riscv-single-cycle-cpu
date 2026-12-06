// control_tb.cpp: tests rtl/control.sv.
//
// 1. For each of the 11 opcodes RV32I uses, checks every control signal
//    against a table written straight from the RISC-V spec.
// 2. Every other 7-bit opcode (117 of them) must raise `illegal` and must not
//    write a register or memory.
//
// Writes build/control.vcd.

#include <cstdio>

#include "Vcontrol.h"
#include "verilated.h"
#include "verilated_vcd_c.h"

static VerilatedContext* ctx;
static Vcontrol* dut;
static VerilatedVcdC* wave;
static int passed = 0, total = 0;

// Encodings from rtl/cpu_pkg.sv.
enum { A_RS1 = 0, A_PC = 1, A_ZERO = 2 };
enum { R_ALU = 0, R_MEM = 1, R_PC4 = 2 };
enum { OP_ADD = 0, OP_REG = 1, OP_IMM = 2 };

struct Expect {
  const char* name;
  uint8_t opcode;
  int reg_write, alu_src_a, alu_src_b, mem_write, result_src, branch, jump, jalr, alu_op, halt;
};

static const Expect TABLE[] = {
  //  name      opcode  rw  srcA    srcB mw  result  br  j  jr  aluop   halt
  {"R-type", 0x33,     1, A_RS1,  0,   0,  R_ALU,  0,  0, 0,  OP_REG, 0},
  {"I-type", 0x13,     1, A_RS1,  1,   0,  R_ALU,  0,  0, 0,  OP_IMM, 0},
  {"load",   0x03,     1, A_RS1,  1,   0,  R_MEM,  0,  0, 0,  OP_ADD, 0},
  {"store",  0x23,     0, A_RS1,  1,   1,  R_ALU,  0,  0, 0,  OP_ADD, 0},
  {"branch", 0x63,     0, A_RS1,  0,   0,  R_ALU,  1,  0, 0,  OP_ADD, 0},
  {"jal",    0x6F,     1, A_RS1,  0,   0,  R_PC4,  0,  1, 0,  OP_ADD, 0},
  {"jalr",   0x67,     1, A_RS1,  1,   0,  R_PC4,  0,  0, 1,  OP_ADD, 0},
  {"lui",    0x37,     1, A_ZERO, 1,   0,  R_ALU,  0,  0, 0,  OP_ADD, 0},
  {"auipc",  0x17,     1, A_PC,   1,   0,  R_ALU,  0,  0, 0,  OP_ADD, 0},
  {"fence",  0x0F,     0, A_RS1,  0,   0,  R_ALU,  0,  0, 0,  OP_ADD, 0},
  {"system", 0x73,     0, A_RS1,  0,   0,  R_ALU,  0,  0, 0,  OP_ADD, 1},
};

static void check(bool ok, const char* what, const char* signal, int expected, int actual) {
  total++;
  if (ok) passed++;
  else printf("FAIL %s: %s expected=%d actual=%d\n", what, signal, expected, actual);
}

#define CHECK(sig, exp) check(dut->sig == (exp), e.name, #sig, (exp), dut->sig)

int main(int argc, char** argv) {
  ctx = new VerilatedContext;
  ctx->commandArgs(argc, argv);
  ctx->traceEverOn(true);
  dut = new Vcontrol{ctx};
  wave = new VerilatedVcdC;
  dut->trace(wave, 99);
  wave->open("build/control.vcd");

  bool known[128] = {false};
  for (const Expect& e : TABLE) {
    known[e.opcode] = true;
    dut->opcode = e.opcode;
    dut->eval();
    wave->dump(ctx->time());
    ctx->timeInc(1);
    CHECK(reg_write, e.reg_write);
    CHECK(alu_src_a, e.alu_src_a);
    CHECK(alu_src_b, e.alu_src_b);
    CHECK(mem_write, e.mem_write);
    CHECK(result_src, e.result_src);
    CHECK(branch, e.branch);
    CHECK(jump, e.jump);
    CHECK(jalr, e.jalr);
    CHECK(alu_op, e.alu_op);
    CHECK(halt, e.halt);
    CHECK(illegal, 0);
  }

  for (int op = 0; op < 128; op++) {
    if (known[op]) continue;
    dut->opcode = op;
    dut->eval();
    total++;
    if (dut->illegal && !dut->reg_write && !dut->mem_write) passed++;
    else printf("FAIL opcode 0x%02x: expected illegal with no writes\n", op);
  }

  wave->close();
  dut->final();
  printf("CONTROL: %d/%d passed\n", passed, total);
  return passed == total ? 0 : 1;
}
