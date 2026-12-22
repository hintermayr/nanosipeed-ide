# npu_test.S – RISC-V-Programm, das die NPU @ 0x0200E über ihre Register ansteuert
# (exakt wie npu.h / ein Linux-Treiber) und das Ergebnis an die Konsole schreibt.
# Rechnet das Punktprodukt von A=[1,2,3,4,5,6,7,8] und W=[1,1,1,1,1,1,1,1] = 36.
# Beweist: der echte Kern kann die NPU bedienen (Scratchpad füllen, starten, pollen,
# Ergebnis lesen). Boot ab Adresse 0.
.section .text
.globl _start
_start:
    lui   a0, 0x0200E          # a0 = 0x0200E000  (NPU-Basis)

    li    t0, 0x04030201       # A-Chunk0 = [1,2,3,4]
    sw    t0, 0x100(a0)
    li    t0, 0x08070605       # A-Chunk1 = [5,6,7,8]
    sw    t0, 0x104(a0)

    li    t0, 0x01010101       # W-Chunk0 = [1,1,1,1]
    sw    t0, 0x200(a0)
    sw    t0, 0x204(a0)        # W-Chunk1 = [1,1,1,1]

    sw    zero, 0x0C(a0)       # CFG = 0 (shift=0, relu=0)
    li    t0, 2
    sw    t0, 0x08(a0)         # NCHUNK = 2  (8 Elemente)

    li    t0, 1
    sw    t0, 0x00(a0)         # CTRL = start
poll:
    lw    t1, 0x04(a0)         # STATUS
    andi  t1, t1, 2            # done-Bit
    beqz  t1, poll
    lw    a1, 0x10(a0)         # RESULT (= 36)

    lui   a2, 0x02008          # Konsolenadresse 0x02008000
    sw    a1, 0(a2)            # Ergebnis an die Konsole (con_last)
hang:
    j     hang
