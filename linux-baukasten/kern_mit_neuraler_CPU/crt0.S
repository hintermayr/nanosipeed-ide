# crt0.S – minimaler Startup fuer das MLP-Co-Sim-Programm: Global Pointer und
# Stackpointer setzen, main() aufrufen, danach anhalten. _start MUSS bei Adresse 0
# liegen (Boot-PC).
#
# WICHTIG: gp MUSS gesetzt werden! Der Compiler legt kleine (const-)Arrays in die
# .sdata/.sbss-Sektionen und greift darauf gp-relativ zu (lw rd, off(gp)). Ohne
# gp-Initialisierung landen diese Zugriffe bei Adresse 0 (Programmcode) und lesen
# Muell (z.B. 0x00000013 = NOP). Deshalb zuerst gp aus __global_pointer$ laden.
.section .text.init
.globl _start
_start:
.option push
.option norelax              # gp-Ladebefehl darf NICHT gp-relaxt werden
    la   gp, __global_pointer$
.option pop
    li   sp, 0x2000          # Stack ins BRAM (8 KB, waechst nach unten)
    call main
1:  j    1b
