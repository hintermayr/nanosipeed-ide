# Eine kurze Einführung in Linux

In Band 1 haben wir einen Prozessor gebaut: von der Logik eines Transistors über
Gatter, Flipflops und den Datenpfad bis zu einem vollständigen RISC-V-Kern mit
Speicherverwaltung. Am Ende von Band 1 lief auf dem Tang Nano 20K ein echter
RV32IMA-Prozessor mit SDRAM, Timer und Interrupt-Controller – aber er führte nur
*ein* Programm aus, das wir ihm direkt in den Speicher legten.

Band 2 macht aus diesem nackten Prozessor einen **Computer im eigentlichen Sinn**:
eine Maschine, auf der *viele* Programme gleichzeitig laufen, die ein Dateisystem
hat, auf Eingaben reagiert und sich wie ein kleiner Unix-Rechner bedienen lässt.
Das Werkzeug dafür heißt **Betriebssystem**, und wir portieren das bekannteste
überhaupt: **Linux**.

Bevor wir das tun, lohnt ein Schritt zurück. Dieses einleitende Kapitel erklärt
in Ruhe, *was* ein Betriebssystem eigentlich ist, *welche* Aufgaben es erledigt
und *warum* Linux sich auf eine so kleine, selbst gebaute Maschine überhaupt
bringen lässt. Wer schon weiß, was ein Kernel ist, kann es überspringen – aber
die Begriffe aus diesem Kapitel tauchen im ganzen Band wieder auf.

---

## 0.1 Was ist ein Betriebssystem?

Stellen wir uns den Prozessor aus Band 1 ohne jede Software vor. Er kann Befehle
ausführen, Speicher lesen und schreiben, über den UART ein Zeichen senden. Will
man darauf etwas Nützliches tun, muss *jedes* Programm selbst wissen: wo liegt
freier Speicher? wie spricht man den UART an? was passiert, wenn zwei Dinge
gleichzeitig laufen sollen? Jedes Programm müsste die gesamte Hardware von Grund
auf selbst bedienen – und zwei Programme könnten sich nicht vertragen, weil keines
vom anderen weiß.

Genau dieses Chaos löst ein **Betriebssystem** (engl. *operating system*, OS). Es
ist die Schicht Software zwischen der nackten Hardware und den Anwendungen. Seine
zwei Grundaufgaben lassen sich in zwei Worten fassen:

- **Multiplexing** – die eine physische Maschine so aufteilen, dass viele
  Programme sie *gleichzeitig* zu benutzen scheinen (die eine CPU, der eine
  Speicher, das eine UART werden geteilt).
- **Abstraktion** – die krude Hardware hinter sauberen, einheitlichen Schnittstellen
  verstecken. Ein Programm schreibt in eine *Datei* und muss nicht wissen, ob
  dahinter eine SD-Karte, eine Festplatte oder der Arbeitsspeicher steckt.

```mermaid
flowchart TB
    subgraph U["Userland · unprivilegiert"]
        A1["Programm A · Shell"]
        A2["Programm B · Editor"]
        A3["Programm C · Miner"]
    end
    subgraph K["Kernel · privilegiert"]
        KS["Scheduler · Speicher · Dateisystem · Treiber"]
    end
    subgraph H["Hardware"]
        HW["CPU · RAM · UART · SD-Karte · Timer"]
    end
    A1 -->|Systemaufruf| KS
    A2 -->|Systemaufruf| KS
    A3 -->|Systemaufruf| KS
    KS --> HW
```

Die Grafik zeigt schon die wichtigste Grenze jedes Betriebssystems: die zwischen
**Kernel** und **Userland**.

### Kernel und Userland – zwei Welten

Der **Kernel** ist der Kern des Betriebssystems. Er läuft mit vollen Rechten,
sieht die ganze Hardware und darf alles. Er verwaltet den Speicher, teilt die
CPU-Zeit zu, spricht die Geräte an.

Das **Userland** sind alle normalen Programme: die Shell, Editoren, unser
Bitcoin-Miner, später vielleicht ein Webserver. Sie laufen **unprivilegiert** –
sie dürfen die Hardware *nicht* direkt anfassen. Wollen sie etwas vom System
(eine Datei öffnen, ein Zeichen ausgeben, mehr Speicher), müssen sie den Kernel
höflich darum **bitten**. Dieser kontrollierte Übergang heißt **Systemaufruf**
(engl. *system call*, kurz *syscall*) – mehr dazu in Abschnitt 0.3.

Warum diese strikte Trennung? Aus zwei Gründen: **Schutz** (ein abstürzendes oder
bösartiges Programm darf nicht den ganzen Rechner mitreißen) und **Ordnung** (nur
eine Instanz – der Kernel – entscheidet, wer wann die Hardware bekommt).

### Das kennen wir schon: die Privileg-Ebenen aus Band 1

Diese Trennung ist keine reine Software-Idee – sie ist **in der Hardware
verdrahtet**. In Band 1 haben wir in Meilenstein M4 die RISC-V-Privileg-Ebenen in
unseren Kern eingebaut:

| Ebene | Name | Wer läuft hier | Rechte |
|-------|------|----------------|--------|
| **M** | Machine | Firmware (unser SBI) | alle, auch Hardware-Setup |
| **S** | Supervisor | der Linux-Kernel | darf MMU, Geräte, Traps |
| **U** | User | normale Programme | nur das Nötigste |

Der Linux-Kernel läuft also in **S-Mode**, die Programme in **U-Mode**. Versucht
ein U-Mode-Programm einen privilegierten Befehl, löst die *Hardware* eine
Ausnahme (*Trap*) aus und übergibt an den Kernel. Das Betriebssystem-Konzept
„Kernel vs. Userland" ist damit exakt die Hardware-Grenze, die wir selbst in
Silizium (bzw. ins FPGA) gegossen haben. Das ist einer der Gründe, warum man die
Privileg-Ebenen überhaupt braucht: ohne sie gäbe es keinen durchsetzbaren Schutz.

---

## 0.2 Die Kernaufgaben eines Kernels

Was genau tut dieser Kernel nun? Vier große Aufgabenfelder – und für jedes haben
wir in Band 1 schon die Hardware-Bausteine gelegt.

### Prozesse und Scheduling – die CPU in Zeitscheiben

Ein **Prozess** ist ein laufendes Programm samt seinem Zustand (Register,
Speicher, offene Dateien). Auf unserem Einkern-Prozessor kann zu *einem* Zeitpunkt
nur *ein* Prozess rechnen. Dass trotzdem viele gleichzeitig zu laufen scheinen,
ist eine Illusion, die der **Scheduler** erzeugt: Er lässt Prozess A ein paar
Millisekunden rechnen, friert ihn ein (sichert seine Register), taut Prozess B
auf, lässt den rechnen, und so weiter – dutzende Male pro Sekunde.

Den Takt dafür liefert der **Timer-Interrupt**: In Band 1 (M6) haben wir den CLINT
gebaut, der regelmäßig einen Timer-Interrupt auslöst. Jeder solche Interrupt ist
für den Scheduler die Gelegenheit, den Prozess zu wechseln. Dieses Umschalten
heißt **Kontextwechsel** – genau das, was unser kleiner Mini-Kernel aus Band 1
(`ctx.S`) schon von Hand vorgeführt hat, nur dass Linux es tausendfach komplexer
und fairer macht.

### Virtueller Speicher – jeder Prozess allein im Haus

Die zweite große Aufgabe: Jeder Prozess soll glauben, der Speicher gehöre ihm
allein, von Adresse 0 an. In Wahrheit teilen sich alle Prozesse denselben
physischen RAM. Die Brücke zwischen der **virtuellen** Adresse, die ein Programm
sieht, und der **physischen** Adresse im echten Speicher schlägt die **MMU**
(Memory Management Unit) mithilfe von **Seitentabellen**.

```mermaid
flowchart LR
    subgraph P["virtuelle Sicht"]
        VA["Prozess sieht · Adresse 0x1000"]
    end
    subgraph M["MMU · Sv32-Seitentabellen"]
        W["Page-Table-Walk · VPN1 dann VPN0"]
    end
    subgraph R["physischer RAM"]
        PA["liegt wirklich bei · 0x80231000"]
    end
    VA --> W
    W --> PA
```

Das ist kein abstraktes Konzept mehr: Es ist unsere **Sv32-MMU** aus Band 1 (M5),
Bit für Bit. Der Kernel baut für jeden Prozess einen eigenen Satz Seitentabellen
und setzt beim Umschalten das Register `satp` um. Dadurch ist der Speicher eines
Prozesses für andere **unsichtbar** – der Schutz, den das Betriebssystem
verspricht, wird von unserer Hardware durchgesetzt. Weil jeder Speicherzugriff
durch diese Übersetzung muss, war sie auch der große Tempofresser, dem wir später
([Kapitel 24](24-tempo-tlb-takt.md)) mit einem TLB zu Leibe rücken.

### Dateisysteme und das VFS – alles ist eine Datei

Die dritte Aufgabe: dauerhafte Daten ordnen. Ein **Dateisystem** legt fest, wie
aus den rohen Sektoren eines Speichermediums Dateien und Verzeichnisse mit Namen
werden (FAT, ext4, …). Linux legt über alle Dateisysteme eine gemeinsame Schicht,
das **VFS** (*Virtual File System*): Ein Programm ruft immer dieselben Operationen
auf – `open`, `read`, `write`, `close` – egal, ob dahinter eine SD-Karte mit FAT
oder eine RAM-Disk steckt.

Berühmt ist das Unix-Motto *„everything is a file"*: Nicht nur Dateien, auch
Geräte (`/dev/...`), Kernel-Zustände (`/proc/...`) und Konfiguration
(`/sys/...`) erscheinen als Dateien im selben Baum. Wir werden das live sehen,
wenn unsere Shell `/proc/cpuinfo` ausliest oder die microSD unter `/mnt`
einhängt.

### Treiber und Geräte – die Hardware ansprechen

Die vierte Aufgabe: mit konkreter Hardware reden. Dafür hat der Kernel **Treiber**
– kleine Module, die genau wissen, wie man ein bestimmtes Gerät bedient. Ein
UART-Treiber kennt die Register des UART; ein Blocktreiber kennt die Register des
SD-Controllers. Über den Treiber wird die Hardware dann als sauberes VFS-Objekt
sichtbar (z. B. als Blockgerät `/dev/nsd`). Unseren *eigenen* ersten solchen
Treiber bauen wir später für den selbst gebauten SD-Controller.

---

## 0.3 Systemaufrufe – die Tür in den Kernel

Wir haben gesagt: Userland-Programme dürfen die Hardware nicht direkt anfassen,
sie müssen den Kernel bitten. Diese Bitte ist der **Systemaufruf**. Technisch ist
er ein bewusst ausgelöster, kontrollierter Sprung vom unprivilegierten U-Mode in
den privilegierten S-Mode.

Auf RISC-V geschieht das mit dem Befehl **`ecall`** (*environment call*). Das
Programm legt die gewünschte Funktion und ihre Argumente in Register, führt
`ecall` aus – und die Hardware springt in den Trap-Handler des Kernels. Der
Kernel erledigt die Bitte (prüft Rechte, tut die Arbeit), legt das Ergebnis in ein
Register und kehrt mit `sret` zurück.

```mermaid
sequenceDiagram
    participant P as Programm · U-Mode
    participant K as Kernel · S-Mode
    participant HW as Hardware
    P->>P: Nummer und Argumente in Register a7 a0..a5
    P->>K: ecall · Trap nach S-Mode
    K->>K: Rechte pruefen · Aufruf ausfuehren
    K->>HW: Gerät bedienen falls nötig
    HW-->>K: Ergebnis
    K-->>P: Rückgabewert in a0 · sret
    P->>P: läuft normal weiter
```

Das ist keine Theorie: Unser winziges `/init` und die Shell `nsh.c` rufen Linux
**genau so** auf – mit rohen `ecall`-Syscalls, ohne C-Bibliothek. Die Nummern
stehen direkt im Code, etwa `write = 64`, `read = 63`, `openat = 56`,
`mount = 40`. Jede Zeile unserer Shell, die ein Zeichen ausgibt oder eine Datei
öffnet, ist ein Systemaufruf über diese Tür.

Zur Einordnung: Dieselbe Mechanik haben wir eine Ebene *tiefer* schon gebaut. Das
**SBI** ([Kapitel 16](16-sbi.md)) ist der Systemaufruf-Mechanismus vom
S-Mode-Kernel in die M-Mode-Firmware – ebenfalls per `ecall`, nur eine
Privileg-Ebene höher. Das Muster „per ecall eine Ebene höher um einen Dienst
bitten" zieht sich durch das ganze System.

---

## 0.4 Der Boot-Vorgang – vom Einschalten zur Shell

Wie kommt dieses ganze Gebäude beim Einschalten zustande? In einer festen Kette,
bei der jede Stufe die nächste lädt und ihr die Kontrolle übergibt.

```mermaid
flowchart TB
    S0["Einschalten · Reset"]
    S1["Firmware · M-Mode · unser SBI im BRAM"]
    S2["Kernel · S-Mode · Linux initialisiert sich"]
    S3["/init · erstes Userland-Programm · PID 1"]
    S4["Shell · nanosipeed:/#"]
    S0 --> S1
    S1 --> S2
    S2 --> S3
    S3 --> S4
```

1. **Firmware (M-Mode).** Direkt nach dem Reset läuft unser SBI im Boot-BRAM. Es
   richtet die Maschine ein, lädt das Kernel-Image (von SD-Karte oder über UART)
   in den SDRAM und springt per `mret` in den S-Mode.
2. **Kernel (S-Mode).** Linux initialisiert sich: Speicher, MMU, Treiber, die
   Konsole. Am Ende sucht es sein erstes Programm.
3. **/init (PID 1).** Das allererste Userland-Programm. Bei uns ist es ein winziges
   selbst geschriebenes Programm, das die Grundgerüste einhängt und die Shell
   startet. Es ist der Urvater aller weiteren Prozesse.
4. **Shell.** Ab hier kann ein Mensch Befehle tippen. Der Rechner ist „oben".

Diese Kette ist der rote Faden von Band 2. Jede Stufe bekommt ihr eigenes
Kapitel.

---

## 0.5 Und jetzt speziell: Linux

So weit die allgemeine Theorie – sie gilt für jedes Betriebssystem. Warum nun
ausgerechnet **Linux**?

### Ein kurzer Blick in die Geschichte

1991 veröffentlichte der finnische Student **Linus Torvalds** einen Hobby-Kernel
für seinen PC und bat im Usenet um Mitstreiter. Aus diesem „won't be big and
professional" wurde über drei Jahrzehnte das wohl am weitesten verbreitete Stück
Software der Welt: Linux treibt heute Supercomputer, fast alle Internet-Server,
jedes Android-Telefon, Router, Autos, Kühlschränke – und, wie dieses Buch zeigt,
auch einen selbst gebauten Prozessor auf einem 20-Euro-FPGA.

Entscheidend ist die **Lizenz**: Linux steht unter der **GPL** (*General Public
License*). Der Quelltext ist frei verfügbar, darf verändert und weitergegeben
werden. Nur deshalb können wir den Kernel überhaupt in die Hand nehmen, ihn für
unseren eigenen Kern konfigurieren und selbst übersetzen – was in Band 2 passiert.

### Ein monolithischer Kernel mit Modulen

Linux ist ein **monolithischer Kernel**: Scheduler, Speicherverwaltung,
Dateisysteme und Treiber laufen alle gemeinsam im privilegierten S-Mode, in einem
Adressraum. (Der Gegenentwurf, der *Mikrokernel*, lagert möglichst viel ins
Userland aus – Linux ging bewusst den anderen Weg, der schneller, aber
„größer" ist.)

Damit dieser Monolith nicht für jede Hardware riesig wird, ist er **modular**:
Treiber und Funktionen lassen sich als **ladbare Module** (*kernel modules*) zur
Laufzeit hinzufügen oder weglassen. Vor allem aber lässt sich Linux über eine
**Konfiguration** (`.config`) auf das Nötigste eindampfen – und genau das brauchen
wir, denn in unsere 8 MB RAM passt kein vollständiges Linux. Welche Schalter wir
umlegen, zeigt [Kapitel 19](19-kernel-bauen.md).

### Die enorme Portierbarkeit

Linux läuft auf dutzenden **Prozessor-Architekturen**: x86 und x86-64 (PC),
ARM (Handys), MIPS, PowerPC, SPARC – und seit einigen Jahren **RISC-V**. Der
Kern-Code ist architekturunabhängig geschrieben; alles Maschinenspezifische steckt
in einem eigenen Verzeichnis (`arch/`). Für RISC-V liegt dort `arch/riscv/`.

Diese saubere Trennung ist der Grund, warum unser Vorhaben überhaupt aussichtsreich
ist. Wir müssen Linux nicht neu erfinden – wir müssen „nur" dafür sorgen, dass
unsere Maschine aussieht wie das, was der RISC-V-Zweig von Linux erwartet:

```mermaid
flowchart LR
    subgraph L["Linux-Kernel"]
        AI["architekturunabhängig · Scheduler · VFS · Speicher"]
        AR["arch/riscv · maschinenspezifisch"]
    end
    subgraph Uns["unser selbst gebautes System"]
        C["RV32IMA-Kern · S und U · Sv32-MMU"]
        F["SBI-Firmware · M-Mode"]
        D["Device Tree · beschreibt die Hardware"]
    end
    AI --- AR
    AR --> C
    AR --> F
    AR --> D
```

Konkret verlangt der RISC-V-Linux-Zweig: die Befehlssatz-Erweiterungen **M** und
**A**, die Privileg-Ebenen **S** und **U**, eine **Sv32-MMU**, einen **Timer**,
eine Firmware-Schnittstelle (**SBI**) und eine Beschreibung der Hardware (den
**Device Tree**). Jedes einzelne dieser Teile haben wir in Band 1 gebaut oder
bauen es in Band 2. Die Checkliste dazu ist [Kapitel 18](18-linux-anforderungen.md).

---

## 0.6 Der Fahrplan von Band 2

Damit ist der Bogen gespannt. Alle abstrakten Begriffe dieses Kapitels – Kernel,
Userland, Syscall, Scheduler, virtueller Speicher, Dateisystem, Treiber, Boot –
werden in Band 2 zu laufendem Code auf unserem eigenen Prozessor:

| Kapitel | Thema | Welches OS-Konzept |
|---------|-------|--------------------|
| [16](16-sbi.md) | SBI-Firmware | der Systemaufruf eine Ebene tiefer |
| [17](17-boot-chain.md) | Boot-Chain | der Boot-Vorgang |
| [18](18-linux-anforderungen.md) | Linux-Anforderungen | was der Kernel von der Hardware verlangt |
| [19](19-kernel-bauen.md) | Kernel bauen | monolithisch, konfigurierbar, portierbar |
| [20](20-linux-boot-intern.md) | Boot von innen | Kernel-Initialisierung |
| [22](22-linux-boot-geschafft.md) | Boot geschafft | bis `/init` |
| [23](23-interaktive-shell.md) | eigene Shell | Userland, Systemaufrufe |
| [24](24-tempo-tlb-takt.md) | Tempo (TLB) | virtueller Speicher, Scheduling-Takt |

Wir fangen ganz unten an – bei der Firmware, die der Kernel unter sich erwartet –
und arbeiten uns Stufe für Stufe hoch, bis am Ende ein blinkender Prompt auf einem
Prozessor antwortet, den wir selbst aus Logikgattern zusammengesetzt haben. Das
ist, kurz gesagt, der Plan: **ein Betriebssystem für die eigene CPU.**
