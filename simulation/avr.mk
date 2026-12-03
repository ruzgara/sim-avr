# simulation/avr.mk - build and simulation rules for an ATmega328P (Arduino Nano) assembly project.
#
# The project's Makefile only needs:
#     include simulation/avr.mk
#
# Every .s / .S in the project folder is its own program, named after the file: blink.s -> blink.
# Commands take the program's name (make run blink); it can be left out when there is only one.
# Programs are assembled on every run into a temporary folder that is deleted afterwards.
# (.S files go through the C preprocessor first: #include <avr/io.h>, #define)
#
#   make          check that every program assembles, and show their sizes
#   make blink    the same, for blink only
#   make run      browser page: avr-gdb + simulator (tmux via ttyd) beside the circuit viewer
#   make run UI=terminal
#                 avr-gdb + simulator (tmux) in this terminal, circuit viewer in the browser
#   make sim      simulator + avr-gdb (tmux) in this terminal, no viewer
#   make view     simulator running freely + circuit viewer, no gdb
#   make upload   upload the program to a real Nano with avrdude (port found automatically)
#   make upload BOOTLOADER=new
#                 for Nanos with the new bootloader (115200 baud); the default is the old one
#   make clean    delete the compiled simulator launcher

# Folder this file lives in (simulation/), without a trailing slash
SIM_DIR   := $(patsubst %/,%,$(dir $(lastword $(MAKEFILE_LIST))))

MCU       := atmega328p
F_CPU     := 16000000
GDB_PORT  := 1234
VIEW_PORT := 8000
# ttyd (the terminal shown in the browser by make run)
TERM_PORT := 7681

# Where make run shows the gdb session: browser (beside the circuit) or terminal (this terminal).
# Override per run (make run UI=terminal) or set it in the project Makefile.
UI        ?= browser

# make upload: Nano bootloader, "old" (57600 baud, most clones) or "new" (115200 baud).
# PORT is found automatically; set it (make upload PORT=/dev/...) if that fails.
BOOTLOADER ?= old
BAUD_old  := 57600
BAUD_new  := 115200
BAUD      ?= $(BAUD_$(BOOTLOADER))
PORT      ?=

# Only the simulator launcher is kept here: programs are assembled into a temporary folder
# on every run and deleted afterwards
BUILD     := $(SIM_DIR)/build
LAUNCHER  := $(BUILD)/launcher

CC      ?= cc
# avr-gdb: Homebrew osx-cross/avr/avr-gdb on macOS, the gdb-avr package on Ubuntu
# (Ubuntu's gdb-multiarch is built without AVR support). Where that one has no Python (Ubuntu
# 22.04 and older), setup builds one into ~/.local/opt/avr-gdb, which is used first.
AVR_GDB_HOME := $(HOME)/.local/opt/avr-gdb/bin/avr-gdb
GDB     := $(or $(wildcard $(AVR_GDB_HOME)),$(shell command -v avr-gdb 2>/dev/null))

# simavr: the system's, or the one setup builds into ~/.local/opt/simavr where the system's is
# older than 1.8 (Ubuntu 22.04's 1.6 can't keep up with real time while gdb is attached).
# The built one is linked statically, so the launcher needs nothing from it at run time.
SIMAVR_HOME := $(HOME)/.local/opt/simavr
SIMAVR_LIB  := $(wildcard $(SIMAVR_HOME)/lib/libsimavr.a)
ifneq ($(SIMAVR_LIB),)
LAUNCHER_CFLAGS := -O2 -Wall -Wextra -I$(SIMAVR_HOME)/include/simavr
LAUNCHER_LIBS   := $(SIMAVR_LIB) $(shell pkg-config --libs libelf 2>/dev/null || echo -lelf)
else
LAUNCHER_CFLAGS := -O2 -Wall -Wextra $(shell pkg-config --cflags simavr 2>/dev/null)
LAUNCHER_LIBS   := $(shell pkg-config --libs simavr libelf 2>/dev/null || pkg-config --libs simavr 2>/dev/null || echo -lsimavr -lelf)
endif

COMMANDS  := all run sim view upload clean launcher
# Any other goal names the program: make run blink (or blink.s)
PROGRAM   := $(filter-out $(COMMANDS),$(MAKECMDGOALS))

.PHONY: $(COMMANDS) $(PROGRAM)

# make / make blink: check that every program (or just blink) assembles, and show the sizes
all:
	@MCU="$(MCU)" PROGRAM="$(PROGRAM)" "$(SIM_DIR)/build.sh"

# The program name is only an argument to the command, so as a goal of its own it does nothing,
# unless it is the only goal (make blink), which checks it.
ifneq ($(PROGRAM),)
$(PROGRAM): $(if $(filter $(COMMANDS),$(MAKECMDGOALS)),,all)
	@:
endif

$(BUILD):
	@mkdir -p $@

# The launcher is compiled per machine, so a project copied between Mac and Linux rebuilds it.
# It is also rebuilt when setup has just built simavr.
launcher: $(LAUNCHER)
$(LAUNCHER): $(SIM_DIR)/launcher/launcher.c $(SIMAVR_LIB) | $(BUILD)
	$(CC) $(LAUNCHER_CFLAGS) $< $(LAUNCHER_LIBS) -o $@

# Everything run.sh needs, passed as environment variables
RUN_ENV := SIM_DIR="$(SIM_DIR)" PROGRAM="$(PROGRAM)" LAUNCHER="$(LAUNCHER)" \
           GDB="$(GDB)" MCU="$(MCU)" F_CPU="$(F_CPU)" GDB_PORT="$(GDB_PORT)" VIEW_PORT="$(VIEW_PORT)" TERM_PORT="$(TERM_PORT)" UI="$(UI)"

run sim view: $(LAUNCHER)
	@$(RUN_ENV) "$(SIM_DIR)/run.sh" $@

upload:
	@if [ -z "$(BAUD)" ]; then echo "error: BOOTLOADER must be old or new (got '$(BOOTLOADER)')" >&2; exit 1; fi
	@SIM_DIR="$(SIM_DIR)" PROGRAM="$(PROGRAM)" MCU="$(MCU)" PORT="$(PORT)" BAUD="$(BAUD)" "$(SIM_DIR)/upload.sh"

# Only the compiled launcher is left to delete; it is rebuilt by the next make run
clean:
	rm -rf $(BUILD)
