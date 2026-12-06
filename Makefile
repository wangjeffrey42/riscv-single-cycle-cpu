# Makefile for the RV32I single-cycle CPU
#
#   make demo                  run the showcase programs on the CPU, one after another
#   make sim PROG=fib          run programs/fib.s on the CPU and print its output
#   make debug PROG=fib        step through a program interactively on the CPU
#   make viz                   build the interactive web visualizer and open it
#   make site                  the visualizer as a folder for a web server (GitHub Pages)
#   make test                  every unit test + every program + random tests vs. the reference model
#   make wave MODULE=alu       open a module's unit-test waveform
#   make wave PROG=fib         open the whole CPU's waveform while it runs a program
#   make run                   interactive ALU calculator
#   make lint                  check all RTL with verilator --lint-only -Wall
#   make clean                 delete build/
#
# Conventions (so new modules need no Makefile changes):
#   rtl/<name>.sv        a hardware module
#   tb/<name>_tb.cpp     its C++ unit test
#   rtl/*_pkg.sv         shared packages (compiled before every module)
#   programs/<name>.s    a demo program        tests/<name>.s   a self-checking test program

BUILD     := build
VERILATOR := verilator
PYTHON    := python3

MODULES     := $(patsubst tb/%_tb.cpp,%,$(wildcard tb/*_tb.cpp))
RTL_MODULES := $(filter-out %_pkg,$(patsubst rtl/%.sv,%,$(wildcard rtl/*.sv)))
PKGS        := $(sort $(wildcard rtl/*_pkg.sv))
RTL_ALL     := $(wildcard rtl/*.sv)
TB_HEADERS  := $(wildcard tb/*.h)

PROGRAMS := $(patsubst programs/%.s,%,$(wildcard programs/*.s))
TESTS    := $(patsubst tests/%.s,%,$(wildcard tests/*.s))

# Programs shown by `make demo` and in the visualizer, in order.
DEMO_PROGRAMS := hello sum fib sort primes factorial

# --cc --exe --build : turn the SystemVerilog into C++, link it with our testbench, compile it
# --trace            : allow the testbench to write VCD waveforms
# -Wall              : turn on every lint warning (warnings stop the build)
# -y rtl             : find submodules (cpu_top uses alu, regfile, ...) in rtl/
VFLAGS := --cc --exe --build -j 0 -Wall --trace -y $(CURDIR)/rtl -CFLAGS -I$(CURDIR)/tb -CFLAGS -O1

VIEWER := $(shell command -v surfer || command -v gtkwave)
OPEN   := $(shell command -v open || command -v xdg-open)

CPU_SIM := $(BUILD)/cpu/sim

.PHONY: test unit-test program-test demo sim debug viz site run wave lint clean
# Keep generated files that make would otherwise delete as intermediates.
.PRECIOUS: $(BUILD)/programs/%.hex $(BUILD)/tests/%.hex $(BUILD)/viz/%.json

# ---------------------------------------------------------------- unit tests

# Build one module's testbench. Verilator's output goes to build.log and is
# only printed if the build fails. The .cpp path is absolute because older
# Verilators compile from inside build/<name>/.
$(BUILD)/%/sim: $(RTL_ALL) tb/%_tb.cpp $(TB_HEADERS)
	@mkdir -p $(@D)
	@echo "  BUILD  $*"
	@$(VERILATOR) $(VFLAGS) --top-module $* -Mdir $(@D) -o sim \
		$(PKGS) rtl/$*.sv $(CURDIR)/tb/$*_tb.cpp > $(@D)/build.log 2>&1 \
		|| (cat $(@D)/build.log; exit 1)

$(BUILD)/%.vcd: $(BUILD)/%/sim
	@./$< > /dev/null

unit-test: $(MODULES:%=$(BUILD)/%/sim)
	@echo "  RUN    unit tests"
	@fail=0; \
	for m in $(MODULES); do \
		./$(BUILD)/$$m/sim || fail=1; \
	done; \
	if [ $$fail -ne 0 ]; then echo "Some unit tests FAILED."; exit 1; fi

# ---------------------------------------------------------------- the whole CPU

$(CPU_SIM): $(RTL_ALL) tb/cpu_top_sim.cpp $(TB_HEADERS)
	@mkdir -p $(@D)
	@echo "  BUILD  cpu (program runner)"
	@$(VERILATOR) $(VFLAGS) --top-module cpu_top -Mdir $(@D) -o sim \
		$(PKGS) rtl/cpu_top.sv $(CURDIR)/tb/cpu_top_sim.cpp > $(@D)/build.log 2>&1 \
		|| (cat $(@D)/build.log; exit 1)

# Assemble programs and tests.
$(BUILD)/programs/%.hex: programs/%.s tools/rvasm.py
	@mkdir -p $(@D)
	@$(PYTHON) tools/rvasm.py $< -o $@

$(BUILD)/tests/%.hex: tests/%.s tools/rvasm.py
	@mkdir -p $(@D)
	@$(PYTHON) tools/rvasm.py $< -o $@

program-test: $(CPU_SIM)
	@echo "  RUN    program tests (CPU vs. reference model)"
	@$(PYTHON) tools/run_tests.py --sim $(CPU_SIM) $(if $(SEED),--seed $(SEED))

test: lint unit-test program-test
	@echo "All tests passed."

# ---------------------------------------------------------------- showcase

PROG ?= hello

sim: $(CPU_SIM) $(BUILD)/programs/$(PROG).hex
	@./$(CPU_SIM) +prog=$(BUILD)/programs/$(PROG).hex $(if $(REGS),--regs)

debug: $(CPU_SIM) $(BUILD)/programs/$(PROG).hex
	@./$(CPU_SIM) +prog=$(BUILD)/programs/$(PROG).hex --map $(BUILD)/programs/$(PROG).hex.map.json -i

demo: $(CPU_SIM) $(DEMO_PROGRAMS:%=$(BUILD)/programs/%.hex)
	@$(PYTHON) tools/demo.py --sim $(CPU_SIM) $(DEMO_PROGRAMS)

# The visualizer: run each demo program on the CPU, record every signal of
# every cycle, and bake the recordings into one self-contained HTML page.
$(BUILD)/viz/%.json: $(CPU_SIM) $(BUILD)/programs/%.hex
	@mkdir -p $(@D)
	@./$(CPU_SIM) +prog=$(BUILD)/programs/$*.hex --json $@ -q > /dev/null

$(BUILD)/viz/index.html: viz/index.html tools/mkviz.py $(DEMO_PROGRAMS:%=$(BUILD)/viz/%.json) \
		$(DEMO_PROGRAMS:%=$(BUILD)/programs/%.hex)
	@$(PYTHON) tools/mkviz.py --template viz/index.html --out $@ \
		$(foreach p,$(DEMO_PROGRAMS),programs/$(p).s:$(BUILD)/viz/$(p).json:$(BUILD)/programs/$(p).hex.map.json)
	@echo "  VIZ    $@"

# The same page with the recordings as separate files, for hosting on a web
# server (e.g. GitHub Pages): build/site/index.html + build/site/data/*.json
site: viz/index.html tools/mkviz.py $(DEMO_PROGRAMS:%=$(BUILD)/viz/%.json) $(DEMO_PROGRAMS:%=$(BUILD)/programs/%.hex)
	@$(PYTHON) tools/mkviz.py --template viz/index.html --out $(BUILD)/site/index.html --external $(BUILD)/site/data \
		$(foreach p,$(DEMO_PROGRAMS),programs/$(p).s:$(BUILD)/viz/$(p).json:$(BUILD)/programs/$(p).hex.map.json)
	@echo "  SITE   $(BUILD)/site/"

viz: $(BUILD)/viz/index.html
	@$(if $(OPEN),$(OPEN) $< ,echo "Open $< in a browser.")

# ---------------------------------------------------------------- tools

$(BUILD)/alu_repl/sim: $(PKGS) rtl/alu.sv tb/alu_repl.cpp $(TB_HEADERS)
	@mkdir -p $(@D)
	@echo "  BUILD  alu_repl"
	@$(VERILATOR) $(VFLAGS) --top-module alu -Mdir $(@D) -o sim \
		$(PKGS) rtl/alu.sv $(CURDIR)/tb/alu_repl.cpp > $(@D)/build.log 2>&1 \
		|| (cat $(@D)/build.log; exit 1)

run: $(BUILD)/alu_repl/sim
	@./$(BUILD)/alu_repl/sim

wave:
	@if [ -z "$(VIEWER)" ]; then echo "No waveform viewer found. Install surfer or gtkwave."; exit 1; fi
	@if [ -n "$(MODULE)" ]; then \
		$(MAKE) --no-print-directory $(BUILD)/$(MODULE).vcd && $(VIEWER) $(BUILD)/$(MODULE).vcd; \
	elif [ "$(origin PROG)" = "command line" ]; then \
		$(MAKE) --no-print-directory $(CPU_SIM) $(BUILD)/programs/$(PROG).hex && \
		./$(CPU_SIM) +prog=$(BUILD)/programs/$(PROG).hex --vcd $(BUILD)/$(PROG).vcd -q > /dev/null; \
		$(VIEWER) $(BUILD)/$(PROG).vcd; \
	else \
		echo "Usage: make wave MODULE=<name>  (one of: $(MODULES))"; \
		echo "       make wave PROG=<name>    (one of: $(PROGRAMS))"; exit 1; \
	fi

lint:
	@for m in $(RTL_MODULES); do \
		$(VERILATOR) --lint-only -Wall -y rtl --top-module $$m $(PKGS) rtl/$$m.sv > /dev/null || exit 1; \
	done
	@echo "  LINT   all $(words $(RTL_MODULES)) modules clean"

clean:
	rm -rf $(BUILD)
