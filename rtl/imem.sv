// imem: instruction memory. Holds the program; the CPU only reads it.
//
// The program is loaded at the start of simulation from a hex file named on
// the command line with +prog=<file> (one 32-bit word per line, the format the
// assembler in tools/rvasm.py writes). In real hardware this would be a ROM or
// flash chip.
//
// Memory is byte-addressed (address 4 is the second word), but every
// instruction is one 4-byte word, so the word index is addr / 4 = addr[15:2]
// for a 64 KiB memory. Higher address bits are ignored, so addresses wrap.
//
// Reads are combinational: put an address in, the instruction comes out in
// the same cycle. That is what lets a single-cycle CPU fetch and execute in
// one tick.
//
// Ports:
//   addr   byte address of the instruction (the PC)
//   instr  the instruction stored there

module imem #(
  parameter int WORDS = 16384  // 16384 words * 4 bytes = 64 KiB
) (
  /* verilator lint_off UNUSEDSIGNAL */
  input  logic [31:0] addr,   // bits [1:0] and the bits above the memory size are unused
  /* verilator lint_on UNUSEDSIGNAL */
  output logic [31:0] instr
);

  localparam int AW = $clog2(WORDS);  // word-index bits (14 for 64 KiB)

  logic [31:0] mem [WORDS];

  initial begin
    string file;
    for (int i = 0; i < WORDS; i++) mem[i] = 32'b0;
    if ($value$plusargs("prog=%s", file)) $readmemh(file, mem);
  end

  assign instr = mem[addr[AW+1:2]];

endmodule
