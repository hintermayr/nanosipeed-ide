# coproc_fw.S - Firmware des Co-Prozessors (zweiter rv32i-Kern).
# Laeuft voellig eigenstaendig: pollt die Mailbox auf einen Auftrag, summiert dann
# N Woerter AUS DEM SHARED RAM (den Puffer hat die Haupt-CPU vorher gefuellt) und
# schreibt die Summe zurueck. Reine RV32I-Schleife, kein Multiplizierer, kein Stack
# - nur Register. Das zeigt echte Pufferuebergabe: nicht ein Skalar, sondern ein
# ganzer Datenblock wandert zum zweiten Kern.
#
# Mailbox (Basis 0x1000_0000), aus Sicht des Co-Prozessors:
#   +0x00  STATUS   lesen: Bit0 = go (Auftrag liegt an)
#   +0x04  ARG      lesen: Anzahl Woerter N im Puffer
#   +0x08  RESULT   schreiben: Summe (setzt done, loescht go)
# Shared RAM (Basis 0x2000_0000): Puffer[0..N-1], je 32 Bit.
    .section .text
    .globl _start
_start:
    li   s0, 0x10000000        # Mailbox-Basis
    li   s1, 0x20000000        # Shared-RAM-Basis
poll:
    lw   t0, 0(s0)             # STATUS
    andi t0, t0, 1             # go?
    beqz t0, poll              # nein -> weiter warten
    lw   t3, 4(s0)             # N = Anzahl Woerter laden
    li   t1, 0                 # sum = 0
    mv   t2, s1                # Zeiger = Puffer-Anfang
sumloop:
    beqz t3, done              # N == 0 -> fertig
    lw   t4, 0(t2)             # Puffer-Wort laden (aus shared RAM)
    add  t1, t1, t4            # sum += Wort
    addi t2, t2, 4             # Zeiger++
    addi t3, t3, -1            # N--
    j    sumloop
done:
    sw   t1, 8(s0)             # RESULT schreiben (setzt done, loescht go)
    j    poll                  # naechsten Auftrag abwarten
