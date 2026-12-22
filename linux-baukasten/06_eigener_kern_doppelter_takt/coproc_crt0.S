# coproc_crt0.S - winziges Startup fuer die Co-Prozessor-Firmware (zweiter rv32i-Kern).
# Setzt den Stackpointer ans obere Ende des privaten Scratch-RAM (0x3000_0000, 2 KiB)
# und springt in die C-Hauptschleife. Muss an Adresse 0 liegen (Reset-PC des Kerns),
# deshalb als erste Eingabedatei uebersetzen.
    .section .text.start, "ax"
    .globl _start
_start:
    li   sp, 0x30000800        # Top des Scratch-RAM (waechst nach unten)
    call cmain                 # C-Hauptschleife (kehrt nie zurueck)
hang:
    j    hang
