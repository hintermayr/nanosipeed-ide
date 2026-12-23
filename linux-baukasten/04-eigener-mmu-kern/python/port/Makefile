# Makefile – MicroPython-Port für den eigenen RV32IMA-SoC (bare-metal).
# Abgeleitet vom minimal-Port. Baut firmware.elf/.bin (läuft im SDRAM).
include ../../py/mkenv.mk

CROSS = 1
CROSS_COMPILE ?= $(HOME)/oss-cad-suite/bin/riscv-none-elf-

QSTR_DEFS = qstrdefsport.h
MICROPY_ROM_TEXT_COMPRESSION ?= 1

include $(TOP)/py/py.mk

INC += -I.
INC += -I$(TOP)
INC += -I$(BUILD)

# RV32IMA, ILP32, freistehend
CFLAGS_ARCH = -march=rv32ima_zicsr -mabi=ilp32 -ffreestanding
CFLAGS += $(INC) -Wall -std=c99 $(CFLAGS_ARCH) $(COPT)
LDFLAGS += -nostdlib -T link_mp.ld -Map=$@.map --cref --gc-sections

CSUPEROPT = -Os
CFLAGS += -g -Os -DNDEBUG -fdata-sections -ffunction-sections

LIBS =

SRC_C = \
	main.c \
	uart_core.c \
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

all: $(BUILD)/firmware.bin

$(BUILD)/firmware.elf: $(OBJ)
	$(ECHO) "LINK $@"
	$(Q)$(LD) $(LDFLAGS) -o $@ $^ $(LIBS)
	$(Q)$(SIZE) $@

$(BUILD)/firmware.bin: $(BUILD)/firmware.elf
	$(ECHO) "BIN $@"
	$(Q)$(OBJCOPY) -O binary -j .text -j .rodata -j .data $^ $@
	$(Q)ls -l $@

include $(TOP)/py/mkrules.mk
