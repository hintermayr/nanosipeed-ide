#!/usr/bin/env python3
# L1-Cache/SDRAM-Test fuer soc_pipe_top. Bootstrap in BRAM springt nach SDRAM
# 0x80000000. SDRAM-Programm: Invalidate-on-Write pruefen (AAAA cachen, 1234
# ueberschreiben, muss 1234 lesen), Fetch-Caching ueber eine Schleife (Summe
# 1..10 = 55), Ergebnis 0x1234+55 = 0x126B an die Konsole.
def U(x): return x & 0xFFFFFFFF
def lui(rd,i):     return U(((i&0xFFFFF)<<12)|(rd<<7)|0x37)
def addi(rd,rs1,i):return U(((i&0xFFF)<<20)|(rs1<<15)|(0<<12)|(rd<<7)|0x13)
def lw(rd,i,rs1):  return U(((i&0xFFF)<<20)|(rs1<<15)|(0b010<<12)|(rd<<7)|0x03)
def sw(rs2,i,rs1): return U((((i>>5)&0x7F)<<25)|(rs2<<20)|(rs1<<15)|(0b010<<12)|((i&0x1F)<<7)|0x23)
def add(rd,rs1,rs2):return U((rs2<<20)|(rs1<<15)|(0<<12)|(rd<<7)|0x33)
def jalr(rd,i,rs1):return U(((i&0xFFF)<<20)|(rs1<<15)|(0<<12)|(rd<<7)|0x67)
def jal(rd,off):
    o=off&0x1FFFFF
    return U(((((o>>20)&1)<<31)|(((o>>1)&0x3FF)<<21)|(((o>>11)&1)<<20)|(((o>>12)&0xFF)<<12))|(rd<<7)|0x6F)
def bne(rs1,rs2,off):
    o=off&0x1FFF
    return U((((o>>12)&1)<<31)|(((o>>5)&0x3F)<<25)|(rs2<<20)|(rs1<<15)|(0b001<<12)|
             (((o>>1)&0xF)<<8)|(((o>>11)&1)<<7)|0x63)
T0,T1,T2,T3,T4,T5,T6,X0=5,6,7,28,29,30,31,0
CON=0x02008000; DATA=0x80001000
def li(rd,imm):
    imm&=0xFFFFFFFF; hi=((imm+0x800)>>12)&0xFFFFF; lo=imm&0xFFF
    return [lui(rd,hi), addi(rd,rd,lo)]

# ---- Bootstrap (BRAM @0): nach SDRAM 0x80000000 springen ----
boot = li(T0,0x80000000) + [jalr(0,0,T0)]

# ---- SDRAM-Programm (@0x80000000) ----
prog=[];
def emit(ws):
    for w in ws: prog.append(U(w))
emit(li(T0,DATA))
emit(li(T1,0xAAAA)); emit([sw(T1,0,T0)])   # AAAA schreiben (write-through)
emit([lw(T2,0,T0)])                         # laden -> cached AAAA
emit(li(T1,0x1234)); emit([sw(T1,0,T0)])    # 1234 ueberschreiben (write-through + INVALIDATE)
emit([lw(T2,0,T0)])                         # MUSS 1234 lesen (Invalidate ok), nicht AAAA
emit(li(T3,0)); emit(li(T4,10))
L=len(prog)*4
emit([add(T3,T3,T4)])
emit([addi(T4,T4,-1)])
back=len(prog)*4
emit([bne(T4,X0, L-back)])                  # Schleife (Fetch-Hits)
emit([add(T5,T2,T3)])                       # 0x1234 + 55 = 0x126B
emit(li(T6,CON)); emit([sw(T5,0,T6)])       # Konsole
emit([jal(0,0)])                            # spin

with open('boot_sdram.hex','w') as f:
    for i in range(4096):
        f.write("%08x\n"%(U(boot[i]) if i<len(boot) else 0x00000013))
with open('prog_sdram.hex','w') as f:
    N=1<<16
    for i in range(N):
        f.write("%08x\n"%(U(prog[i]) if i<len(prog) else 0x00000013))
print("boot words:",len(boot)," sdram prog words:",len(prog)," erwartet con=0x%x"%(0x1234+55))
