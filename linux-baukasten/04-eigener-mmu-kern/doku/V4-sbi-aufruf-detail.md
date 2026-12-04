# Vertiefung V4 – Ein SBI-Aufruf Takt für Takt

[Kapitel 16](16-sbi.md) hat die SBI im Prinzip erklärt. Hier verfolgen wir einen
**konkreten SBI-Aufruf** – `console putchar('H')` – lückenlos vom Kernel bis zur
UART und zurück. Das verbindet Trap-Logik ([Kapitel 10](10-privilegien-csr-traps.md)),
Privilegwechsel und Firmware zu einem Gesamtbild.

## V4.1 Ausgangslage

Der Linux-Kernel läuft in **S-Mode** (virtuell, MMU an) und will das Zeichen `'H'`
auf die Konsole geben. Er nutzt den Legacy-SBI-Aufruf „console putchar":
- Funktion in `a7` = 1 (putchar),
- Zeichen in `a0` = `'H'` = 0x48.

Die M-Mode-SBI-Firmware liegt im BRAM; `mtvec` zeigt auf ihren Trap-Handler
`m_trap`, `mscratch` auf den Rettungsbereich.

## V4.2 Phase 1 – der Kernel ruft (`ecall`)

```
   Kernel (S-Mode):
     li a7, 1          # Funktion: console putchar
     li a0, 0x48       # 'H'
     ecall             # Bitte an die SBI
```
Bei `ecall` löst die **Hardware** einen Trap aus ([Kapitel 10](10-privilegien-csr-traps.md)):

| was | Wert |
|-----|------|
| `mcause` | 9 (ECALL aus S-Mode) |
| `mepc` | Adresse des `ecall` (Rücksprung-1) |
| `mstatus.MPP` | S (vorige Ebene gesichert) |
| Privileg | → M |
| `pc` | → `mtvec` (= `m_trap`) |

Ab jetzt läuft die SBI-Firmware in M-Mode.

## V4.3 Phase 2 – das Trap-Trampolin rettet den Kontext

`m_trap` (Assembler) darf keine Kernel-Register zerstören. Es tauscht zuerst mit
`mscratch` ein Arbeitsregister frei und rettet dann alles:

```
   m_trap:
     csrrw t0, mscratch, t0   # t0 = Rettungsbereich, alter t0 nach mscratch
     sw ra,0(t0) ... sw sp,64(t0)   # ra, t1..t6, a0..a7, sp sichern
     csrr t1, mscratch; sw t1,60(t0)   # auch den alten t0 sichern
     csrr t1, mcause
     li t2, 9; bne t1, t2, ...  # == 9? → SBI-Pfad
     la sp, m_stack_top         # eigenen M-Stack setzen
     call sbi_c                 # C-Dispatcher
```

💡 **Warum ein eigener M-Stack?** Der Kernel-Stackpointer (`sp`) zeigt in den
S-Mode-Speicher; die Firmware darf ihn nicht benutzen (und er wäre unter der MMU
evtl. gar nicht M-gültig). Also schaltet sie auf einen eigenen kleinen Stack im
BRAM um – ganz wie OpenSBI.

## V4.4 Phase 3 – der C-Dispatcher erledigt die Arbeit

`sbi_c` liest die geretteten Argumente und entscheidet:
```c
void sbi_c(void){
    unsigned eid = mctx[R_A7];   // = 1
    unsigned a0  = mctx[R_A0];   // = 0x48 ('H')
    if (eid == 1) {              // console putchar
        while (UART_STAT & 1) {} // warten bis Sender frei
        UART_TX = a0;            // 'H' auf die UART!
        mctx[R_A0] = 0;          // Rückgabe: ok
        return;
    }
    ...
}
```
In diesem Moment erscheint `'H'` physisch auf der seriellen Leitung – und damit im
Terminal am PC. Die Rückgabe (0 = ok) wird in den geretteten `a0` geschrieben.

## V4.5 Phase 4 – zurück zum Kernel (`mret`)

Das Trampolin stellt den Kontext wieder her, überspringt das `ecall` und kehrt
zurück:
```
     la t0, mctx
     csrr t1, mepc; addi t1,t1,4; csrw mepc, t1   # hinter das ecall
     lw ra,0(t0) ... lw sp,64(t0)                 # alle Register zurück
     lw a0,12(t0)                                 # inkl. Rückgabewert a0=0
     lw t0,60(t0)
     mret
```
`mret` ([Kapitel 10](10-privilegien-csr-traps.md)): Die Hardware stellt Privileg (→ S)
und Interrupt-Status aus `mstatus` wieder her und springt an `mepc` (hinter das
`ecall`). Der Kernel läuft weiter, als wäre nichts gewesen – nur dass `'H'` jetzt auf
der Konsole steht und `a0=0` (Erfolg) zurückkam.

## V4.6 Der ganze Ablauf auf einen Blick

```mermaid
sequenceDiagram
    participant K as Kernel (S-Mode)
    participant HW as Hardware (Trap-Logik)
    participant SBI as SBI (M-Mode)
    participant U as UART
    K->>HW: ecall (a7=1, a0='H')
    HW->>SBI: mcause=9, pc=mtvec, Priv→M
    SBI->>SBI: Kontext retten, M-Stack
    SBI->>U: UART_TX = 'H'
    U-->>SBI: (Zeichen gesendet)
    SBI->>HW: mepc+=4, mret
    HW->>K: Priv→S, pc=mepc (weiter)
```

## V4.7 Der Timer-Fall – etwas komplexer

Beim SBI-Aufruf `set_timer` passiert zusätzlich eine **Interrupt-Weiterleitung**
([Kapitel 16](16-sbi.md)): Die SBI stellt die CLINT (`mtimecmp`) und schaltet den
Maschinen-Timer frei. Wenn der *später* feuert, kommt ein **zweiter** Trap – diesmal
ein Interrupt (mcause 0x8000_0007). Der Interrupt-Pfad des Trampolins (`mt_irq`)
schaltet den Maschinen-Timer ab und setzt stattdessen das **Supervisor-Timer-Bit
(STIP)** für den Kernel. Dank Delegation ([Kapitel 10](10-privilegien-csr-traps.md))
bekommt der Kernel daraufhin einen sauberen Supervisor-Timer-Interrupt – als käme er
direkt von der Hardware.

## V4.8 Warum das die Konsole „treiberlos" macht

Der entscheidende Punkt: Der Kernel ruft nur `ecall` mit `a7=1` – er muss **nichts**
über unseren konkreten UART wissen. Die ganze Hardware-Kenntnis (die UART-Adresse,
das Busy-Bit) steckt in der SBI. Mit `earlycon=sbi`/`hvc0` läuft so Linux' komplette
Konsole über diesen einen Mechanismus – und unser selbst gebauter UART braucht
keinen Linux-Treiber ([Kapitel 18](18-linux-anforderungen.md)).

## V4.9 Zusammenfassung

- Ein SBI-Aufruf ist ein **`ecall`** (Trap, mcause 9): Hardware wechselt nach M,
  springt zu `mtvec`.
- Das **Trampolin** rettet den Kontext und schaltet auf einen **eigenen M-Stack**.
- Der **C-Dispatcher** erledigt die Aufgabe (hier: `'H'` auf die UART), setzt die
  Rückgabe.
- **`mret`** stellt Privileg/Status wieder her und kehrt hinter das `ecall` zurück.
- Der **Timer-Fall** leitet zusätzlich den Maschinen- als Supervisor-Timer weiter.
- Dieser Mechanismus macht die **Konsole treiberlos** – der Kern dieses Projekts.

---

*Zurück zum [Inhaltsverzeichnis](00-index.md).*
