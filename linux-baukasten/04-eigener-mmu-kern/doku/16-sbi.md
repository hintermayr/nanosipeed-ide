# Kapitel 16 – SBI: die Firmware-Schnittstelle (M8 / M9b.4)

Zwischen unserer Hardware und dem Linux-Kernel sitzt eine **Firmware** – das
Gegenstück zum BIOS/UEFI eines PCs. Bei RISC-V heißt diese Schicht **SBI**
(Supervisor Binary Interface). Dieses Kapitel erklärt, was die SBI ist, warum man
sie braucht und wie wir eine **eigene** geschrieben haben. Dateien: `test_m8.c`,
`test_sbi_linux.c`, `boot_linux.c`.

## 16.1 Warum überhaupt eine Firmware-Schicht?

Der Linux-Kernel läuft in **S-Mode** ([Kapitel 10](10-privilegien-csr-traps.md)).
Manches darf aber nur **M-Mode**: den Maschinen-Timer stellen, das System
herunterfahren, hardwarenahe Dinge. Statt dem Kernel M-Rechte zu geben (unsicher
und unportabel), gibt es eine dünne M-Mode-Firmware, die solche Dienste anbietet.
Der Kernel *bittet* sie darum – per `ecall`. Diese Dienste-Schnittstelle **ist** die
SBI.

```
   ┌───────────────┐   ecall (Bitte)    ┌──────────────────┐
   │ Linux (S-Mode)│ ─────────────────► │ SBI-Firmware (M)  │
   │               │ ◄───────────────── │ erledigt + Antwort│
   └───────────────┘   Rückgabe          └──────────────────┘
```

Das Standard-Produkt dafür heißt **OpenSBI**. Wir haben eine **eigene, schlanke
SBI** geschrieben, die dieselben Aufrufe beherrscht – aus Lernzweck und weil sie
ohne externe Abhängigkeiten auskommt.

## 16.2 Wie ein SBI-Aufruf abläuft

Der Mechanismus nutzt genau die Trap-Logik aus [Kapitel 10](10-privilegien-csr-traps.md):

1. Der Kernel legt Argumente in Register (`a0`, `a1`, …) und die gewünschte
   Funktion in `a7`/`a6`, dann führt er **`ecall`** aus.
2. Die Hardware löst einen Trap aus (`mcause = 9`, „ECALL aus S") und springt in
   den M-Trap-Handler (`mtvec`).
3. Der Handler (unsere SBI) liest `a7`/`a6`, erledigt die Aufgabe, legt das Ergebnis
   in `a0`/`a1`, erhöht `mepc` um 4 (hinter das `ecall`) und kehrt mit `mret` zurück.
4. Der Kernel läuft weiter, als wäre `ecall` eine normale Funktion gewesen.

📐 **Diagramm – ein SBI-Aufruf (console putchar):**

```
   Kernel:  a0='H', a7=1, ecall  ──► [Trap, mcause=9]
                                        │
   SBI:     liest a7=1 → "putchar"      ▼
            schreibt 'H' auf UART-Register
            a0=0 (ok), mepc+=4, mret
                                        │
   Kernel:  läuft weiter ◄──────────────┘   (auf dem UART erscheint 'H')
```

## 16.3 Der Trap-Handler mit vollem Kontext

Ein echter SBI-Handler muss **alle** Register des Kernels unangetastet lassen (bis
auf die Rückgabe). Darum rettet er beim Eintritt den kompletten Kontext und stellt
ihn beim Verlassen wieder her. Außerdem braucht er einen **eigenen M-Mode-Stack**
(den Stack des Kernels darf er nicht benutzen). Das Grundgerüst (Assembler-
Trampolin):

```
   m_trap:
     csrrw t0, mscratch, t0     # t0 zeigt jetzt auf den Rettungsbereich
     sw ra,0(t0) ... sw sp,64(t0)   # alle Register retten
     csrr t1, mcause
     bltz t1, interrupt_pfad        # Interrupt? → anders behandeln
     li t2, 9; bne t1, t2, fault    # keine ecall-9 → unerwartet (Diagnose)
     la sp, m_stack_top             # eigener M-Stack
     call sbi_c                     # die eigentliche Arbeit in C
     csrr t1, mepc; addi t1,t1,4; csrw mepc, t1   # hinter das ecall
     lw ... (alle Register zurück) ... ; mret
```

Die eigentliche Fallunterscheidung steckt bequem in **C** (`sbi_c`): Sie liest die
geretteten Argumente aus dem Rettungsbereich und entscheidet.

## 16.4 Welche Dienste unsere SBI anbietet

Linux ruft beim Booten eine überschaubare Menge SBI-Funktionen. Unsere SBI kann:

| Dienst | Was er tut |
|--------|------------|
| **console putchar** | ein Zeichen auf die UART (die **Konsole**!) |
| **console getchar** | ein Zeichen von der UART lesen |
| **set_timer** | den Maschinen-Timer stellen (für den Scheduler) |
| **Base/Probe** | Version melden, „kannst du Funktion X?" beantworten |
| **HSM** | Hart-Status („dieser Kern läuft") |
| **RFENCE** | TLB/Fence (bei einem Kern ein lokales `sfence.vma`) |
| **SRST** | System herunterfahren/neustarten |

💡 **Hintergrund – der Konsolen-Trick.** Linux kann über `earlycon=sbi` und `hvc0`
seine **komplette Konsole** über die SBI laufen lassen: Jedes Zeichen geht per
`ecall` an unsere SBI, die es auf die UART legt. Der entscheidende Vorteil: Unser
*selbst gebauter* UART braucht **keinen** Linux-Treiber – Linux „sieht" nur die
SBI-Konsole. Das macht den Konsolen-Teil des Linux-Boots überhaupt erst machbar.

## 16.5 Der Timer-Trick: M→S-Weiterleitung

Der Kernel will einen **Supervisor**-Timer, aber den Maschinen-Timer darf nur M
stellen. Unsere SBI überbrückt das:
1. Kernel ruft `set_timer(zeitpunkt)`.
2. SBI stellt die CLINT (`mtimecmp`) und schaltet den Maschinen-Timer-Interrupt frei.
3. Wenn der Maschinen-Timer feuert, fängt ihn die SBI (in M), schaltet ihn ab und
   **setzt stattdessen das Supervisor-Timer-Bit (`STIP`)** für den Kernel.
4. Dank Delegation ([Kapitel 10](10-privilegien-csr-traps.md)) bekommt der Kernel
   einen sauberen Supervisor-Timer-Interrupt – als käme er direkt von der Hardware.

## 16.6 Legacy vs. v0.2 – zwei SBI-Generationen

Die SBI-Spezifikation gibt es in zwei Stilen, und Linux nutzt beide:
- **Legacy (v0.1):** einfache Aufrufe, Funktion in `a7` (putchar=1, getchar=2,
  set_timer=0, shutdown=8).
- **v0.2+:** strukturierte „Extensions" mit `a7`=Extension-ID und `a6`=Funktions-ID,
  Rückgabe als `{Fehlercode, Wert}`. Dazu gehören Base (Versionsabfrage, Probe),
  TIME (Timer), HSM, SRST u. a.

Unsere Linux-taugliche SBI (`test_sbi_linux.c`, `boot_linux.c`) beherrscht **beide**:
Legacy-Konsole fürs früheste Booten (earlycon), plus die v0.2-Extensions, die der
Kernel danach abfragt.

## 16.7 Verifikation: selbstprüfend unter MMU

Die SBI lässt sich elegant selbst prüfen: Ein kleiner **S-Mode-Testkern** (der den
Linux-Kernel simuliert) läuft **unter eingeschalteter Sv32-MMU** und ruft alle
SBI-Funktionen auf – und prüft die Rückgaben:
- Versionsabfrage liefert „0.2",
- „kannst du TIME/HSM?" liefert „ja",
- die MMU-Übersetzung stimmt,
- ein per SBI gestellter Timer löst den Supervisor-Timer-Interrupt aus.

Ergebnis: **8/8** (`sim_sbi_linux.sh`). Damit ist bewiesen: Unsere SBI stellt genau
die Umgebung bereit, in der ein Linux-Kernel laufen würde – komplett aus Eigencode.

🔧 **Praxis:**
```bash
./sim_m8.sh         # Mini-SBI: M→S + Timer-Weiterleitung
./sim_sbi_linux.sh  # Linux-taugliche SBI → PASS 8/8
```

## 16.8 Zusammenfassung

- Die **SBI** ist die M-Mode-Firmware, die der Linux-Kernel (S-Mode) per **`ecall`**
  um Dienste bittet – das „BIOS" von RISC-V.
- Ein SBI-Aufruf ist ein **Trap** (`mcause=9`): retten → in C entscheiden → Antwort
  → `mret`.
- Der Handler nutzt einen **eigenen M-Stack** und **vollen Kontext**-Erhalt.
- Dienste: **Konsole** (der Treiber-freie Konsolen-Trick!), **Timer** (mit M→S-
  Weiterleitung), Base/Probe, HSM, RFENCE, SRST.
- Unsere SBI kann **Legacy und v0.2** – beides nutzt Linux.
- Verifiziert **selbstprüfend unter MMU: 8/8**.

Jetzt haben wir Hardware *und* Firmware. Im nächsten Kapitel sehen wir, wie das
System startet und den Linux-Kernel überhaupt in den Speicher bekommt – die
**Boot-Chain**.

---

*Weiter mit [Kapitel 17 – Der Boot-Prozess und die Boot-Chain](17-boot-chain.md).*
