# Makefile - MicroPython als RV32-Linux-Userspace-Programm (laeuft UNTER Linux,
# nicht bare-metal). NPU-Zugriff per /dev/mem-mmap. Kein libc: -nostdlib -static
# -lgcc, Standard-Linkerskript (genau wie nsh.c / das /init der Shell).
include ../../py/mkenv.mk

CROSS = 1
CROSS_COMPILE ?= $(HOME)/oss-cad-suite/bin/riscv-none-elf-

QSTR_DEFS = qstrdefsport.h
MICROPY_ROM_TEXT_COMPRESSION ?= 1

include $(TOP)/py/py.mk

INC += -I.
INC += -I$(TOP)
INC += -I$(BUILD)

# RV32IMA, ILP32, freistehend (Header von newlib, aber ohne libc-Linkage).
# -DNPU_USE_DEVMEM schaltet in modnpu.c die gemappte Laufzeit-Basis frei.
CFLAGS_ARCH = -march=rv32ima -mabi=ilp32 -ffreestanding
CFLAGS += $(INC) -Wall -std=c99 $(CFLAGS_ARCH) $(COPT) -DNPU_USE_DEVMEM
CFLAGS += -g -Os -DNDEBUG -fdata-sections -ffunction-sections

CSUPEROPT = -Os

# Link ueber den Compiler-Treiber (Standard-ELF-Layout fuer Linux), ohne libc.
LDFLAGS_ARCH = -nostdlib -static -Wl,--gc-sections -Wl,-Map=$@.map
LIBS = -lgcc

SRC_C = \
	main_linux.c \
	linux_io.c \
	modnpu.c \
	shared/libc/printf.c \
	shared/libc/string0.c \
	shared/readline/readline.c \
	shared/runtime/pyexec.c \
	shared/runtime/stdout_helpers.c \

SRC_S = start.S

SRC_QSTR += shared/readline/readline.c shared/runtime/pyexec.c modnpu.c

OBJ += $(PY_CORE_O)
OBJ += $(addprefix $(BUILD)/, $(SRC_S:.S=.o))
OBJ += $(addprefix $(BUILD)/, $(SRC_C:.c=.o))

all: $(BUILD)/micropython

$(BUILD)/micropython.elf: $(OBJ)
	$(ECHO) "LINK $@"
	$(Q)$(CC) $(CFLAGS_ARCH) $(LDFLAGS_ARCH) -o $@ $^ $(LIBS)
	$(Q)$(SIZE) $@

$(BUILD)/micropython: $(BUILD)/micropython.elf
	$(ECHO) "STRIP $@"
	$(Q)cp $< $@
	$(Q)$(STRIP) $@
	$(Q)ls -l $@

include $(TOP)/py/mkrules.mk
