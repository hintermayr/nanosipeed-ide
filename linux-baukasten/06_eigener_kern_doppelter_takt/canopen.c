/* canopen.c – minimaler CANopen-Slave (Eigencode) auf dem eigenen RISC-V.
   Nutzt den memory-mapped CAN-Controller (can_mac.v). Implementiert:
     - Objektverzeichnis (einige Einträge),
     - NMT-Zustandsmaschine (Init -> Pre-Operational -> Operational/Stopped),
     - Bootup-Nachricht + Heartbeat-Producer (0x700+id),
     - SDO-Server (expedited Upload/Download, 0x600+id / 0x580+id),
     - TPDO1 (0x180+id) im operational-Zustand, RPDO1 (0x200+id).
   Protokoll-COB-IDs nach CiA 301. Einstieg main(). march=rv32ima_zicsr. */

#define NODEID        0x0Au                  /* Knoten-ID 10 */

/* ---- UART (Log) ---- */
#define UART_TX   (*(volatile unsigned*)0x02000008u)
#define UART_STAT (*(volatile unsigned*)0x0200000Cu)
static void pc(char c){ while(UART_STAT&1u){} UART_TX=(unsigned char)c; }
static void ps(const char*s){ while(*s) pc(*s++); }
static void ph(unsigned v){ int i; ps("0x"); for(i=28;i>=0;i-=4){unsigned d=(v>>i)&0xF; pc(d<10?'0'+d:'A'+d-10);} }

/* ---- CAN-Controller (can_mac.v) ---- */
#define CAN  0x02002000u
#define CAN_TXID   (*(volatile unsigned*)(CAN+0x00u))
#define CAN_TXDLC  (*(volatile unsigned*)(CAN+0x04u))
#define CAN_TXLO   (*(volatile unsigned*)(CAN+0x08u))
#define CAN_TXHI   (*(volatile unsigned*)(CAN+0x0Cu))
#define CAN_TXSTART (*(volatile unsigned*)(CAN+0x10u))
#define CAN_RXSTAT (*(volatile unsigned*)(CAN+0x14u))
#define CAN_RXID   (*(volatile unsigned*)(CAN+0x18u))
#define CAN_RXDLC  (*(volatile unsigned*)(CAN+0x1Cu))
#define CAN_RXLO   (*(volatile unsigned*)(CAN+0x20u))
#define CAN_RXHI   (*(volatile unsigned*)(CAN+0x24u))
#define CAN_RXACK  (*(volatile unsigned*)(CAN+0x28u))

/* ---- CLINT (Heartbeat-Zeit) ---- */
#define MTIME_LO  (*(volatile unsigned*)0x0201BFF8u)

static void can_send(unsigned id, unsigned dlc, unsigned lo, unsigned hi){
    while (CAN_TXSTART & 1u) { }          /* warten bis Sender frei */
    CAN_TXID=id; CAN_TXDLC=dlc; CAN_TXLO=lo; CAN_TXHI=hi; CAN_TXSTART=1u;
}

/* ---- Objektverzeichnis (minimal) ---- */
static unsigned od_1000 = 0x00000000u;    /* Device Type */
static unsigned od_1017 = 1000u;          /* Heartbeat-Producer-Zeit [ms] */
static unsigned od_6200 = 0u;             /* 8-bit digital output (via RPDO) */
static unsigned od_6000 = 0xA5u;          /* 8-bit digital input  (via TPDO) */

/* ---- NMT-Zustand ---- */
#define ST_PREOP  0x7Fu
#define ST_OPER   0x05u
#define ST_STOP   0x04u
static unsigned nmt = ST_PREOP;

/* SDO-Antwort senden (0x580+id) */
static void sdo_resp(unsigned b0, unsigned idx, unsigned sub, unsigned val){
    unsigned lo = b0 | ((idx&0xFF)<<8) | (((idx>>8)&0xFF)<<16) | ((sub&0xFF)<<24);
    can_send(0x580u+NODEID, 8, lo, val);
}

/* SDO-Request behandeln (0x600+id) */
static void handle_sdo(unsigned lo, unsigned hi){
    unsigned cmd = lo&0xFF, idx = ((lo>>8)&0xFF)|(((lo>>16)&0xFF)<<8), sub=(lo>>24)&0xFF;
    if (cmd==0x40u){                      /* Upload (Lesen) */
        if (idx==0x1000) sdo_resp(0x43,idx,sub,od_1000);
        else if (idx==0x1017) sdo_resp(0x4B,idx,sub,od_1017);
        else if (idx==0x6000) sdo_resp(0x4F,idx,sub,od_6000);
        else if (idx==0x6200) sdo_resp(0x4F,idx,sub,od_6200);
        else sdo_resp(0x80,idx,sub,0x06020000u); /* Abort: Objekt n.v. */
        ps("  SDO-Upload idx="); ph(idx); pc('\n');
    } else if ((cmd&0xE0u)==0x20u){       /* Download (Schreiben), expedited */
        if (idx==0x6200){ od_6200=hi&0xFF; sdo_resp(0x60,idx,sub,0); }
        else if (idx==0x1017){ od_1017=hi&0xFFFF; sdo_resp(0x60,idx,sub,0); }
        else sdo_resp(0x80,idx,sub,0x06010002u);
        ps("  SDO-Download idx="); ph(idx); ps(" val="); ph(hi); pc('\n');
    }
}

/* NMT-Kommando behandeln (COB 0x000) */
static void handle_nmt(unsigned lo){
    unsigned cs = lo&0xFF, target = (lo>>8)&0xFF;
    if (target!=0 && target!=NODEID) return;
    if      (cs==0x01){ nmt=ST_OPER; ps("NMT -> OPERATIONAL\n"); }
    else if (cs==0x02){ nmt=ST_STOP; ps("NMT -> STOPPED\n"); }
    else if (cs==0x80){ nmt=ST_PREOP;ps("NMT -> PRE-OP\n"); }
    else if (cs==0x81||cs==0x82){ nmt=ST_PREOP; can_send(0x700u+NODEID,1,0x00,0); ps("NMT -> RESET\n"); }
}

void main(void){
    ps("\n== CANopen-Slave (eigener RISC-V), Node-ID "); ph(NODEID); ps(" ==\n");

    /* Bootup: Heartbeat mit 0x00 (Init -> Pre-Operational) */
    can_send(0x700u+NODEID, 1, 0x00u, 0);
    nmt = ST_PREOP;
    ps("Bootup gesendet, Zustand PRE-OPERATIONAL.\n");

    unsigned next_hb = MTIME_LO + 20000u;     /* Heartbeat-Intervall (sim-klein) */
    unsigned next_pdo = MTIME_LO + 30000u;
    unsigned pdocnt = 0;

    for(;;){
        /* eingehende Frames */
        if (CAN_RXSTAT & 1u){
            unsigned id=CAN_RXID, lo=CAN_RXLO, hi=CAN_RXHI;
            CAN_RXACK = 1u;                    /* quittieren */
            if      (id==0x000u)            handle_nmt(lo);
            else if (id==0x600u+NODEID)     handle_sdo(lo,hi);
            else if (id==0x200u+NODEID && nmt==ST_OPER){ od_6200=lo&0xFF; ps("RPDO: out="); ph(od_6200); pc('\n'); }
        }
        /* Heartbeat-Producer */
        if ((int)(MTIME_LO - next_hb) >= 0){
            next_hb = MTIME_LO + 20000u;
            can_send(0x700u+NODEID, 1, nmt, 0);
        }
        /* TPDO1 im operational-Zustand */
        if (nmt==ST_OPER && (int)(MTIME_LO - next_pdo) >= 0){
            next_pdo = MTIME_LO + 30000u;
            can_send(0x180u+NODEID, 2, od_6000 | ((pdocnt&0xFF)<<8), 0);
            pdocnt++;
        }
    }
}
