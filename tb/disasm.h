// disasm.h: turns a 32-bit RV32I instruction back into readable assembly.
//
// Used by the simulator's trace output, the interactive debugger, and the
// visualizer export, so a person can read what the CPU is doing.
#pragma once

#include <cstdint>
#include <cstdio>
#include <string>

inline const char* reg_name(uint32_t r) {
  static const char* names[32] = {
    "zero", "ra", "sp", "gp", "tp", "t0", "t1", "t2",
    "s0",   "s1", "a0", "a1", "a2", "a3", "a4", "a5",
    "a6",   "a7", "s2", "s3", "s4", "s5", "s6", "s7",
    "s8",   "s9", "s10", "s11", "t3", "t4", "t5", "t6"};
  return names[r & 31];
}

// Immediate decoders (same bit shuffles as rtl/imm_gen.sv).
inline int32_t imm_i(uint32_t in) { return (int32_t)in >> 20; }
inline int32_t imm_s(uint32_t in) { return ((int32_t)in >> 25 << 5) | ((in >> 7) & 31); }
inline int32_t imm_b(uint32_t in) {
  return ((int32_t)in >> 31 << 12) | (((in >> 7) & 1) << 11) | (((in >> 25) & 0x3F) << 5) |
         (((in >> 8) & 0xF) << 1);
}
inline int32_t imm_j(uint32_t in) {
  return ((int32_t)in >> 31 << 20) | (in & 0xFF000) | (((in >> 20) & 1) << 11) |
         (((in >> 21) & 0x3FF) << 1);
}

// pc is needed to print branch and jump targets as absolute addresses.
inline std::string disasm(uint32_t in, uint32_t pc) {
  uint32_t op = in & 0x7F, rd = (in >> 7) & 31, f3 = (in >> 12) & 7;
  uint32_t rs1 = (in >> 15) & 31, rs2 = (in >> 20) & 31, b30 = (in >> 30) & 1;
  const char *d = reg_name(rd), *s1 = reg_name(rs1), *s2 = reg_name(rs2);
  char buf[80];

  switch (op) {
    case 0x33: {
      static const char* n[8] = {"add", "sll", "slt", "sltu", "xor", "srl", "or", "and"};
      const char* m = n[f3];
      if (f3 == 0 && b30) m = "sub";
      if (f3 == 5 && b30) m = "sra";
      snprintf(buf, sizeof buf, "%s %s, %s, %s", m, d, s1, s2);
      break;
    }
    case 0x13: {
      static const char* n[8] = {"addi", "slli", "slti", "sltiu", "xori", "srli", "ori", "andi"};
      if (in == 0x00000013) return "nop";
      if (f3 == 1 || f3 == 5)
        snprintf(buf, sizeof buf, "%s %s, %s, %u", (f3 == 5 && b30) ? "srai" : n[f3], d, s1, rs2);
      else
        snprintf(buf, sizeof buf, "%s %s, %s, %d", n[f3], d, s1, imm_i(in));
      break;
    }
    case 0x03: {
      static const char* n[8] = {"lb", "lh", "lw", "l?", "lbu", "lhu", "l?", "l?"};
      snprintf(buf, sizeof buf, "%s %s, %d(%s)", n[f3], d, imm_i(in), s1);
      break;
    }
    case 0x23: {
      static const char* n[4] = {"sb", "sh", "sw", "s?"};
      snprintf(buf, sizeof buf, "%s %s, %d(%s)", n[f3 & 3], s2, imm_s(in), s1);
      break;
    }
    case 0x63: {
      static const char* n[8] = {"beq", "bne", "b?", "b?", "blt", "bge", "bltu", "bgeu"};
      snprintf(buf, sizeof buf, "%s %s, %s, 0x%x", n[f3], s1, s2, pc + imm_b(in));
      break;
    }
    case 0x6F:
      snprintf(buf, sizeof buf, "jal %s, 0x%x", d, pc + imm_j(in));
      break;
    case 0x67:
      snprintf(buf, sizeof buf, "jalr %s, %d(%s)", d, imm_i(in), s1);
      break;
    case 0x37:
      snprintf(buf, sizeof buf, "lui %s, 0x%x", d, in >> 12);
      break;
    case 0x17:
      snprintf(buf, sizeof buf, "auipc %s, 0x%x", d, in >> 12);
      break;
    case 0x0F:
      return "fence";
    case 0x73:
      return (in >> 20) == 1 ? "ebreak" : "ecall";
    default:
      snprintf(buf, sizeof buf, "illegal 0x%08x", in);
  }
  return buf;
}
