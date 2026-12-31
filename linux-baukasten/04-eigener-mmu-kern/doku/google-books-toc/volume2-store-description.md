# Store Description — Volume 2: Linux for the FPGA Processor
*An operating system for your own core*

Source code: https://github.com/hintermayr/nanosipeed-ide

Your own RISC-V core is running — now it's time to boot real Linux on it. Volume 2 shows the
whole path: from the first bare-metal firmware, through the SBI interface and the boot chain, to
your own Linux kernel booting all the way to an interactive shell.

You'll learn what Linux requires of the system, build the kernel yourself, understand the boot
process from the inside, and work through a complete catalog of the bugs between kernel and
console — honestly documented, with cause and fix. Then the system becomes usable for everyday
work: a real filesystem from the SD card, an expanded userland, and your own kernel modules and
drivers. Dedicated tracks on hardware-near C programming and kernel programming accompany the
project every step of the way.

**What's inside:**
- Bare-metal, SBI firmware and the full boot chain explained
- Building the Linux kernel yourself and getting it to boot — in extreme detail
- The complete blocker catalog: eight real bugs between kernel and console
- Your own SD filesystem, an expanded shell and a cooperative mini-kernel
- Writing kernel modules, character devices and hardware-near drivers
- Hardware-near C: data types, pointers, bits, registers, debugging and transfer
