# Kapitel 17 – Der Boot-Prozess und die Boot-Chain

Wir haben Hardware und Firmware. Aber wie kommt ein **5 MB großer Linux-Kernel** in
den Speicher und zur Ausführung, wenn das Boot-RAM nur 16 KB groß ist? Dieses
Kapitel erklärt die **Boot-Chain** – den Weg vom Einschalten bis zum Sprung in den
Kernel. Datei: `boot_linux.c`, `linux/upload-linux.py`.

## 17.1 Das Platzproblem

```
   Boot-BRAM:  16 KB   ← hier läuft die Firmware, zu klein für den Kernel
   SDRAM:       8 MB   ← hier muss der Kernel hin
   Kernel:    ~5 MB    ← passt ins SDRAM, aber wie kommt er dorthin?
```

Der Kernel liegt auf dem PC als Datei. Es gibt keinen Datenträger am Board, von dem
die Firmware ihn laden könnte (keine Festplatte). Wir brauchen also einen Weg, den
Kernel **vom PC ins SDRAM** zu bekommen.

## 17.2 Der gewählte Weg: Laden über die serielle Leitung

Die einfachste Lösung ohne neue Hardware: Die Firmware **empfängt den Kernel über
die UART** (dieselbe serielle Leitung wie die Konsole) und schreibt ihn ins SDRAM.
Kein zusätzlicher SPI-Flash-Leser nötig – nur Firmware plus ein kleines Host-Skript
auf dem PC.

📐 **Diagramm – die Boot-Chain:**

```
   PC (upload-linux.py)                Board (boot_linux.c)
   ───────────────────                 ────────────────────
   1. öffnet /dev/ttyUSB1
                                        [Reset] Firmware startet im BRAM
                        ◄── "SENDKERNEL" (Board ist bereit)
   2. sendet [Größe Kernel]
             [Größe DTB]      ──►       liest Größen
   3. sendet Kernel-Bytes     ──►       schreibt sie ins SDRAM @0x80000000
   4. sendet DTB-Bytes        ──►       schreibt DTB  @0x807F0000
                                        5. springt per mret nach S-Mode
                                           in den Kernel (a0=hartid, a1=DTB)
                        ◄── Linux-Boot-Log
```

## 17.3 Das Lade-Layout im SDRAM

Wohin im SDRAM kommt was? Eine wichtige Design-Entscheidung:
```
   0x8000_0000  ┌─────────────────────┐
                │  Linux-Kernel-Image  │  (~5 MB)
                │                      │
   ~0x8051_6000 ├─────────────────────┤
                │  freier Arbeits-RAM  │  ← für Linux (~2,9 MB)
   0x807F_0000  ├─────────────────────┤
                │  Device-Tree (DTB)   │  (797 Bytes, ganz oben)
   0x8080_0000  └─────────────────────┘  (8 MB Ende)
```
Weil unsere SBI im **BRAM** sitzt (nicht im SDRAM), ist das **gesamte** SDRAM frei
für Linux – der Kernel kommt direkt an den RAM-Anfang `0x8000_0000`. Das DTB kommt
ganz nach oben, wo der Kernel es nicht überschreibt.

## 17.4 Der Übergabe-Moment: mret in den Kernel

Nach dem Laden macht die Firmware den entscheidenden Sprung – von M-Mode (Firmware)
nach S-Mode (Kernel):
```c
// MPP = S (bei mret nach S-Mode wechseln), mepc = Kernel-Einsprung
mstatus = (mstatus & ~0x1800) | 0x0800;
mepc = 0x80000000;                 // Kernel-Image-Anfang
// Linux-Boot-Konvention: a0 = Hart-ID, a1 = Zeiger auf den DTB
register unsigned a0 asm("a0") = 0;
register unsigned a1 asm("a1") = 0x807F0000;
asm volatile("mret");              // Sprung in den Kernel!
```
Ab hier läuft der Linux-Kernel in S-Mode, und unsere SBI bedient im Hintergrund
seine `ecall`s (Konsole, Timer …). Das ist der nahtlose Übergang von „unser Code"
zu „fremder Code auf unserem Computer".

💡 **Hintergrund – die Boot-Konvention a0/a1.** RISC-V-Linux erwartet beim Sprung
in den Kernel feste Werte: `a0` = die Hart-ID (Prozessor-Nummer, bei uns 0) und
`a1` = die physische Adresse des **Device-Trees**. Der Kernel liest aus dem DTB, wie
viel RAM es gibt, welche Peripherie existiert und welche Boot-Parameter gelten. Ohne
gültigen DTB an `a1` startet der Kernel nicht.

## 17.5 Der Device-Tree (DTB)

Woher „weiß" der Kernel, wie unsere Hardware aussieht? Aus dem **Device-Tree** – ein
kompaktes Beschreibungsformat der Hardware. Unser `eigenkern.dts` sagt dem Kernel:
```dts
cpu { riscv,isa = "rv32ima"; mmu-type = "riscv,sv32"; };   // CPU-Fähigkeiten
memory@80000000 { reg = <0x80000000 0x00800000>; };        // 8 MB RAM ab 0x8000_0000
chosen { bootargs = "console=hvc0 earlycon=sbi rdinit=/init"; };  // Boot-Parameter
```
Dieser Text wird mit `dtc` (Device-Tree-Compiler) in das binäre **DTB** übersetzt,
das die Firmware ins SDRAM lädt. Mehr dazu in [Kapitel 19](19-kernel-bauen.md).

## 17.6 Zwei Fallen beim seriellen Laden

⚠️ **Falle 1 – kein FIFO, nichts senden beim Empfang.** Unser UART hat keinen
Puffer (FIFO). Würde die Firmware während des Empfangs ein Zeichen *senden* (z. B.
einen Fortschrittspunkt), blockiert sie dafür ~87 µs – und verpasst in dieser Zeit
ankommende Bytes. Ergebnis: ein korrupter Kernel. Lösung: Während des Empfangs
**absolut nichts senden**; den Fortschritt zeigt das Host-Skript.

⚠️ **Falle 2 – das SENDKERNEL-Wettrennen.** Das Board sendet „SENDKERNEL" **einmal**
beim Start. Öffnet der PC die serielle Schnittstelle einen Moment zu spät, verpasst
er diese Meldung – und beide warten ewig aufeinander. Lösung: Das Host-Skript lauscht
nur kurz und **sendet dann trotzdem** (das Board wartet ja längst auf die Daten).

## 17.7 Die Transferdauer – Geduld

5 MB über 115200 Baud (≈ 11,5 KB/s) dauern **etwa 7–8 Minuten**. Das ist der Preis
für den einfachen seriellen Weg. Schneller ginge es über SPI-Flash (den Kernel
einmal dauerhaft ins Flash schreiben und von dort laden) – das wäre der nächste
Ausbauschritt ([Kapitel 21](21-debugging-ausblick.md)).

## 17.8 Was tatsächlich funktioniert

Auf dem echten Board läuft die Boot-Chain **vollständig bis zur Übergabe**:
- Die Firmware meldet sich („NSBI bereit", „SENDKERNEL"),
- empfängt den kompletten 5-MB-Kernel + DTB fehlerfrei ins SDRAM,
- und springt nach S-Mode („Starte Linux …").

Damit ist bewiesen: Der gesamte selbst gebaute Hardware- und Firmware-Stack trägt
bis zum Kernel. Was der Kernel danach tut (und warum er aktuell noch stumm bleibt),
ist Thema von [Kapitel 21](21-debugging-ausblick.md).

## 17.9 Zusammenfassung

- Der 5-MB-Kernel passt nicht ins 16-KB-BRAM → er wird **über die UART ins SDRAM**
  geladen (kein extra Hardware nötig).
- Lade-Layout: Kernel an `0x8000_0000`, DTB ganz oben – das volle SDRAM ist frei,
  weil die SBI im BRAM sitzt.
- Die Übergabe ist ein **`mret` nach S-Mode** mit `a0`=Hart-ID, `a1`=DTB (Linux-
  Boot-Konvention).
- Der **Device-Tree** beschreibt dem Kernel die Hardware (CPU, RAM, Boot-Parameter).
- Zwei Fallen: **beim Empfang nichts senden** (kein FIFO) und das **SENDKERNEL-
  Wettrennen** (trotzdem senden).
- Der Transfer dauert ~8 Minuten; die Chain trägt am Board **bis zur Übergabe**.

Damit ist Teil III komplett. In Teil IV widmen wir uns ganz dem Betriebssystem:
Was Linux verlangt, wie man den Kernel baut, wie er bootet – und wo wir stehen.

---

*Weiter mit [Kapitel 18 – Was Linux vom System verlangt](18-linux-anforderungen.md).*
