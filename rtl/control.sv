// control: the main control unit. It looks at the opcode and sets the
// "switches" that steer data through the rest of the CPU.
//
// The datapath is the same hardware for every instruction. What changes is
// which mux inputs are picked and which parts are allowed to write. For
// example, `add` and `lw` both use the ALU to add two numbers, but `add` adds
// two registers and writes the sum to rd, while `lw` adds a register and an
// immediate (an address) and writes the value loaded from memory to rd.
//
// Purely combinational: the outputs depend only on the opcode.
//
// Outputs:
//   reg_write   1 = write a result into register rd at the end of the cycle
//   alu_src_a   first ALU input: rs1, the PC (auipc), or zero (lui)
//   alu_src_b   second ALU input: 0 = rs2, 1 = the immediate
//   mem_write   1 = store to data memory at the end of the cycle
//   result_src  what to write into rd: ALU result, loaded value, or pc + 4
//   branch      1 = conditional branch; the branch unit decides if it's taken
//   jump        1 = jal: always jump to pc + imm
//   jalr        1 = jalr: always jump to rs1 + imm (computed by the ALU)
//   alu_op      class of ALU operation; alu_control picks the exact one
//   halt        1 = ecall/ebreak: stop the CPU (the testbench ends the run)
//   illegal     1 = opcode this CPU doesn't know

module control
  import cpu_pkg::*;
(
  input  logic [6:0]  opcode,
  output logic        reg_write,
  output src_a_e      alu_src_a,
  output logic        alu_src_b,
  output logic        mem_write,
  output result_src_e result_src,
  output logic        branch,
  output logic        jump,
  output logic        jalr,
  output alu_class_e  alu_op,
  output logic        halt,
  output logic        illegal
);

  always_comb begin
    // Defaults: do nothing. Every case below only lists what it turns on.
    // Setting everything first also guarantees no latches.
    reg_write  = 1'b0;
    alu_src_a  = SRC_A_RS1;
    alu_src_b  = 1'b0;
    mem_write  = 1'b0;
    result_src = RES_ALU;
    branch     = 1'b0;
    jump       = 1'b0;
    jalr       = 1'b0;
    alu_op     = ALUOP_ADD;
    halt       = 1'b0;
    illegal    = 1'b0;

    case (opcode)
      OP_REG: begin                 // add x3, x1, x2: rd = rs1 op rs2
        reg_write = 1'b1;
        alu_op    = ALUOP_REG;
      end
      OP_IMM: begin                 // addi x1, x1, 5: rd = rs1 op imm
        reg_write = 1'b1;
        alu_src_b = 1'b1;
        alu_op    = ALUOP_IMM;
      end
      OP_LOAD: begin                // lw x5, 8(x2): rd = mem[rs1 + imm]
        reg_write  = 1'b1;
        alu_src_b  = 1'b1;
        result_src = RES_MEM;
      end
      OP_STORE: begin               // sw x5, 8(x2): mem[rs1 + imm] = rs2
        alu_src_b = 1'b1;
        mem_write = 1'b1;
      end
      OP_BRANCH: begin              // beq x1, x2, label: if equal, pc = pc + imm
        branch = 1'b1;
      end
      OP_JAL: begin                 // jal ra, func: rd = pc + 4, pc = pc + imm
        reg_write  = 1'b1;
        jump       = 1'b1;
        result_src = RES_PC4;
      end
      OP_JALR: begin                // jalr x0, 0(ra): rd = pc + 4, pc = rs1 + imm
        reg_write  = 1'b1;
        jalr       = 1'b1;
        alu_src_b  = 1'b1;
        result_src = RES_PC4;
      end
      OP_LUI: begin                 // lui x1, 0x12345: rd = 0 + (imm << 12)
        reg_write = 1'b1;
        alu_src_a = SRC_A_ZERO;
        alu_src_b = 1'b1;
      end
      OP_AUIPC: begin               // auipc x1, 0x1: rd = pc + (imm << 12)
        reg_write = 1'b1;
        alu_src_a = SRC_A_PC;
        alu_src_b = 1'b1;
      end
      OP_FENCE: begin               // memory ordering; nothing to do with one in-order core
      end
      OP_SYSTEM: begin              // ecall / ebreak: end of program
        halt = 1'b1;
      end
      default: begin
        illegal = 1'b1;
      end
    endcase
  end

endmodule
