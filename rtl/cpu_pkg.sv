// cpu_pkg: names shared by the control unit, the datapath, and the testbenches.
//
// Two kinds of names live here:
//   1. RISC-V opcodes (instr[6:0]). These numbers come from the RISC-V spec.
//   2. Our own control-signal encodings (which input a mux should pick, what
//      kind of ALU operation an instruction needs). These are our choice.

package cpu_pkg;

  // Not every module uses every name in this package; that's expected.
  /* verilator lint_off UNUSEDPARAM */

  // ---- RISC-V opcodes (RV32I spec, table "RV32I Base Instruction Set") ----
  localparam logic [6:0] OP_LUI    = 7'b0110111;  // lui
  localparam logic [6:0] OP_AUIPC  = 7'b0010111;  // auipc
  localparam logic [6:0] OP_JAL    = 7'b1101111;  // jal
  localparam logic [6:0] OP_JALR   = 7'b1100111;  // jalr
  localparam logic [6:0] OP_BRANCH = 7'b1100011;  // beq, bne, blt, bge, bltu, bgeu
  localparam logic [6:0] OP_LOAD   = 7'b0000011;  // lb, lh, lw, lbu, lhu
  localparam logic [6:0] OP_STORE  = 7'b0100011;  // sb, sh, sw
  localparam logic [6:0] OP_IMM    = 7'b0010011;  // addi, slti, ..., srai
  localparam logic [6:0] OP_REG    = 7'b0110011;  // add, sub, ..., and
  localparam logic [6:0] OP_FENCE  = 7'b0001111;  // fence (a no-op on this CPU)
  localparam logic [6:0] OP_SYSTEM = 7'b1110011;  // ecall, ebreak (halt the CPU)

  // ---- Our control-signal encodings ----

  // First ALU input: a register, the PC (auipc), or zero (lui: 0 + imm).
  typedef enum logic [1:0] {
    SRC_A_RS1  = 2'd0,
    SRC_A_PC   = 2'd1,
    SRC_A_ZERO = 2'd2
  } src_a_e;

  // What gets written back into register rd.
  typedef enum logic [1:0] {
    RES_ALU = 2'd0,  // the ALU result (arithmetic, lui, auipc)
    RES_MEM = 2'd1,  // the value loaded from data memory
    RES_PC4 = 2'd2   // pc + 4, the return address (jal, jalr)
  } result_src_e;

  // What kind of ALU operation the instruction needs. The ALU control unit
  // turns this plus funct3/funct7 into an exact operation (alu_pkg::alu_op_e).
  typedef enum logic [1:0] {
    ALUOP_ADD = 2'd0,  // always add: address math for loads/stores/jalr, lui, auipc
    ALUOP_REG = 2'd1,  // R-type: funct3 and funct7 pick the operation
    ALUOP_IMM = 2'd2   // I-type arithmetic: funct3 picks the operation
  } alu_class_e;

  // Address of the console: a store byte here prints a character.
  // It sits outside data memory, so data memory ignores it.
  localparam logic [31:0] CONSOLE_ADDR = 32'h1000_0000;

  /* verilator lint_on UNUSEDPARAM */

endpackage
