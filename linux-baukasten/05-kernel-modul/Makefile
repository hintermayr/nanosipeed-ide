# Makefile – baut hello_nanosipeed.ko als Out-of-Tree-Kernel-Modul (Kbuild).
#
# KDIR zeigt auf einen konfigurierten/gebauten Kernel-Baum:
#   - Fuer den HOST-Kernel (zum schnellen Ausprobieren):
#       make                       (nutzt /lib/modules/$(uname -r)/build)
#   - Fuer den eigenen RISC-V-Kernel (Cross-Build, 32 Bit):
#       make ARCH=riscv CROSS_COMPILE=riscv64-linux-gnu- \
#            KDIR=../04-eigener-mmu-kern/linux/linux-src
#
# Das Modul selbst ist genau eine Objektdatei:
obj-m += hello_nanosipeed.o

# Kernel-Verzeichnis (ueberschreibbar auf der Kommandozeile)
KDIR ?= /lib/modules/$(shell uname -r)/build
PWD  := $(shell pwd)

all:
	$(MAKE) -C $(KDIR) M=$(PWD) modules

clean:
	$(MAKE) -C $(KDIR) M=$(PWD) clean

# Praktische Ziele zum Laden/Entladen auf dem laufenden (Host-)System:
load: all
	sudo insmod hello_nanosipeed.ko name=Mammut
	@echo "Geladen. Test:  cat /dev/nanosipeed"

unload:
	sudo rmmod hello_nanosipeed

info: all
	modinfo hello_nanosipeed.ko

.PHONY: all clean load unload info
