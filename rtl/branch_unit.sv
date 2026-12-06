// branch_unit: decides whether a conditional branch is taken.
//
// It compares the two source registers the way funct3 says. It runs on every
// instruction, but its answer only matters when the control unit says the
// instruction is a branch (cpu_top ANDs `taken` with `branch`).
//
// A separate comparator (instead of reusing the ALU's zero flag) lets the ALU
// stay free and keeps every branch type to one line.
//
//   funct3  instruction  taken when
//   000     beq          a == b
//   001     bne          a != b
//   100     blt          a <  b  (signed)
//   101     bge          a >= b  (signed)
//   110     bltu         a <  b  (unsigned)
//   111     bgeu         a >= b  (unsigned)
//
// Ports:
//   funct3  instr[14:12]
//   a, b    values of rs1 and rs2
//   taken   1 = the branch condition is true

module branch_unit (
  input  logic [2:0]  funct3,
  input  logic [31:0] a,
  input  logic [31:0] b,
  output logic        taken
);

  always_comb begin
    case (funct3)
      3'b000:  taken = (a == b);
      3'b001:  taken = (a != b);
      3'b100:  taken = ($signed(a) <  $signed(b));
      3'b101:  taken = ($signed(a) >= $signed(b));
      3'b110:  taken = (a <  b);
      3'b111:  taken = (a >= b);
      default: taken = 1'b0;  // 010 and 011 are not valid branches
    endcase
  end

endmodule
