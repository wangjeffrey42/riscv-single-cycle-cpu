// imm_gen: the Immediate Generator. It pulls the constant ("immediate")
// out of an instruction and sign-extends it to 32 bits.
//
// In `addi x1, x0, -5`, the -5 is stored inside the 32-bit instruction itself,
// in only 12 bits. The ALU needs a full 32-bit value, so we copy the top bit
// (the sign bit) of those 12 bits into the upper 20 bits. This is sign
// extension: 12-bit -5 is 0xFFB, and as 32 bits it becomes 0xFFFFFFFB.
//
// RISC-V has 5 immediate formats. Each keeps the bits in different places so
// that rs1, rs2, and rd are ALWAYS in the same spot in every instruction (that
// keeps the register file wiring simple). The price is that the immediate
// bits get scattered, and this module puts them back in order.
//
//   31        25 24  20 19  15 14 12 11        7 6      0
//   [   imm[11:0]      ][ rs1 ][ f3 ][   rd     ][ opcode ]   I  addi, lw, jalr
//   [ imm[11:5] ][ rs2 ][ rs1 ][ f3 ][ imm[4:0] ][ opcode ]   S  sw
//   [imm[12|10:5]][rs2 ][ rs1 ][ f3 ][imm[4:1|11]][opcode ]   B  beq
//   [            imm[31:12]          ][   rd     ][ opcode ]   U  lui, auipc
//   [    imm[20|10:1|11|19:12]       ][   rd     ][ opcode ]   J  jal
//
// B and J immediates are always even (instructions are 2-byte aligned at
// minimum), so bit 0 is not stored and is filled with 0.
//
// The sign bit is always instr[31], in every format.
//
// Ports:
//   instr  the 32-bit instruction
//   imm    the sign-extended 32-bit immediate (0 for R-type and others)

module imm_gen
  import cpu_pkg::*;
(
  input  logic [31:0] instr,
  output logic [31:0] imm
);

  always_comb begin
    case (instr[6:0])
      // I-type. {20{instr[31]}} repeats the sign bit 20 times.
      OP_IMM, OP_LOAD, OP_JALR:
        imm = {{20{instr[31]}}, instr[31:20]};

      // S-type: the immediate is split around rs2 so rd's bit positions hold imm[4:0].
      OP_STORE:
        imm = {{20{instr[31]}}, instr[31:25], instr[11:7]};

      // B-type: like S, but shuffled, and counts in 2-byte steps (bit 0 = 0).
      OP_BRANCH:
        imm = {{19{instr[31]}}, instr[31], instr[7], instr[30:25], instr[11:8], 1'b0};

      // U-type: the top 20 bits, low 12 bits are zero.
      OP_LUI, OP_AUIPC:
        imm = {instr[31:12], 12'b0};

      // J-type: 21-bit signed offset, bit 0 = 0.
      OP_JAL:
        imm = {{11{instr[31]}}, instr[31], instr[19:12], instr[20], instr[30:21], 1'b0};

      default:
        imm = 32'b0;
    endcase
  end

endmodule
