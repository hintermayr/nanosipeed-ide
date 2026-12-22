#!/usr/bin/env python3
# Externer-IRQ-Test (PLIC) fuer soc_pipe_top: M-Mode, PLIC-Quelle 1 freigeben,
# MEIE+MIE an, auf Handler warten (s0=1), dann Magic 0x600D an Konsole.
# Handler: PLIC-Claim (lw) -> id in t3, s0=1, PLIC-Complete (sw id), mret.
# Testet zugleich einen LOAD von MMIO (Claim) ueber den Adapter.
# Layout: main @0x000, trap @0x100.

def U(x): return x & 0xFFFFFFFF
def lui(rd,imm20):    return U(((imm20&0xFFFFF)<<12)|(rd<<7)|0x37)
def addi(rd,rs1,imm): return U(((imm&0xFFF)<<20)|(rs1<<15)|(0<<12)|(rd<<7)|0x13)
def lw(rd,imm,rs1):   return U(((imm&0xFFF)<<20)|(rs1<<15)|(0b010<<12)|(rd<<7)|0x03)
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
T0,T1,T2,S0,T3,T4,X0=5,6,7,8,28,29,0
CON=0x02008000
PLIC_PRIO1 = 0x0C000004   # priority[1]
PLIC_ENA   = 0x0C002000   # enable (Bit1)
PLIC_THR   = 0x0C200000   # threshold
PLIC_CLAIM = 0x0C200004   # claim(read)/complete(write)

def li(rd,imm):
    imm&=0xFFFFFFFF; hi=((imm+0x800)>>12)&0xFFFFF; lo=imm&0xFFF
    return [lui(rd,hi), addi(rd,rd,lo)]

TRAP=0x100
prog={}
def put(addr, words):
    for i,w in enumerate(words): prog[addr+4*i]=U(w)
    return addr+4*len(words)

# ---- main @ 0x000 ----
a=0x000
a=put(a, li(T0,TRAP))
a=put(a, [csrrw(0,MTVEC,T0)])
a=put(a, li(S0,0))
a=put(a, li(T1,PLIC_PRIO1)); a=put(a, li(T2,1)); a=put(a, [sw(T2,0,T1)])  # prio[1]=1
a=put(a, li(T1,PLIC_ENA));   a=put(a, li(T2,2)); a=put(a, [sw(T2,0,T1)])  # enable Bit1
a=put(a, li(T1,PLIC_THR));   a=put(a, li(T2,0)); a=put(a, [sw(T2,0,T1)])  # threshold=0
a=put(a, li(T0,0x800))       # MEIE (Bit11)
a=put(a, [csrrw(0,MIE,T0)])
a=put(a, li(T0,0x8))         # MIE zuletzt
a=put(a, [csrrs(0,MSTATUS,T0)])
WAIT=a
a=put(a, [bne(S0,X0,0)])
wait_jmp=a
a=put(a, [jal(0, WAIT-wait_jmp)])
DONE=a
a=put(a, li(T1,CON)); a=put(a, li(T2,0x600D)); a=put(a, [sw(T2,0,T1)])
SPIN=a
a=put(a, [jal(0,0)])
prog[WAIT]=bne(S0,X0, DONE-WAIT)

# ---- trap @ 0x100 ----
a=TRAP
a=put(a, li(T1,PLIC_CLAIM))
a=put(a, [lw(T3,0,T1)])      # Claim -> t3 = id  (LOAD von MMIO)
a=put(a, li(S0,1))
a=put(a, [sw(T3,0,T1)])      # Complete (id zurueckschreiben)
a=put(a, [0x30200073])       # mret

N=4096
with open('clint_prog_plic.hex','w') as f:
    for i in range(N):
        f.write("%08x\n"%U(prog.get(i*4,0x00000013)))
print("WAIT@0x%03x DONE@0x%03x SPIN@0x%03x TRAP@0x%03x handler_end@0x%03x"%(WAIT,DONE,SPIN,TRAP,a))
