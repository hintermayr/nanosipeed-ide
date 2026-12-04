# coproc_fw.S - Firmware des Co-Prozessors (zweiter rv32i-Kern).
# Laeuft voellig eigenstaendig: pollt die Mailbox auf einen Auftrag, rechnet die
# Summe 1..N (reine RV32I-Schleife, kein Multiplizierer noetig) und schreibt das
# Ergebnis zurueck. Kein Stack noetig - nur Register.
#
# Mailbox (Basis 0x1000_0000), aus Sicht des Co-Prozessors:
#   +0x00  STATUS   lesen: Bit0 = go (Auftrag liegt an)
#   +0x04  ARG      lesen: Operand N
#   +0x08  RESULT   schreiben: Ergebnis (setzt done, loescht go)
    .section .text
    .globl _start
_start:
    li   s0, 0x10000000        # Mailbox-Basis
poll:
    lw   t0, 0(s0)             # STATUS
    andi t0, t0, 1             # go?
    beqz t0, poll              # nein -> weiter warten
    lw   a0, 4(s0)             # N laden
    li   t1, 0                 # sum = 0
    li   t2, 1                 # i = 1
sumloop:
    bgtu t2, a0, done          # i > N -> fertig
    add  t1, t1, t2            # sum += i
    addi t2, t2, 1             # i++
    j    sumloop
done:
    sw   t1, 8(s0)             # RESULT schreiben (setzt done, loescht go)
    j    poll                  # naechsten Auftrag abwarten
