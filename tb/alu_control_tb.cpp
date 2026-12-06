// alu_control_tb.cpp: tests rtl/alu_control.sv on every possible input.
//
// There are only 3 ALU classes x 8 funct3 values x 2 funct7 bits = 48 inputs,
// so the test tries all of them against the table in the RISC-V spec.
//
// Writes build/alu_control.vcd.

#include <cstdio>

#include "Valu_control.h"
#include "alu_model.h"
#include "verilated.h"
#include "verilated_vcd_c.h"

static VerilatedContext* ctx;
static Valu_control* dut;
static VerilatedVcdC* wave;
static int passed = 0, total = 0;

enum { CLASS_ADD = 0, CLASS_REG = 1, CLASS_IMM = 2 };  // rtl/cpu_pkg.sv

// The spec's table, written out the obvious way.
static int model(int cls, int funct3, int funct7_5) {
  if (cls == CLASS_ADD) return ALU_ADD;
  switch (funct3) {
    case 0: return (cls == CLASS_REG && funct7_5) ? ALU_SUB : ALU_ADD;  // no "subi"
    case 1: return ALU_SLL;
    case 2: return ALU_SLT;
    case 3: return ALU_SLTU;
    case 4: return ALU_XOR;
    case 5: return funct7_5 ? ALU_SRA : ALU_SRL;
    case 6: return ALU_OR;
    default: return ALU_AND;
  }
}

int main(int argc, char** argv) {
  ctx = new VerilatedContext;
  ctx->commandArgs(argc, argv);
  ctx->traceEverOn(true);
  dut = new Valu_control{ctx};
  wave = new VerilatedVcdC;
  dut->trace(wave, 99);
  wave->open("build/alu_control.vcd");

  static const char* CLASS[3] = {"add", "R-type", "I-type"};
  for (int cls = 0; cls < 3; cls++) {
    for (int f3 = 0; f3 < 8; f3++) {
      for (int f7 = 0; f7 < 2; f7++) {
        dut->alu_op = cls;
        dut->funct3 = f3;
        dut->funct7_5 = f7;
        dut->eval();
        wave->dump(ctx->time());
        ctx->timeInc(1);
        int expected = model(cls, f3, f7);
        total++;
        if (dut->alu_ctrl == expected) passed++;
        else
          printf("FAIL %s funct3=%d funct7_5=%d: expected %s actual %s\n", CLASS[cls], f3, f7,
                 alu_op_name(expected), alu_op_name(dut->alu_ctrl));
      }
    }
  }

  wave->close();
  dut->final();
  printf("ALU_CONTROL: %d/%d passed\n", passed, total);
  return passed == total ? 0 : 1;
}
