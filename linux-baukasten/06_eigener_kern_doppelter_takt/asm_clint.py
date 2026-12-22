#!/usr/bin/env python3
# Timer-IRQ-Test fuer soc_pipe_top: M-Mode, CLINT mtimecmp klein setzen,
# MTIE+MIE an, auf Handler warten (s0=1), dann Magic 0x600D an Konsole 0x02008000.
# Handler: s0=1, mtimecmp=hoch (mtip loeschen), mret.
# Fester Layout: main @0x000, trap @0x100 (Wort 64).

def U(x): return x & 0xFFFFFFFF
def lui(rd,imm20):    return U(((imm20&0xFFFFF)<<12)|(rd<<7)|0x37)
def addi(rd,rs1,imm): return U(((imm&0xFFF)<<20)|(rs1<<15)|(0<<12)|(rd<<7)|0x13)
def sw(rs2,imm,rs1):  return U((((imm>>5)&0x7F)<<25)|(rs2<<20)|(rs1<<15)|(0b010<<12)|((imm&0x1F)<<7)|0x23)
def csrrw(rd,csr,rs1):return U(((csr&0xFFF)<<20)|(rs1<<15)|(0b001<<12)|(rd<<7)|0x73)
def csrrs(rd,csr,rs1):return U(((csr&0xFFF)<<20)|(rs1<<15)|(0b010<<12)|(rd<<7)|0x73)
def jal(rd,off):
    o=off&0x1FFFFF
    imm=(((o>>20)&1)<<31)|(((o>>1)&0x3FF)<<21)|(((o>>11)&1)<<20)|(((o>>12)&0xFF)<<12)
    return U(imm|(rd<<7)|0x6F)
def bne(rs1,rs2,off):
    o=off&0x1FFF
    return U((((o>>12)&1)<<31)|(((o>>5)&0x3F)<<25)|(rs2<<20)|(rs1<<15)|(0b001<<12)|
             (((o>>1)&0xF)<<8)|(((o>>11)&1)<<7)|0x63)
MTVEC=0x305; MIE=0x304; MSTATUS=0x300
T0,T1,T2,S0,X0=5,6,7,8,0
CLINT_CMP=0x02014000; CON=0x02008000

def li(rd,imm):  # immer 2 Worte (lui+addi), berechenbare Groesse
    imm&=0xFFFFFFFF; hi=((imm+0x800)>>12)&0xFFFFF; lo=imm&0xFFF
    return [lui(rd,hi), addi(rd,rd,lo)]

TRAP=0x100  # Byte-Adresse des Handlers

prog={}  # byte-addr -> word
def put(addr, words):
    for i,w in enumerate(words): prog[addr+4*i]=U(w)
    return addr+4*len(words)

# ---- main @ 0x000 ----
a=0x000
a=put(a, li(T0,TRAP))
a=put(a, [csrrw(0,MTVEC,T0)])
a=put(a, li(S0,0))                # s0=0 ZUERST (bevor IRQ moeglich)
a=put(a, li(T1,CLINT_CMP))
a=put(a, li(T2,50))
a=put(a, [sw(T2,0,T1)])
a=put(a, li(T2,0))
a=put(a, [sw(T2,4,T1)])
a=put(a, li(T0,0x80))             # MTIE
a=put(a, [csrrw(0,MIE,T0)])
a=put(a, li(T0,0x8))              # MIE ZULETZT freigeben -> mepc = WAIT
a=put(a, [csrrs(0,MSTATUS,T0)])
WAIT=a
a=put(a, [bne(S0,X0, 0)])         # placeholder -> done (patch unten)
wait_jmp=a
a=put(a, [jal(0, WAIT-wait_jmp)]) # j wait
DONE=a
a=put(a, li(T1,CON))
a=put(a, li(T2,0x600D))
a=put(a, [sw(T2,0,T1)])
SPIN=a
a=put(a, [jal(0,0)])              # j spin (self)
# bne WAIT -> DONE patchen
prog[WAIT]=bne(S0,X0, DONE-WAIT)

# ---- trap @ 0x100 ----
a=TRAP
a=put(a, li(S0,1))                # Marke: IRQ lief
a=put(a, li(T1,CLINT_CMP))
a=put(a, li(T2,0xFFFFFFFF))
a=put(a, [sw(T2,0,T1)])
a=put(a, [sw(T2,4,T1)])
a=put(a, [0x30200073])            # mret

# ---- Hex ausgeben (4096 Worte, Rest = NOP 0x13) ----
N=4096
with open('clint_prog.hex','w') as f:
    for i in range(N):
        w=prog.get(i*4, 0x00000013)
        f.write("%08x\n"%U(w))
print("main words:", (SPIN+4)//4, " handler end:", a//4)
print("WAIT@0x%03x DONE@0x%03x SPIN@0x%03x TRAP@0x%03x"%(WAIT,DONE,SPIN,TRAP))
