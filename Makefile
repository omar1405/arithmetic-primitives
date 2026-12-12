# arithmetic-primitives: lint, regression against the Python model, figures, PPA report.
# Needs python3 (matplotlib), iverilog/vvp and verilator. `make synth` also needs yosys.
# On Windows use: make PY=python

PY ?= python3

.PHONY: all test quick full lint synth figures ppa-report clean
all: lint test

test:            ## regression subset used by CI (every block, every pipeline setting)
	$(PY) scripts/run_tests.py --quick

quick: test

full:            ## full regression: exhaustive up to 8 bits, 20.8 million vectors
	$(PY) scripts/run_tests.py

lint:            ## Verilator -Wall on every block over parameter corners
	$(PY) scripts/lint.py

synth:           ## Yosys synth_xilinx sanity check of every PPA configuration
	$(PY) scripts/synth_check.py

figures:
	$(PY) scripts/make_figures.py

ppa-report:      ## README table and docs/img/ppa.png from ppa/results/*.csv
	$(PY) scripts/ppa_report.py

clean:
	rm -rf build
