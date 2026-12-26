/* Linker-Script für die M9-Boot-Firmware: alles ins Boot-BRAM (128 KiB ab 0x0),
   Stack am oberen BRAM-Ende. Der 8-MB-SDRAM (ab 0x8000_0000) wird zur Laufzeit
   getestet, nicht als Programmspeicher benutzt. */
MEMORY { RAM (rwx) : ORIGIN = 0x00000000, LENGTH = 128K }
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
    _stack_top = ORIGIN(RAM) + LENGTH(RAM);
}
