# Kapitel 20 – Der Linux-Boot-Vorgang von innen

Wir haben den Kernel gebaut und ins SDRAM geladen. Aber was passiert *innen*, wenn
der Kernel die Kontrolle bekommt? Dieses Kapitel verfolgt den Boot-Vorgang Schritt
für Schritt – von der ersten Instruktion bis zum ersten Nutzerprogramm. Dieses
Wissen ist entscheidend, um den aktuellen Debug-Stand ([Kapitel 21](21-debugging-ausblick.md))
zu verstehen.

## 20.1 Das Image-Format: der Header

Ein RISC-V-Linux-`Image` beginnt **nicht** mit normalem Code, sondern mit einem
festen **Header**. Die ersten Bytes sehen so aus:

```
   Offset  Inhalt
   0x00    code0   – ein Sprungbefehl (überspringt den Header)
   0x04    code1
   0x08    text_offset (64 Bit) – wo im RAM das Image liegen soll (meist 2 MB!)
   0x10    image_size
   0x18    flags
   ...     version, magic ("RISCV"), ...
```

💡 **Hintergrund – `text_offset` = 2 MB.** Dieses Feld sagt dem Bootloader: „Lade
mich an **RAM-Basis + text_offset**." Bei RISC-V ist das meist **2 MB**. Lädt man
das Image an die falsche Stelle (z. B. direkt an die RAM-Basis), verrechnet sich der
Kernel später bei der RAM-Erkennung – mit fatalen Folgen beim MMU-Umschalten. Genau
das war unsere „letzte Meile" (Kapitel 21).

Der erste Befehl (`code0`) ist ein Sprung über den Header zum echten Startcode.

## 20.2 Phase 1 – `head.S`: die nackte Startsequenz

Der echte Einstieg ist in Assembler (`arch/riscv/kernel/head.S`). Er läuft in
**S-Mode, mit ausgeschalteter MMU** (physisch) und tut der Reihe nach:

1. **Register sichern:** `a0` = Hart-ID, `a1` = DTB-Zeiger (unsere Boot-Konvention
   aus [Kapitel 17](17-boot-chain.md)) werden gemerkt.
2. **Früher Trap-Vektor:** ein minimaler `stvec`, damit frühe Fehler nicht ins
   Nirwana springen.
3. **BSS nullen**, Stack setzen.
4. **Frühe Seitentabellen bauen** (`setup_vm`): Der Kernel richtet die Abbildung
   ein, die ihn von seiner **virtuellen** Adresse (`PAGE_OFFSET`, bei rv32
   0xC000_0000) auf seine **physische** Lage abbildet – plus eine **Identitäts-
   Abbildung** (physisch = physisch) als „Trampolin".
5. **MMU einschalten** (`relocate_enable_mmu`): `satp` wird gesetzt, ein
   `sfence.vma` ausgeführt – ab jetzt ist **virtueller Speicher aktiv**.
6. **Sprung in den virtuellen Adressraum** und weiter zu `start_kernel` in C.

📐 **Diagramm – der kritische MMU-Umschalt-Moment:**

```
   vorher (physisch):   PC = 0x8020_00XX   ─┐
                                            │ satp setzen + sfence.vma
   Trampolin-Map:       0x8020_0000 → 0x8020_0000 (identisch)  ← hält den PC gültig
   Kernel-Map:          0xC000_0000 → 0x8020_0000 (virtuell)
                                            │
   nachher (virtuell):  Sprung zu 0xC000_00XX ─┘
```

⚠️ **Genau hier lag unser Fehler.** Stimmt die Ladeadresse nicht mit dem
`text_offset` überein, baut der Kernel diese Abbildungen falsch auf. Beim Einschalten
der MMU ist dann der physische PC **nicht** abgebildet → ein **Instruction Page
Fault (mcause 12)**, nur ~150 Bytes nach dem Start. Dieses Symptom, von unserer
SBI-Diagnose sichtbar gemacht, führte direkt zur Ursache ([Kapitel 21](21-debugging-ausblick.md)).

## 20.3 Phase 2 – `start_kernel`: die C-Welt erwacht

Ist die MMU an und läuft der Kernel virtuell, beginnt die große C-Funktion
`start_kernel()`. Sie initialisiert in fester Reihenfolge u. a.:

1. **`setup_arch`:** liest den **Device-Tree** (von `a1`), erfährt daraus die
   RAM-Größe (unser `memory@80000000`, 8 MB) und die Boot-Parameter
   (`console=hvc0 earlycon=sbi …`). Hier wird auch die **earlycon**-Konsole
   aktiviert – ab jetzt *sollten* die ersten Zeichen über unsere SBI erscheinen.
2. **Speicherverwaltung:** `mem_init` richtet den Seiten-Allokator ein, zählt den
   freien RAM. Hier entscheidet sich, ob die ~2,9 MB reichen.
3. **Scheduler, Timer:** der Zeitgeber wird eingerichtet (über unsere SBI
   `set_timer`).
4. **Treiber initialisieren**, Dateisysteme, das **initramfs** entpacken.
5. **`rest_init`:** erzeugt den ersten Prozess und ruft am Ende `/init` auf.

📐 **Diagramm – der Boot von außen betrachtet:**

```mermaid
graph TD
  H["head.S (physisch)"] --> V["MMU an → virtuell"]
  V --> SA["setup_arch:<br/>DTB lesen, earlycon=sbi"]
  SA --> MM["mem_init:<br/>RAM zählen (8 MB)"]
  MM --> SCH["Scheduler + Timer (SBI)"]
  SCH --> IR["initramfs entpacken"]
  IR --> INIT["/init starten (User-Mode)"]
  INIT --> OK["Linux läuft!"]
```

## 20.4 Phase 3 – vom Kernel zum ersten Programm

Ganz am Ende springt der Kernel in den **User-Mode (U)** und führt `/init` aus.
`/init` ist unser winziges statisches Programm ([Kapitel 19](19-kernel-bauen.md)):
Es macht einen `write`-Syscall (der über den Kernel zur SBI-Konsole wird) und gibt
sein Lebenszeichen aus. Wenn **dieser** Text erscheint, ist Linux vollständig
gebootet – vom nackten FPGA bis zum laufenden Userspace-Prozess.

## 20.5 Was man im Boot-Log erwartet

Ein erfolgreicher Boot zeigt über die SBI-Konsole etwa:
```
   [    0.000000] Linux version 6.6.52 ...
   [    0.000000] Machine model: NanoSipeed Tang Nano 20K (eigener RV32IMA-Kern)
   [    0.000000] earlycon: sbi0 ... 
   [    0.000000] Zone ranges: ...
   [    0.000000] Memory: ... available
   ...
   [    x.xxxxxx] Run /init as init process
   ======================================
     Eigener RISC-V (RV32IMA+Sv32) bootet
     Linux -> /init laeuft im User-Mode!
   ======================================
```
Die erste Zeile („Linux version") ist der Meilenstein: Sobald sie erscheint, läuft
der Kernel und redet über *unsere* SBI. Alles davor (head.S, MMU-Umschaltung) muss
dann fehlerfrei gelaufen sein.

## 20.6 Warum der Boot langsam ist

Bei 27 MHz **ohne Caches** ist jeder Speicherzugriff „teuer" (das SDRAM öffnet jede
Zeile neu, [Kapitel 13](13-sdram.md)), und die MMU läuft bei jedem Zugriff die
Seitentabellen ab ([Kapitel 11](11-mmu-sv32.md), kein TLB). Der Kernel führt beim
Boot Millionen Instruktionen aus – das dauert **Minuten**, nicht Sekunden. Geduld ist
Teil des Experiments.

## 20.7 Zusammenfassung

- Das `Image` beginnt mit einem **Header** samt **`text_offset` (meist 2 MB)** –
  die Ladeadresse muss stimmen.
- **Phase 1 (`head.S`, physisch):** Register sichern, Seitentabellen bauen,
  **MMU einschalten** (der kritische Umschalt-Moment), in den virtuellen Raum
  springen.
- **Phase 2 (`start_kernel`, virtuell):** DTB lesen (**earlycon=sbi**!), RAM zählen,
  Scheduler/Timer (SBI), initramfs entpacken.
- **Phase 3:** `/init` im User-Mode – das Lebenszeichen.
- Die **erste „Linux version"-Zeile** ist der Beweis, dass head.S + MMU-Umschaltung
  geklappt haben.
- Der Boot ist **langsam** (27 MHz, keine Caches, kein TLB).

Damit ist klar, wie Linux innen bootet – und wo unsere Reise aktuell steht. Das
letzte Kapitel fasst den Debug-Stand und den Ausblick zusammen.

---

*Weiter mit [Kapitel 21 – Debugging, Grenzen und Ausblick](21-debugging-ausblick.md).*
