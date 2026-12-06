// alu_control: picks the exact ALU operation for the current instruction.
//
// The main control unit only knows the opcode, which says "this is an R-type
// arithmetic instruction" but not which one. The rest is in two more fields:
//   funct3 (instr[14:12])  which operation family: add/sub, shift, compare, ...
//   funct7 (instr[31:25])  bit 5 of it (instr[30]) tells add from sub and
//                          srl from sra
//
//   funct3  R-type (OP_REG)      I-type (OP_IMM)
//   000     add / sub            addi        (there is no subi)
//   001     sll                  slli
//   010     slt                  slti
//   011     sltu                 sltiu
//   100     xor                  xori
//   101     srl / sra            srli / srai
//   110     or                   ori
//   111     and                  andi
//
// Why addi ignores instr[30]: in addi, instr[31:20] is the immediate, so
// instr[30] is just a bit of the constant (e.g. addi x1, x0, -1 has it set).
// Only shifts reuse it as the "arithmetic" flag, because a shift amount only
// needs 5 bits and the upper immediate bits are free.
//
// Ports:
//   alu_op    class from the control unit (always-add, R-type, or I-type)
//   funct3    instr[14:12]
//   funct7_5  instr[30]
//   alu_ctrl  the operation for the ALU

module alu_control
  import alu_pkg::*;
  import cpu_pkg::*;
(
  input  alu_class_e  alu_op,
  input  logic [2:0]  funct3,
  input  logic        funct7_5,
  output alu_op_e     alu_ctrl
);

  always_comb begin
    if (alu_op == ALUOP_ADD) begin
      alu_ctrl = ALU_ADD;  // address math, lui, auipc
    end else begin
      case (funct3)
        3'b000:  alu_ctrl = (alu_op == ALUOP_REG && funct7_5) ? ALU_SUB : ALU_ADD;
        3'b001:  alu_ctrl = ALU_SLL;
        3'b010:  alu_ctrl = ALU_SLT;
        3'b011:  alu_ctrl = ALU_SLTU;
        3'b100:  alu_ctrl = ALU_XOR;
        3'b101:  alu_ctrl = funct7_5 ? ALU_SRA : ALU_SRL;
        3'b110:  alu_ctrl = ALU_OR;
        default: alu_ctrl = ALU_AND;  // 3'b111
      endcase
    end
  end

endmodule
