# K3 – Code Walkthrough: the CANopen Slave (`canopen.c`)

The CANopen stack ([E1](E1-can-canopen.md)) in real code – from the CAN driver through the
object dictionary to the NMT state machine.

## K3.1 The CAN driver

```c
#define CAN  0x02002000u
#define CAN_TXID    (*(volatile unsigned*)(CAN+0x00u))
#define CAN_TXSTART (*(volatile unsigned*)(CAN+0x10u))
#define CAN_RXSTAT  (*(volatile unsigned*)(CAN+0x14u))
/* ... weitere Register ... */

static void can_send(unsigned id, unsigned dlc, unsigned lo, unsigned hi){
    while (CAN_TXSTART & 1u) { }          // warten bis Sender frei
    CAN_TXID=id; CAN_TXDLC=dlc; CAN_TXLO=lo; CAN_TXHI=hi; CAN_TXSTART=1u;
}
```
Sending a CAN frame means: writing ID/DLC/data into the registers and triggering `TXSTART`
– the core `can_mac.v` handles bit stuffing and CRC ([E1](E1-can-canopen.md)).

## K3.2 The object dictionary

```c
static unsigned od_1000 = 0x00000000u;    // Device Type
static unsigned od_1017 = 1000u;          // Heartbeat-Producer-Zeit [ms]
static unsigned od_6200 = 0u;             // 8-bit digital output (via RPDO)
static unsigned od_6000 = 0xA5u;          // 8-bit digital input  (via TPDO)
```
The **object dictionary** is simply variables, addressed via index/subindex.
A real device would have dozens of entries here (CiA 301 profile).

## K3.3 The SDO server

```c
static void handle_sdo(unsigned lo, unsigned hi){
    unsigned cmd = lo&0xFF, idx = ((lo>>8)&0xFF)|(((lo>>16)&0xFF)<<8), sub=(lo>>24)&0xFF;
    if (cmd==0x40u){                      // Upload (Lesen)
        if (idx==0x1000) sdo_resp(0x43,idx,sub,od_1000);
        else if (idx==0x1017) sdo_resp(0x4B,idx,sub,od_1017);
        else if (idx==0x6000) sdo_resp(0x4F,idx,sub,od_6000);
        else sdo_resp(0x80,idx,sub,0x06020000u);   // Abort: Objekt n.v.
    } else if ((cmd&0xE0u)==0x20u){       // Download (Schreiben)
        if (idx==0x6200){ od_6200=hi&0xFF; sdo_resp(0x60,idx,sub,0); }
        else sdo_resp(0x80,idx,sub,0x06010002u);
    }
}
```
The **SDO server** answers targeted read/write accesses to the OD. The
command byte `0x40` = read, `0x2x` = write; the response `0x43` (4-byte upload),
`0x60` (write acknowledge) or `0x80` (abort). This is the standard SDO protocol from
CiA 301 ([E1](E1-can-canopen.md)).

## K3.4 The NMT state machine

```c
static void handle_nmt(unsigned lo){
    unsigned cs = lo&0xFF, target = (lo>>8)&0xFF;
    if (target!=0 && target!=NODEID) return;      // nur an uns / alle
    if      (cs==0x01){ nmt=ST_OPER;  muart_puts("NMT -> OPERATIONAL\n"); }
    else if (cs==0x02){ nmt=ST_STOP;  }
    else if (cs==0x80){ nmt=ST_PREOP; }
    else if (cs==0x81||cs==0x82){ nmt=ST_PREOP; can_send(0x700u+NODEID,1,0x00,0); }
}
```
The **Network Management** changes state on a master command: `0x01` = start
(operational), `0x02` = stop, `0x80` = pre-operational, `0x81/82` = reset (sends the
bootup again). `target==0` means "to all nodes".

## K3.5 The main loop

```c
void main(void){
    can_send(0x700u+NODEID, 1, 0x00u, 0);     // Bootup
    nmt = ST_PREOP;
    unsigned next_hb = MTIME_LO + 20000u, next_pdo = MTIME_LO + 30000u, pdocnt=0;
    for(;;){
        if (CAN_RXSTAT & 1u){                  // Frame empfangen?
            unsigned id=CAN_RXID, lo=CAN_RXLO, hi=CAN_RXHI;
            CAN_RXACK = 1u;                     // quittieren
            if      (id==0x000u)        handle_nmt(lo);
            else if (id==0x600u+NODEID) handle_sdo(lo,hi);
            else if (id==0x200u+NODEID && nmt==ST_OPER){ od_6200=lo&0xFF; }  // RPDO
        }
        if ((int)(MTIME_LO - next_hb) >= 0){    // Heartbeat
            next_hb = MTIME_LO + 20000u;
            can_send(0x700u+NODEID, 1, nmt, 0);
        }
        if (nmt==ST_OPER && (int)(MTIME_LO - next_pdo) >= 0){   // TPDO
            next_pdo = MTIME_LO + 30000u;
            can_send(0x180u+NODEID, 2, od_6000 | ((pdocnt&0xFF)<<8), 0);
            pdocnt++;
        }
    }
}
```
The **main loop** unites everything: dispatching incoming frames (NMT/SDO/RPDO by
COB-ID), sending **heartbeat** periodically, and in the operational state cyclically
sending a **TPDO**. The time comes from the CLINT counter (`MTIME_LO`). The trick
`(int)(MTIME_LO - next) >= 0` is an overflow-safe time comparison.

## K3.6 Summary

- The **CAN driver** writes frames into `can_mac.v`.
- The **object dictionary** is variables (index/subindex).
- The **SDO server** answers OD accesses (upload/download/abort).
- The **NMT machine** switches states on a master command.
- The **main loop** dispatches by COB-ID and sends heartbeat/TPDO.
- A complete CANopen slave in ~120 lines of C ([E1](E1-can-canopen.md), `sim_can.sh` → 5/5).

---

*Back to the [table of contents](00-index.md).*
