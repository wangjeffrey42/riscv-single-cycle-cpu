// cpu_top: the complete single-cycle RV32I CPU. It connects every module.
//
// Each clock cycle runs exactly one instruction, in five steps that all
// happen inside the same cycle (the wires settle left to right):
//
//   1. Fetch      imem reads the instruction at pc
//   2. Decode     control reads the opcode; regfile reads rs1 and rs2;
//                 imm_gen extracts the immediate
//   3. Execute    the ALU computes; the branch unit compares
//   4. Memory     dmem reads (loads) or prepares a write (stores)
//   5. Write back at the rising clock edge: regfile writes rd, dmem stores,
//                 and pc takes pc_next
//
// Only three things hold state: pc_reg, regfile, and dmem. Everything else
// is combinational wiring between them.
//
// Next-PC logic (where the next instruction comes from):
//   normal          pc + 4
//   jal / taken br  pc + imm                (a separate adder, pc_target)
//   jalr            (rs1 + imm) with bit 0 cleared (the ALU computes rs1 + imm)
//   halt / illegal  pc (stay put; the testbench ends the run)
//
// Ports:
//   clk, rst     clock and synchronous reset (pc = 0)
//   pc, instr    the current instruction and its address
//   halt         an ecall/ebreak is executing: the program is done
//   illegal      an unknown opcode is executing
//   wb_*, mem_*, pc_next   what this instruction will commit at the next edge
//   dbg_*        internal signals brought out so the testbench, the debugger,
//                and the visualizer can show what every part of the CPU is doing.
//                They don't change behavior.

module cpu_top
  import alu_pkg::*;
  import cpu_pkg::*;
(
  input  logic        clk,
  input  logic        rst,

  output logic [31:0] pc,
  output logic [31:0] instr,
  output logic        halt,
  output logic        illegal,

  // What this cycle commits at the next rising edge
  output logic        wb_en,       // writes register wb_rd (never x0)
  output logic [4:0]  wb_rd,
  output logic [31:0] wb_data,
  output logic        mem_we,      // stores to memory
  output logic [31:0] mem_addr,
  output logic [31:0] mem_wdata,
  output logic [2:0]  mem_funct3,
  output logic [31:0] pc_next,

  // Datapath signals, for observation only
  output logic [31:0] dbg_rd1,
  output logic [31:0] dbg_rd2,
  output logic [31:0] dbg_imm,
  output logic [31:0] dbg_alu_a,
  output logic [31:0] dbg_alu_b,
  output logic [3:0]  dbg_alu_ctrl,
  output logic [31:0] dbg_alu_result,
  output logic        dbg_alu_zero,
  output logic        dbg_branch_taken,
  output logic [31:0] dbg_mem_rdata,
  // Control signals
  output logic        dbg_reg_write,
  output logic [1:0]  dbg_alu_src_a,
  output logic        dbg_alu_src_b,
  output logic        dbg_mem_write,
  output logic [1:0]  dbg_result_src,
  output logic        dbg_branch,
  output logic        dbg_jump,
  output logic        dbg_jalr,
  // Debug read ports: pick a register or a memory word, read its value
  input  logic [4:0]  dbg_reg_sel,
  output logic [31:0] dbg_reg_val,
  input  logic [31:0] dbg_mem_addr,
  output logic [31:0] dbg_mem_val
);

  // ---------------- 1. Fetch ----------------
  pc_reg u_pc (
    .clk     (clk),
    .rst     (rst),
    .pc_next (pc_next),
    .pc      (pc)
  );

  imem u_imem (
    .addr  (pc),
    .instr (instr)
  );

  // ---------------- 2. Decode ----------------
  // Fixed fields: these bit positions are the same in every instruction format.
  logic [4:0] rs1, rs2, rd;
  logic [2:0] funct3;
  assign rd     = instr[11:7];
  assign funct3 = instr[14:12];
  assign rs1    = instr[19:15];
  assign rs2    = instr[24:20];

  logic        reg_write, alu_src_b, mem_write, branch, jump, jalr;
  src_a_e      alu_src_a;
  result_src_e result_src;
  alu_class_e  alu_op;

  control u_control (
    .opcode     (instr[6:0]),
    .reg_write  (reg_write),
    .alu_src_a  (alu_src_a),
    .alu_src_b  (alu_src_b),
    .mem_write  (mem_write),
    .result_src (result_src),
    .branch     (branch),
    .jump       (jump),
    .jalr       (jalr),
    .alu_op     (alu_op),
    .halt       (halt),
    .illegal    (illegal)
  );

  logic [31:0] rd1, rd2, result;

  regfile u_regfile (
    .clk     (clk),
    .rs1     (rs1),
    .rs2     (rs2),
    .rd1     (rd1),
    .rd2     (rd2),
    .we      (reg_write && !illegal),
    .rd      (rd),
    .wd      (result),
    .dbg_sel (dbg_reg_sel),
    .dbg_val (dbg_reg_val)
  );

  logic [31:0] imm;

  imm_gen u_imm_gen (
    .instr (instr),
    .imm   (imm)
  );

  // ---------------- 3. Execute ----------------
  logic [31:0] alu_a, alu_b, alu_result;
  logic        alu_zero;
  alu_op_e     alu_ctrl;

  always_comb begin
    case (alu_src_a)
      SRC_A_PC:   alu_a = pc;
      SRC_A_ZERO: alu_a = 32'b0;
      default:    alu_a = rd1;
    endcase
  end
  assign alu_b = alu_src_b ? imm : rd2;

  alu_control u_alu_control (
    .alu_op   (alu_op),
    .funct3   (funct3),
    .funct7_5 (instr[30]),
    .alu_ctrl (alu_ctrl)
  );

  alu u_alu (
    .a        (alu_a),
    .b        (alu_b),
    .alu_ctrl (alu_ctrl),
    .result   (alu_result),
    .zero     (alu_zero)
  );

  logic br_cond;

  branch_unit u_branch (
    .funct3 (funct3),
    .a      (rd1),
    .b      (rd2),
    .taken  (br_cond)
  );

  // ---------------- 4. Memory ----------------
  logic [31:0] mem_rdata;

  dmem u_dmem (
    .clk      (clk),
    .we       (mem_write && !illegal),
    .funct3   (funct3),
    .addr     (alu_result),
    .wd       (rd2),
    .rd       (mem_rdata),
    .dbg_addr (dbg_mem_addr),
    .dbg_data (dbg_mem_val)
  );

  // ---------------- 5. Write back + next PC ----------------
  logic [31:0] pc_plus4, pc_target;
  logic        take_branch;
  assign pc_plus4    = pc + 32'd4;
  assign pc_target   = pc + imm;
  assign take_branch = branch && br_cond;

  always_comb begin
    case (result_src)
      RES_MEM: result = mem_rdata;
      RES_PC4: result = pc_plus4;
      default: result = alu_result;
    endcase
  end

  always_comb begin
    if (halt || illegal)          pc_next = pc;
    else if (jalr)                pc_next = {alu_result[31:1], 1'b0};
    else if (jump || take_branch) pc_next = pc_target;
    else                          pc_next = pc_plus4;
  end

  // ---------------- Observation ports ----------------
  assign wb_en      = reg_write && !illegal && (rd != 5'd0);
  assign wb_rd      = rd;
  assign wb_data    = result;
  assign mem_we     = mem_write && !illegal;
  assign mem_addr   = alu_result;
  assign mem_wdata  = rd2;
  assign mem_funct3 = funct3;

  assign dbg_rd1          = rd1;
  assign dbg_rd2          = rd2;
  assign dbg_imm          = imm;
  assign dbg_alu_a        = alu_a;
  assign dbg_alu_b        = alu_b;
  assign dbg_alu_ctrl     = alu_ctrl;
  assign dbg_alu_result   = alu_result;
  assign dbg_alu_zero     = alu_zero;
  assign dbg_branch_taken = take_branch;
  assign dbg_mem_rdata    = mem_rdata;
  assign dbg_reg_write    = reg_write;
  assign dbg_alu_src_a    = alu_src_a;
  assign dbg_alu_src_b    = alu_src_b;
  assign dbg_mem_write    = mem_write;
  assign dbg_result_src   = result_src;
  assign dbg_branch       = branch;
  assign dbg_jump         = jump;
  assign dbg_jalr         = jalr;

endmodule
