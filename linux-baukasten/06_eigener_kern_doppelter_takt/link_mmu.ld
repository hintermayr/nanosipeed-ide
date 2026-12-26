/* Linker-Script für den MMU-Test: 512 KiB RAM (Platz für 4-KB-ausgerichtete
   Seitentabellen und Scratch-Seiten bei 0x10000/0x11000). */
MEMORY { RAM (rwx) : ORIGIN = 0x00000000, LENGTH = 512K }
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
