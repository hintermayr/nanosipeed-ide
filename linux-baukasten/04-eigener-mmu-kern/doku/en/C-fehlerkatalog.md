# Appendix C – Troubleshooting (all the traps)

The project's most valuable collection: every trap that actually came up – with symptom,
cause, and solution. Anyone rebuilding this saves hours.

## C.1 FPGA / synthesis

### BRAM becomes LUT-RAM (149 % utilization)
- **Symptom:** nextpnr reports "LUT4 149 %", the design doesn't fit.
- **Cause:** the boot RAM sits in the big bus block with a *conditional* read port →
  synthesis builds it from LUTs instead of BSRAM.
- **Solution:** RAM in its **own** always block, an **unconditional** registered
  read port (`bram_do <= bram[widx];` every clock). → 27 %, 8 BSRAM. ([Chapter 14](14-soc-top.md))

### gowin_pack: VCO not in range
- **Symptom:** `Exception: VCO = ... MHz not in range 500.0 - 1250.0 MHz`.
- **Cause:** PLL VCO too low. `VCO = FCLKIN × ODIV_SEL`. At 27 MHz × 16 = 432.
- **Solution:** choose `ODIV_SEL` so that the VCO lands in **500–1250 MHz** (e.g. 32 →
  864 MHz), the output stays 27 MHz. ([Chapter 13](13-sdram.md))

### SDRAM reads only 0
- **Symptom:** all SDRAM read accesses return 0.
- **Cause:** nextpnr built with `--vopt ioreg_in_iob` (known bug).
- **Solution:** **omit** this flag. ([Chapter 4](04-toolchain.md))

### .cst line is ignored
- **Symptom:** a pin is unassigned even though it's in the constraints file.
- **Cause:** missing **semicolon** at the end of the line (the parser skips the line).
- **Solution:** terminate every `.cst` line with `;`. ([Chapter 4](04-toolchain.md))

### Timing not met (fmax < target clock)
- **Symptom:** nextpnr reports fmax well below the clock; the chip computes wrong.
- **Cause:** chosen clock too high (e.g. 60 MHz with fmax 38 MHz).
- **Solution:** choose clock ≤ fmax (we use 27 MHz). ([Chapter 2](02-fpga-grundlagen.md))

## C.2 Processor design (Verilog)

### AMO writes the wrong value
- **Symptom:** atomic test fails, wrong value in memory.
- **Cause:** the new value was computed from a still-*old* register content
  (one clock too early).
- **Solution:** compute the new value from the **freshly loaded** `mem_rdata`.
  ([Chapter 9](09-a-extension.md))

### SDRAM controller jams on Read→Read
- **Symptom:** timeout in the sim on directly consecutive read accesses.
- **Cause:** the next `req` is set before the controller recognizes "req was low" →
  deadlock.
- **Solution:** `armed` flag: set as soon as `req` goes low; IDLE accepts only
  `req && armed`. ([Chapter 13](13-sdram.md))

### MMU reads random values from page tables
- **Symptom:** MMU test faults unexpectedly; translation wrong.
- **Cause:** page tables in BSS are undefined in the sim (not in
  `firmware.hex`).
- **Solution:** zero the tables explicitly in `main()` before using them.
  ([Chapter 11](11-mmu-sv32.md))

### Timer never fires
- **Symptom:** timer interrupt never happens.
- **Cause:** `mtimecmp` is all-ones after reset; only the lower word was set →
  the compare value stays huge.
- **Solution:** set the **upper** `mtimecmp` word to 0. ([Chapter 12](12-clint-plic.md))

## C.3 Firmware / bare metal

### Linker error `__mulsi3`/`__udivsi3` undefined
- **Symptom:** firmware won't link.
- **Cause:** runtime `*`/`/`/`%` without the M extension and without libc (no `__mulsi3`).
- **Solution:** build for an M core, or avoid `*`/`/` in C (decimal via
  subtraction). ([Chapter 7](07-rv32i-kern.md))

### Stack crash
- **Symptom:** firmware crashes inexplicably.
- **Cause:** linker-script RAM larger than the real BRAM → stack pointer out of bounds.
- **Solution:** adjust `LENGTH` in the linker script to the real RAM size.
  ([Chapter 15](15-bare-metal.md))

### Hardware register "doesn't change"
- **Symptom:** a wait loop on a status bit hangs or gets skipped.
- **Cause:** access without `volatile` → the compiler optimizes it away.
- **Solution:** always declare hardware registers as `volatile`. ([Chapter 15](15-bare-metal.md))

## C.4 Serial loading / boot chain

### Corrupt kernel after upload
- **Symptom:** transfer runs through, kernel won't boot / faults.
- **Cause:** firmware sends during reception (e.g. progress dots) → it blocks
  TX, swallows RX bytes (UART without FIFO).
- **Solution:** send **nothing** during reception. ([Chapter 17](17-boot-chain.md))

### "no SENDKERNEL" / both wait forever
- **Symptom:** host script reports a timeout, the board hangs.
- **Cause:** the board sends "SENDKERNEL" once; the host opens the port too late and
  misses it (race condition).
- **Solution:** host listens briefly, then **sends anyway** (the board is already waiting).
  ([Chapter 17](17-boot-chain.md))

## C.5 Linux kernel build

### "No C library enabled" (Buildroot)
- **Symptom:** Buildroot aborts.
- **Cause:** for RV32, Buildroot only offers glibc (musl/uClibc only RV64) → with
  the wrong ISA no libc is selectable; and glibc doesn't fit in 8 MB.
- **Solution:** give up the Buildroot userspace; instead a static `/init` without libc.
  ([Chapter 18](18-linux-anforderungen.md))

### vDSO build error
- **Symptom:** `error: '__vdso_rt_sigreturn_offset' undeclared`.
- **Cause:** the bare-metal toolchain can't build the vDSO.
- **Solution:** build the kernel with **`riscv64-linux-gnu-gcc`** (Linux toolchain).
  ([Chapter 19](19-kernel-bauen.md))

### Kernel has compressed instructions (although disabled)
- **Symptom:** `objdump | grep c.` finds `c.` instructions; the kernel would trigger "illegal
  instruction".
- **Cause:** `CONFIG_EFI` does `select RISCV_ISA_C` → C can't be
  disabled.
- **Solution:** **turn off `CONFIG_EFI`**, then `RISCV_ISA_C` stays off.
  ([Chapter 19](19-kernel-bauen.md))

### Image 21 MB (doesn't fit in 8 MB)
- **Symptom:** `arch/riscv/boot/Image` is ~21 MB although the content is ~4.5 MB.
- **Cause:** `CONFIG_STRICT_KERNEL_RWX` aligns sections to 4 MB boundaries →
  16 MB of zero padding in the raw image.
- **Solution:** turn off `CONFIG_STRICT_KERNEL_RWX` → image ~5 MB.
  ([Chapter 19](19-kernel-bauen.md))

## C.6 Linux boot (last mile)

### Kernel silent, instruction page fault in relocate_enable_mmu (0x98)
- **Symptom:** nothing after "Starting Linux"; SBI diagnostics show
  `mcause=12, mepc=mtval=0x80000098` (= `relocate_enable_mmu`).
- **Cause:** image loaded at RAM base → MMU switchover fails early.
- **Solution:** load the kernel at **`0x8020_0000`** → the fault moves on to
  `setup_vm` (next entry). ([Chapter 20/21](20-linux-boot-intern.md))

### BUG_ON in setup_vm (mcause 3, ebreak)
- **Symptom:** SBI diagnostics show `mcause=3, mepc=0x8059081C` → `setup_vm +0x78`.
- **Cause:** `setup_vm` requires a **4 MB aligned** load address
  (PMD_SIZE with Sv32). `0x8020_0000` is only 2 MB aligned.
- **Solution (open):** 4 MB aligned load address (`0x8000_0000`/`0x8040_0000`);
  at `0x8000_0000`, however, `relocate_enable_mmu` then needs checking (MMU trampoline).
- **Technique:** an SBI diagnostic probe (`mdiag`, `medeleg=0`) + `System.map` resolution
  makes every fault precisely nameable. ([Chapter 21](21-debugging-ausblick.md))

---

*Back to the [table of contents](00-index.md).*
