// cpu_top_sim.cpp: runs a RISC-V program on the real CPU hardware (rtl/cpu_top.sv).
//
// This is the program runner behind `make sim`, `make debug`, `make viz`, and the
// program tests. The program is loaded by the hardware's memories from the hex
// file given with +prog=<file>.
//
//   sim +prog=fib.hex                      run, print the program's output
//   sim +prog=fib.hex --trace out.log      also write a commit log (one line per
//                                          instruction, same format as tools/rvsim.py)
//   sim +prog=fib.hex --json out.json      also write every datapath signal of
//                                          every cycle, for the visualizer
//   sim +prog=fib.hex --vcd out.vcd        also write a waveform
//   sim +prog=fib.hex -i                   interactive debugger (step, regs, mem, ...)
//   sim +prog=fib.hex --map fib.hex.map.json   show source lines (debugger)
//   options: --max-cycles N, --regs (print registers at the end), -q (no banner)
//
// The program ends when it runs ecall or ebreak. The exit code is register a0,
// so a test program sets a0 = 0 on success. Writing a byte to 0x10000000 prints it.

#include <cinttypes>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <fstream>
#include <iostream>
#include <map>
#include <set>
#include <sstream>
#include <string>
#include <vector>

#include "Vcpu_top.h"
#include "disasm.h"
#include "verilated.h"
#include "verilated_vcd_c.h"

static const uint32_t CONSOLE_ADDR = 0x10000000;  // must match rtl/cpu_pkg.sv

static VerilatedContext* ctx;
static Vcpu_top* dut;
static VerilatedVcdC* wave = nullptr;
static uint64_t cycle = 0;
static std::string console_out;

// ------------------------------------------------------------------ helpers

static uint32_t read_reg(int r) {
  dut->dbg_reg_sel = r;
  dut->eval();
  return dut->dbg_reg_val;
}

static uint32_t read_mem(uint32_t addr) {
  dut->dbg_mem_addr = addr;
  dut->eval();
  return dut->dbg_mem_val;
}

static void half_tick(int clk) {
  dut->clk = clk;
  dut->eval();
  if (wave) wave->dump(ctx->time());
  ctx->timeInc(5);
}

static void reset() {
  dut->rst = 1;
  half_tick(0);
  half_tick(1);
  dut->rst = 0;
  half_tick(0);
  cycle = 0;
  console_out.clear();
}

// The commit log line for the instruction currently on the wires. Must match
// commit_line() in tools/rvsim.py so the two can be compared.
static std::string commit_line() {
  char buf[96];
  int n = snprintf(buf, sizeof buf, "%08x %08x", dut->pc, dut->instr);
  if (dut->wb_en) n += snprintf(buf + n, sizeof buf - n, " x%d=%08x", dut->wb_rd, dut->wb_data);
  if (dut->mem_we) {
    int size = (dut->mem_funct3 & 3) == 0 ? 1 : (dut->mem_funct3 & 3) == 1 ? 2 : 4;
    uint32_t data = size == 4 ? dut->mem_wdata : dut->mem_wdata & ((1u << (8 * size)) - 1);
    snprintf(buf + n, sizeof buf - n, " M[%08x]=%0*x", dut->mem_addr, 2 * size, data);
  }
  return buf;
}

// ------------------------------------------------------------------ source map

// Minimal reader for the assembler's .map.json: we only need "lines".
struct SrcLine { int line; std::string src; bool cont; };
static std::map<uint32_t, SrcLine> src_map;
static std::map<std::string, uint32_t> labels;

static std::string json_unescape(const std::string& s) {
  std::string out;
  for (size_t i = 0; i < s.size(); i++) {
    if (s[i] == '\\' && i + 1 < s.size()) {
      char c = s[++i];
      if (c == 'n') out += '\n';
      else if (c == 't') out += '\t';
      else if (c == 'u' && i + 4 < s.size()) { out += (char)strtol(s.substr(i + 1, 4).c_str(), nullptr, 16); i += 4; }
      else out += c;
    } else {
      out += s[i];
    }
  }
  return out;
}

static void load_map(const char* path) {
  std::ifstream f(path);
  if (!f) { fprintf(stderr, "warning: can't open map %s\n", path); return; }
  std::stringstream ss;
  ss << f.rdbuf();
  std::string j = ss.str();
  // entries look like: "12": {"line": 5, "src": "addi a0, a0, 1", "cont": false}
  size_t p = j.find("\"lines\"");
  while (p != std::string::npos) {
    p = j.find("\"line\": ", p);
    if (p == std::string::npos) break;
    size_t key_end = j.rfind("\":", p);
    size_t key_start = j.rfind('"', key_end - 1);
    uint32_t addr = strtoul(j.substr(key_start + 1, key_end - key_start - 1).c_str(), nullptr, 10);
    int line = atoi(j.c_str() + p + 8);
    size_t s = j.find("\"src\": \"", p) + 8;
    size_t e = s;
    while (j[e] != '"' || j[e - 1] == '\\') e++;
    bool cont = j.compare(j.find("\"cont\": ", e) + 8, 4, "true") == 0;
    src_map[addr] = {line, json_unescape(j.substr(s, e - s)), cont};
    p = e;
  }
  size_t lp = j.find("\"labels\"");
  if (lp != std::string::npos) {
    size_t end = j.find('}', lp);
    size_t q = j.find('"', lp + 8);
    while (q != std::string::npos && q < end) {
      size_t q2 = j.find('"', q + 1);
      std::string name = j.substr(q + 1, q2 - q - 1);
      labels[name] = strtoul(j.c_str() + j.find(':', q2) + 1, nullptr, 10);
      q = j.find('"', j.find_first_of(",}", q2));
    }
  }
}

static std::string label_at(uint32_t addr) {
  for (auto& kv : labels)
    if (kv.second == addr) return kv.first;
  return "";
}

// ------------------------------------------------------------------ JSON trace

static FILE* json = nullptr;
static bool json_first = true;
static const uint64_t JSON_MAX_CYCLES = 20000;

static void json_cycle() {
  if (!json || cycle >= JSON_MAX_CYCLES) return;
  std::string a = disasm(dut->instr, dut->pc);
  fprintf(json,
          "%s\n{\"c\":%" PRIu64 ",\"pc\":%u,\"ins\":%u,\"asm\":\"%s\","
          "\"rd1\":%u,\"rd2\":%u,\"imm\":%u,\"a\":%u,\"b\":%u,\"op\":%u,\"res\":%u,\"zero\":%u,"
          "\"take\":%u,\"mrd\":%u,\"mwe\":%u,\"maddr\":%u,\"mwd\":%u,\"mf3\":%u,"
          "\"wbe\":%u,\"rd\":%u,\"wbd\":%u,\"pcn\":%u,"
          "\"rw\":%u,\"asa\":%u,\"asb\":%u,\"mw\":%u,\"rs\":%u,\"br\":%u,\"j\":%u,\"jr\":%u,"
          "\"halt\":%u}",
          json_first ? "" : ",", cycle, dut->pc, dut->instr, a.c_str(),
          dut->dbg_rd1, dut->dbg_rd2, dut->dbg_imm, dut->dbg_alu_a, dut->dbg_alu_b,
          dut->dbg_alu_ctrl, dut->dbg_alu_result, dut->dbg_alu_zero, dut->dbg_branch_taken,
          dut->dbg_mem_rdata, dut->mem_we, dut->mem_addr, dut->mem_wdata, dut->mem_funct3,
          dut->wb_en, dut->wb_rd, dut->wb_data, dut->pc_next, dut->dbg_reg_write,
          dut->dbg_alu_src_a, dut->dbg_alu_src_b, dut->dbg_mem_write, dut->dbg_result_src,
          dut->dbg_branch, dut->dbg_jump, dut->dbg_jalr, dut->halt);
  json_first = false;
}

// ------------------------------------------------------------------ stepping

static FILE* trace = nullptr;

// Run one instruction: record what's on the wires, then clock it in.
// Returns false if the CPU halted or hit an illegal instruction (no edge is taken).
static bool step() {
  dut->eval();
  json_cycle();
  if (trace) fprintf(trace, "%s\n", commit_line().c_str());
  if (dut->illegal) return false;
  if (dut->halt) return false;
  if (dut->mem_we && dut->mem_addr == CONSOLE_ADDR) {
    char c = (char)(dut->mem_wdata & 0xFF);
    console_out += c;
    putchar(c);
    fflush(stdout);
  }
  half_tick(1);
  half_tick(0);
  cycle++;
  return true;
}

static void print_regs() {
  for (int r = 0; r < 32; r++) {
    printf("  x%-2d %-4s 0x%08x %11d%s", r, reg_name(r), read_reg(r), (int32_t)read_reg(r),
           (r % 2) ? "\n" : "   ");
  }
}

// ------------------------------------------------------------------ debugger

static const char* ALU_NAMES[16] = {"add", "sub", "and", "or", "xor", "sll", "srl", "sra",
                                    "slt", "sltu", "?", "?", "?", "?", "?", "?"};

static void show_current() {
  dut->eval();
  std::string lbl = label_at(dut->pc);
  if (!lbl.empty()) printf("\033[36m%s:\033[0m\n", lbl.c_str());
  printf("\033[1m[%6" PRIu64 "] pc=0x%08x  %08x  %-28s\033[0m", cycle, dut->pc, dut->instr,
         disasm(dut->instr, dut->pc).c_str());
  auto it = src_map.find(dut->pc);
  if (it != src_map.end()) printf(" \033[2m; line %d: %s\033[0m", it->second.line, it->second.src.c_str());
  printf("\n");
}

static void show_effect() {
  // Describe what the instruction on the wires will commit.
  std::string out;
  char buf[128];
  if (dut->wb_en) {
    snprintf(buf, sizeof buf, "%s <- 0x%08x (%d)", reg_name(dut->wb_rd), dut->wb_data, (int32_t)dut->wb_data);
    out += buf;
  }
  if (dut->mem_we) {
    snprintf(buf, sizeof buf, "%smem[0x%08x] <- 0x%08x", out.empty() ? "" : ", ", dut->mem_addr, dut->mem_wdata);
    out += buf;
  }
  if (dut->dbg_branch) out += dut->dbg_branch_taken ? (out.empty() ? "branch taken" : ", branch taken")
                                                     : (out.empty() ? "branch not taken" : ", branch not taken");
  if (dut->pc_next != dut->pc + 4 && !dut->halt) {
    snprintf(buf, sizeof buf, "%spc -> 0x%08x", out.empty() ? "" : ", ", dut->pc_next);
    out += buf;
  }
  if (!out.empty()) printf("         \033[32m%s\033[0m\n", out.c_str());
}

static void show_datapath() {
  dut->eval();
  static const char* SRC_A[4] = {"rs1", "pc", "zero", "?"};
  static const char* RES[4] = {"alu", "mem", "pc+4", "?"};
  uint32_t in = dut->instr;
  printf("  fetch    pc=0x%08x  instr=0x%08x\n", dut->pc, in);
  printf("  decode   opcode=0x%02x rd=%s rs1=%s rs2=%s funct3=%u  imm=0x%08x (%d)\n", in & 0x7F,
         reg_name((in >> 7) & 31), reg_name((in >> 15) & 31), reg_name((in >> 20) & 31), (in >> 12) & 7,
         dut->dbg_imm, (int32_t)dut->dbg_imm);
  printf("  control  reg_write=%u alu_src_a=%s alu_src_b=%s mem_write=%u result=%s branch=%u jump=%u jalr=%u\n",
         dut->dbg_reg_write, SRC_A[dut->dbg_alu_src_a & 3], dut->dbg_alu_src_b ? "imm" : "rs2",
         dut->dbg_mem_write, RES[dut->dbg_result_src & 3], dut->dbg_branch, dut->dbg_jump, dut->dbg_jalr);
  printf("  regs     rs1=0x%08x  rs2=0x%08x\n", dut->dbg_rd1, dut->dbg_rd2);
  printf("  execute  ALU %s(0x%08x, 0x%08x) = 0x%08x  zero=%u  branch_taken=%u\n",
         ALU_NAMES[dut->dbg_alu_ctrl & 15], dut->dbg_alu_a, dut->dbg_alu_b, dut->dbg_alu_result,
         dut->dbg_alu_zero, dut->dbg_branch_taken);
  printf("  memory   addr=0x%08x  read=0x%08x  write=%u data=0x%08x\n", dut->mem_addr, dut->dbg_mem_rdata,
         dut->mem_we, dut->mem_wdata);
  char wb[48] = "(none)";
  if (dut->wb_en) snprintf(wb, sizeof wb, "%s <- 0x%08x", reg_name(dut->wb_rd), dut->wb_data);
  printf("  writeback %s  pc_next=0x%08x\n", wb, dut->pc_next);
}

static bool parse_addr(const std::string& s, uint32_t& out) {
  if (labels.count(s)) { out = labels[s]; return true; }
  char* end;
  out = strtoul(s.c_str(), &end, 0);
  return *end == '\0' && !s.empty();
}

static void debugger() {
  printf("RISC-V single-cycle CPU debugger. Type 'h' for help.\n\n");
  std::set<uint32_t> breaks;
  std::string line, last = "s";
  bool done = false;
  show_current();
  while (true) {
    printf("(cpu) ");
    fflush(stdout);
    if (!std::getline(std::cin, line)) break;
    if (line.empty()) line = last;
    last = line;
    std::istringstream in(line);
    std::string cmd, arg;
    in >> cmd >> arg;

    if (cmd == "q" || cmd == "quit") break;
    if (cmd == "h" || cmd == "help") {
      printf("  s [n]        step n instructions (default 1); Enter repeats the last command\n"
             "  c            continue until a breakpoint or the program ends\n"
             "  b <addr>     set a breakpoint (address or label), 'b' alone lists them\n"
             "  d            show the datapath: every signal for the current instruction\n"
             "  r            show all 32 registers (read from the hardware)\n"
             "  m <addr> [n] show n memory words (default 8)\n"
             "  out          show the program's console output so far\n"
             "  reset        restart the program\n"
             "  q            quit\n");
      continue;
    }
    if (cmd == "r" || cmd == "regs") { print_regs(); continue; }
    if (cmd == "d" || cmd == "datapath") { show_datapath(); continue; }
    if (cmd == "out") { printf("%s\n", console_out.c_str()); continue; }
    if (cmd == "reset") { reset(); done = false; show_current(); continue; }
    if (cmd == "b") {
      uint32_t a;
      if (arg.empty()) { for (auto b : breaks) printf("  0x%08x %s\n", b, label_at(b).c_str()); }
      else if (parse_addr(arg, a)) { breaks.insert(a); printf("  breakpoint at 0x%08x\n", a); }
      else printf("  unknown address '%s'\n", arg.c_str());
      continue;
    }
    if (cmd == "m") {
      uint32_t a;
      if (!parse_addr(arg, a)) { printf("  usage: m <addr> [n]\n"); continue; }
      int n = 8;
      in >> n;
      for (int i = 0; i < n; i++) {
        uint32_t w = read_mem(a + 4 * i);
        char txt[5];
        for (int k = 0; k < 4; k++) { char c = (w >> (8 * k)) & 0xFF; txt[k] = (c >= 32 && c < 127) ? c : '.'; }
        txt[4] = 0;
        printf("  0x%08x: 0x%08x  %11d  %s\n", a + 4 * i, w, (int32_t)w, txt);
      }
      continue;
    }
    if (cmd == "s" || cmd == "step" || cmd == "c" || cmd == "continue") {
      if (done) { printf("  program has ended (exit code %d). 'reset' to run again.\n", (int32_t)read_reg(10)); continue; }
      long n = (cmd[0] == 's') ? (arg.empty() ? 1 : atol(arg.c_str())) : -1;
      for (long i = 0; n < 0 || i < n; i++) {
        dut->eval();
        if (n >= 0 || i == 0) show_effect();
        if (!step()) {
          done = true;
          printf("\n  %s at pc=0x%08x after %" PRIu64 " cycles. exit code (a0) = %d\n",
                 dut->illegal ? "ILLEGAL INSTRUCTION" : "program ended (ecall)", dut->pc, cycle, (int32_t)read_reg(10));
          break;
        }
        if (n < 0 && breaks.count(dut->pc)) { printf("  breakpoint\n"); break; }
        if (n >= 0 && i + 1 < n) show_current();
      }
      if (!done) show_current();
      continue;
    }
    printf("  unknown command '%s' (h for help)\n", cmd.c_str());
  }
}

// ------------------------------------------------------------------ main

int main(int argc, char** argv) {
  const char *trace_path = nullptr, *json_path = nullptr, *vcd_path = nullptr, *map_path = nullptr;
  uint64_t max_cycles = 2000000;
  bool interactive = false, show_regs = false, quiet = false;
  bool have_prog = false;
  for (int i = 1; i < argc; i++) {
    std::string a = argv[i];
    if (a == "--trace" && i + 1 < argc) trace_path = argv[++i];
    else if (a == "--json" && i + 1 < argc) json_path = argv[++i];
    else if (a == "--vcd" && i + 1 < argc) vcd_path = argv[++i];
    else if (a == "--map" && i + 1 < argc) map_path = argv[++i];
    else if (a == "--max-cycles" && i + 1 < argc) max_cycles = strtoull(argv[++i], nullptr, 0);
    else if (a == "-i") interactive = true;
    else if (a == "--regs") show_regs = true;
    else if (a == "-q") quiet = true;
    else if (a.rfind("+prog=", 0) == 0) have_prog = true;
    else if (a[0] != '+') { fprintf(stderr, "unknown option %s\n", a.c_str()); return 2; }
  }
  if (!have_prog) {
    fprintf(stderr, "usage: %s +prog=<file.hex> [--trace f] [--json f] [--vcd f] [--map f] [-i] [--regs]\n", argv[0]);
    return 2;
  }

  ctx = new VerilatedContext;
  ctx->commandArgs(argc, argv);
  if (vcd_path) ctx->traceEverOn(true);
  dut = new Vcpu_top{ctx};
  if (vcd_path) {
    wave = new VerilatedVcdC;
    dut->trace(wave, 99);
    wave->open(vcd_path);
  }
  if (map_path) load_map(map_path);
  if (trace_path && !(trace = fopen(trace_path, "w"))) { perror(trace_path); return 2; }
  if (json_path) {
    if (!(json = fopen(json_path, "w"))) { perror(json_path); return 2; }
    fprintf(json, "{\"cycles\":[");
  }

  reset();

  int status = 0;
  if (interactive) {
    debugger();
  } else {
    while (step()) {
      if (cycle >= max_cycles) {
        fprintf(stderr, "\n[sim] stopped: no ecall after %" PRIu64 " cycles\n", cycle);
        status = 3;
        break;
      }
    }
    if (dut->illegal) {
      fprintf(stderr, "\n[sim] illegal instruction 0x%08x at pc 0x%08x\n", dut->instr, dut->pc);
      status = 4;
    }
  }

  uint32_t a0 = read_reg(10);
  if (status == 0 && !interactive) status = (int)(a0 & 0xFF);
  if (!quiet && !interactive)
    fprintf(stderr, "\n[sim] halted after %" PRIu64 " instructions (1 per clock cycle), exit code %d\n",
            cycle + (dut->halt ? 1 : 0), (int32_t)a0);
  if (show_regs) print_regs();

  if (json) {
    std::string esc;
    for (char c : console_out) {
      if (c == '"' || c == '\\') { esc += '\\'; esc += c; }
      else if (c == '\n') esc += "\\n";
      else if ((unsigned char)c < 32) { char b[8]; snprintf(b, sizeof b, "\\u%04x", c); esc += b; }
      else esc += c;
    }
    fprintf(json, "\n],\"total_cycles\":%" PRIu64 ",\"exit\":%d,\"output\":\"%s\",\"truncated\":%s}\n",
            cycle + 1, (int32_t)a0, esc.c_str(), cycle >= JSON_MAX_CYCLES ? "true" : "false");
    fclose(json);
  }
  if (trace) fclose(trace);
  if (wave) wave->close();
  dut->final();
  return status;
}
