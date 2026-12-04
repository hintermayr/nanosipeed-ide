/* test_priv.c – selbstprüfender Test für M4 (CSR/Trap/Privilegien).
   Prüft: CSR-Semantik (csrrw/s/c/wi), ECALL/EBREAK/illegal -> mcause/mepc/mtval,
   mret, Übergang M->U, Exception-Delegation U->S (medeleg) und S->M (ecall).
   Trap-Handler in Asm; Kontextrettung über mscratch/sscratch. Einstieg main(). */
#define UART_DATA (*(volatile unsigned int*)0x02000008)
#define UART_STAT (*(volatile unsigned int*)0x0200000C)
static void pc(char c){ while(UART_STAT&1){} UART_DATA=(unsigned char)c; }
static void ps(const char*s){ while(*s) pc(*s++); }
static void pd(unsigned v){ char b[10]; int n=0; if(!v){pc('0');return;} while(v){b[n++]='0'+v%10u; v/=10u;} while(n) pc(b[--n]); }

/* savearea-Layout (Wort-Indizes), gemeinsam genutzt von Handlern und main:
   0:m-t1 1:m-t2 3:m_cause 4:m_epc 5:m_tval 6:go_u 7:escalate 8:cont_addr
   9:s-t1 12:s_cause */
volatile unsigned savearea[16];
static int pass=0, total=0;
#define CHK(c) do{ total++; if(c) pass++; else { ps(" FAIL#"); pd(total);} }while(0)

extern void m_handler(void);
extern void s_handler(void);
extern void cont(void);

/* ---- Trap-Handler (Assembler) ---- */
__asm__(
".globl m_handler\n"
"m_handler:\n"
"  csrrw t0, mscratch, t0\n"
"  sw   t1, 0(t0)\n"
"  sw   t2, 4(t0)\n"
"  csrr t1, mcause\n  sw t1, 12(t0)\n"
"  csrr t1, mepc\n    sw t1, 16(t0)\n"
"  csrr t1, mtval\n   sw t1, 20(t0)\n"
"  csrr t1, mepc\n    addi t1,t1,4\n  csrw mepc, t1\n"   /* trappenden Befehl überspringen */
"  lw   t1, 28(t0)\n  bnez t1, m_esc\n"                  /* escalate? */
"  lw   t1, 24(t0)\n  beqz t1, m_ret\n"                  /* go_u? */
"  sw   x0, 24(t0)\n  li t1, 0x1800\n  csrrc x0, mstatus, t1\n" /* MPP <- U */
"m_ret:\n"
"  lw   t1, 0(t0)\n  lw t2, 4(t0)\n  csrrw t0, mscratch, t0\n  mret\n"
"m_esc:\n"
"  sw   x0, 28(t0)\n  lw t2, 32(t0)\n  lw t1, 0(t0)\n  csrrw t0, mscratch, t0\n  jr t2\n"
".globl s_handler\n"
"s_handler:\n"
"  csrrw t0, sscratch, t0\n"
"  sw   t1, 36(t0)\n"
"  csrr t1, scause\n  sw t1, 48(t0)\n"
"  csrr t1, sepc\n    addi t1,t1,4\n  csrw sepc, t1\n"
"  li   t1, 1\n       sw t1, 28(t0)\n"                   /* escalate fuer M-Handler setzen */
"  lw   t1, 36(t0)\n  csrrw t0, sscratch, t0\n"
"  ecall\n"                                              /* aus S -> M-Handler */
);

#define CSRR(csr)     ({unsigned r; __asm__ volatile("csrr %0,"#csr:"=r"(r)); r;})
#define CSRW(csr,v)   __asm__ volatile("csrw "#csr",%0"::"r"(v))
#define CSRRW(csr,v)  ({unsigned r; __asm__ volatile("csrrw %0,"#csr",%1":"=r"(r):"r"(v)); r;})
#define CSRRS(csr,v)  ({unsigned r; __asm__ volatile("csrrs %0,"#csr",%1":"=r"(r):"r"(v)); r;})
#define CSRRC(csr,v)  ({unsigned r; __asm__ volatile("csrrc %0,"#csr",%1":"=r"(r):"r"(v)); r;})
#define CSRRWI(csr,i) ({unsigned r; __asm__ volatile("csrrwi %0,"#csr","#i:"=r"(r)); r;})

void cont(void){
    CHK(savearea[12]==8);   /* S-Trap: ecall-from-U (delegiert) -> scause=8 */
    CHK(savearea[3]==9);    /* letzter M-Trap: ecall-from-S -> mcause=9 */
    ps("PASS "); pd(pass); pc('/'); pd(total); pc('\n');
    for(;;){}
}

void main(void){
    unsigned o; int i;
    ps("M4\n");
    for(i=0;i<16;i++) savearea[i]=0;

    /* CSR-Semantik auf mscratch (bevor Handler es nutzen) */
    o=CSRRW(mscratch,0xAAAA5555u); CHK(o==0);                 CHK(CSRR(mscratch)==0xAAAA5555u);
    o=CSRRS(mscratch,0x0000F000u); CHK(o==0xAAAA5555u);       CHK(CSRR(mscratch)==0xAAAAF555u);
    o=CSRRC(mscratch,0x0000F000u); CHK(o==0xAAAAF555u);       CHK(CSRR(mscratch)==0xAAAA0555u);
    CSRRWI(mscratch,31);                                      CHK(CSRR(mscratch)==31u);

    /* Trap-Vektoren + Kontextzeiger */
    CSRW(mtvec, (unsigned)&m_handler);
    CSRW(stvec, (unsigned)&s_handler);
    CSRW(mscratch, (unsigned)savearea);
    CSRW(sscratch, (unsigned)savearea);

    __asm__ volatile("ecall":::"memory");  CHK(savearea[3]==11);   /* ecall-from-M */
    __asm__ volatile("ebreak":::"memory"); CHK(savearea[3]==3);    /* ebreak */
    __asm__ volatile(".word 0":::"memory");CHK(savearea[3]==2); CHK(savearea[5]==0); /* illegal */

    /* Delegation + Privilegwechsel: M -> U -> (deleg) S -> M -> cont */
    savearea[8]=(unsigned)&cont;
    CSRW(medeleg, (1u<<8));     /* ecall-from-U an S delegieren */
    savearea[6]=1;             /* go_u: erster Trap soll nach U zurückkehren */
    __asm__ volatile("ecall\n\tecall\n":::"memory"); /* M-ecall(->U), dann U-ecall(->S->M->cont) */
    for(;;){}                  /* cont() kehrt nicht zurück */
}
