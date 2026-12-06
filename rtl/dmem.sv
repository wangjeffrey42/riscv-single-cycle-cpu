// dmem: data memory. Loads read from it; stores write to it.
//
// It starts with the same program image as instruction memory (+prog=<file>),
// so constants and strings the assembler placed after the code are readable.
//
// RISC-V memory is byte-addressed, but this memory is stored as 32-bit words.
// Smaller accesses pick the right part of a word:
//
//   funct3  load   store   size
//   000     lb     sb      byte      (lb sign-extends, lbu zero-extends)
//   001     lh     sh      halfword  (lh sign-extends, lhu zero-extends)
//   010     lw     sw      word
//   100     lbu
//   101     lhu
//
// Byte order is little-endian, as RISC-V requires: the byte at address 0 is
// bits [7:0] of word 0, address 1 is bits [15:8], and so on.
//
// Reads are combinational (the loaded value is ready in the same cycle).
// Writes happen on the rising clock edge, like the register file.
//
// Addresses at or above 64 KiB are outside this memory: loads return 0 and
// stores are ignored. cpu_top uses one such address (CONSOLE_ADDR) as a
// character output port, which the testbench watches.
//
// Accesses are assumed to be aligned (lw at a multiple of 4, lh at a multiple
// of 2). A misaligned word access uses the word it falls in.
//
// Ports:
//   clk       the clock; stores happen on its rising edge
//   we        write enable (a store instruction)
//   funct3    access size and signedness (table above)
//   addr      byte address (computed by the ALU: rs1 + imm)
//   wd        value to store (from rs2)
//   rd        value loaded, already extended to 32 bits
//   dbg_addr  a second, read-only port for the debugger (does not affect the CPU)
//   dbg_data  the word at dbg_addr

module dmem #(
  parameter int WORDS = 16384  // 64 KiB
) (
  input  logic        clk,
  input  logic        we,
  input  logic [2:0]  funct3,
  input  logic [31:0] addr,
  input  logic [31:0] wd,
  output logic [31:0] rd,
  /* verilator lint_off UNUSEDSIGNAL */
  input  logic [31:0] dbg_addr,  // only the word-index bits are used
  /* verilator lint_on UNUSEDSIGNAL */
  output logic [31:0] dbg_data
);

  localparam int AW = $clog2(WORDS);

  logic [31:0] mem [WORDS];

  initial begin
    string file;
    for (int i = 0; i < WORDS; i++) mem[i] = 32'b0;
    if ($value$plusargs("prog=%s", file)) $readmemh(file, mem);
  end

  logic          in_range;  // address falls inside this memory
  logic [AW-1:0] index;     // which word
  logic [31:0]   word;      // the whole word the access falls in
  assign in_range = (addr[31:AW+2] == '0);
  assign index    = addr[AW+1:2];
  assign word     = in_range ? mem[index] : 32'b0;

  // ---- Load: pick the byte or halfword, then extend it to 32 bits ----
  logic [7:0]  byte_val;
  logic [15:0] half_val;
  always_comb begin
    case (addr[1:0])
      2'd0: byte_val = word[7:0];
      2'd1: byte_val = word[15:8];
      2'd2: byte_val = word[23:16];
      default: byte_val = word[31:24];
    endcase
    half_val = addr[1] ? word[31:16] : word[15:0];

    case (funct3)
      3'b000:  rd = {{24{byte_val[7]}}, byte_val};   // lb
      3'b001:  rd = {{16{half_val[15]}}, half_val};  // lh
      3'b100:  rd = {24'b0, byte_val};               // lbu
      3'b101:  rd = {16'b0, half_val};               // lhu
      default: rd = word;                            // lw
    endcase
  end

  // ---- Store: build a mask of which bits of the word change ----
  // sb at address 6 changes only byte 2 of word 1: mask = 0x00FF0000, and the
  // byte is shifted into that position. Bits outside the mask keep their value.
  logic [4:0]  shift;  // bit position of the access inside the word
  logic [31:0] mask;
  logic [31:0] wd_shifted;
  always_comb begin
    case (funct3[1:0])
      2'b00: begin  // sb
        shift = {addr[1:0], 3'b000};             // 0, 8, 16, or 24
        mask  = 32'h0000_00FF << shift;
      end
      2'b01: begin  // sh
        shift = {addr[1], 4'b0000};              // 0 or 16
        mask  = 32'h0000_FFFF << shift;
      end
      default: begin  // sw
        shift = 5'd0;
        mask  = 32'hFFFF_FFFF;
      end
    endcase
    wd_shifted = wd << shift;
  end

  always_ff @(posedge clk) begin
    if (we && in_range) mem[index] <= (mem[index] & ~mask) | (wd_shifted & mask);
  end

  // Debug read port: lets the debugger show memory without disturbing the CPU.
  assign dbg_data = mem[dbg_addr[AW+1:2]];

endmodule
