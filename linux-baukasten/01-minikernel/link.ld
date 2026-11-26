/* Linker-Script: alles ins RAM ab Adresse 0 (wie die NanoSipeed-Firmware).
   LENGTH an die RAM-Größe des generischen SoC anpassen (hier 32 KiB). */
MEMORY {
    RAM (rwx) : ORIGIN = 0x00000000, LENGTH = 32K
}
ENTRY(_start)
SECTIONS {
    . = 0x00000000;
    .text   : { *(.text.init) *(.text*) } > RAM
    .rodata : { *(.rodata*) *(.srodata*) } > RAM
    .data   : { *(.data*) *(.sdata*) } > RAM
    .bss (NOLOAD) : {
        . = ALIGN(4);
        _sbss = .;
        *(.bss*) *(.sbss*) *(COMMON)
        . = ALIGN(4);
        _ebss = .;
    } > RAM
    _stack_top = ORIGIN(RAM) + LENGTH(RAM);
}
