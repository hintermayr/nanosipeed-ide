/* link_smp.ld – Dual-Core-SMP-Test: 32 KiB gemeinsames RAM.
   Code/Daten unten, zwei je 8 KiB grosse Stacks oben (hart0 bei 0x8000,
   hart1 bei 0x6000 – gesetzt in start_smp.S anhand mhartid). */
MEMORY { RAM (rwx) : ORIGIN = 0x00000000, LENGTH = 32K }
ENTRY(_start)
SECTIONS {
    . = 0x00000000;
    .text   : { *(.text.init) *(.text*) } > RAM
    .rodata : { *(.rodata*) *(.srodata*) } > RAM
    .data   : { *(.data*) *(.sdata*) } > RAM
    .bss (NOLOAD) : {
        . = ALIGN(4); _sbss = .;
        *(.bss*) *(.sbss*) *(COMMON)
        . = ALIGN(4); _ebss = .;
    } > RAM
    _stack_top = ORIGIN(RAM) + LENGTH(RAM);   /* 0x8000 */
}
