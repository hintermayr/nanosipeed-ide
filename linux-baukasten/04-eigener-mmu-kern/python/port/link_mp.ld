/* link_mp.ld – MicroPython läuft komplett im 8-MB-SDRAM (ab 0x80000000).
   Code/rodata/data am Anfang, danach .bss (inkl. 2-MB-Python-Heap), Stack oben. */
MEMORY { RAM (rwx) : ORIGIN = 0x80000000, LENGTH = 8M }
ENTRY(_start)
SECTIONS {
    . = 0x80000000;
    .text   : { *(.text.init) *(.text*) } > RAM
    .rodata : { *(.rodata*) *(.srodata*) } > RAM
    .data   : { *(.data*) *(.sdata*) } > RAM
    .bss (NOLOAD) : {
        . = ALIGN(4); _sbss = .;
        *(.bss*) *(.sbss*) *(COMMON)
        . = ALIGN(4); _ebss = .;
    } > RAM
    _estack = ORIGIN(RAM) + LENGTH(RAM);   /* Stack ganz oben (8 MB) */
}
