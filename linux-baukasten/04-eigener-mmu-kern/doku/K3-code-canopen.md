# K3 – Code-Durchgang: der CANopen-Slave (`canopen.c`)

Der CANopen-Stack ([E1](E1-can-canopen.md)) im echten Code – vom CAN-Treiber über das
Objektverzeichnis bis zur NMT-Zustandsmaschine.

## K3.1 Der CAN-Treiber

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
Ein CAN-Frame senden heißt: ID/DLC/Daten in die Register schreiben und `TXSTART`
auslösen – der Core `can_mac.v` erledigt Bit-Stuffing und CRC ([E1](E1-can-canopen.md)).

## K3.2 Das Objektverzeichnis

```c
static unsigned od_1000 = 0x00000000u;    // Device Type
static unsigned od_1017 = 1000u;          // Heartbeat-Producer-Zeit [ms]
static unsigned od_6200 = 0u;             // 8-bit digital output (via RPDO)
static unsigned od_6000 = 0xA5u;          // 8-bit digital input  (via TPDO)
```
Das **Objektverzeichnis** sind schlicht Variablen, adressiert über Index/Subindex.
Ein echtes Gerät hätte hier dutzende Einträge (CiA-301-Profil).

## K3.3 Der SDO-Server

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
Der **SDO-Server** beantwortet gezielte Lese-/Schreibzugriffe auf das OD. Das
Kommandobyte `0x40` = Lesen, `0x2x` = Schreiben; die Antwort `0x43` (4-Byte-Upload),
`0x60` (Write-Quittung) oder `0x80` (Abort). Das ist das Standard-SDO-Protokoll aus
CiA 301 ([E1](E1-can-canopen.md)).

## K3.4 Die NMT-Zustandsmaschine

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
Das **Network Management** wechselt den Zustand auf Master-Kommando: `0x01` = Start
(Operational), `0x02` = Stop, `0x80` = Pre-Operational, `0x81/82` = Reset (sendet neu
den Bootup). `target==0` bedeutet „an alle Knoten".

## K3.5 Die Hauptschleife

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
Die **Hauptschleife** vereint alles: eingehende Frames dispatchen (NMT/SDO/RPDO nach
COB-ID), periodisch **Heartbeat** senden, und im Operational-Zustand zyklisch
**TPDO** senden. Die Zeit kommt aus dem CLINT-Zähler (`MTIME_LO`). Der Trick
`(int)(MTIME_LO - next) >= 0` ist ein überlaufsicherer Zeitvergleich.

## K3.6 Zusammenfassung

- Der **CAN-Treiber** schreibt Frames in `can_mac.v`.
- Das **Objektverzeichnis** sind Variablen (Index/Subindex).
- Der **SDO-Server** beantwortet OD-Zugriffe (Upload/Download/Abort).
- Die **NMT-Maschine** schaltet Zustände auf Master-Kommando.
- Die **Hauptschleife** dispatcht nach COB-ID und sendet Heartbeat/TPDO.
- Ein vollständiger CANopen-Slave in ~120 Zeilen C ([E1](E1-can-canopen.md), `sim_can.sh` → 5/5).

---

*Zurück zum [Inhaltsverzeichnis](00-index.md).*
