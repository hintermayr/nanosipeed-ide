# Kapitel 21 – Debugging, Grenzen und Ausblick

Dieses letzte Kapitel ist das ehrlichste: Es zeigt, **wie man Fehler auf echter
Hardware findet**, wo das Projekt aktuell steht, und wohin die Reise weitergehen
kann. Gerade das Debugging der „letzten Meile" ist lehrreicher als jeder Erfolg.

## 21.1 Der Stand: bis zur Kernel-Übergabe

Fassen wir zusammen, was **funktioniert und bewiesen** ist:

| Ebene | Status |
|-------|--------|
| Eigener RV32IMA-Kern (ISA, M/S/U, Sv32) | ✅ Simulation M1–M5 grün |
| CLINT/PLIC, SDRAM-Controller | ✅ M6/M7 grün, SDRAM **am Board** bestätigt |
| SoC-Top, Bitstream | ✅ auf dem Board, Konsole + LEDs |
| Linux-taugliche SBI | ✅ **8/8** in Simulation (unter MMU) |
| Linux-Kernel (5,1 MB, rv32ima, ohne C) | ✅ gebaut |
| Boot-Chain (Kernel über UART ins SDRAM) | ✅ am Board, vollständiger Transfer |
| Kernel-Übergabe (mret nach S-Mode) | ✅ „Starte Linux …" |
| Kernel läuft bis zum Prompt | ✅ **geschafft** – Boot bis `/init` im User-Mode (siehe Kapitel 22) |

Der **gesamte selbst gebaute Stack** – jede Logikzelle, jede Zeile Verilog und
Firmware – trägt **bis zur Übergabe an den Linux-Kernel**. Für ein Einzelprojekt
auf 8 MB RAM ist das ein außergewöhnliches Ergebnis.

## 21.2 Debugging auf echter Hardware – das Grundproblem

In der Simulation sieht man jedes Signal. Auf dem Board sieht man **nur die UART**.
Wenn der Kernel „nichts tut", weiß man zunächst nicht einmal, *ob* er läuft, *wo* er
hängt, oder *warum*. Jeder Versuch kostet zudem ~10 Minuten (der 8-Minuten-Transfer).
Man muss also mit **wenigen, gezielten Experimenten** maximale Information gewinnen.

## 21.3 Die Schlüsseltechnik: die SBI als Diagnose-Sonde

Die entscheidende Idee: Unsere **SBI-Firmware läuft in M-Mode und sieht jeden Trap**
– auch die des Kernels. Wir rüsten den M-Trap-Handler so um, dass er bei jeder
**unerwarteten** Ausnahme (nicht ein normaler `ecall`) die Diagnose-Register über
die UART ausgibt:

```c
void mdiag(void){
    unsigned c, e, t;
    asm("csrr %0,mcause":"=r"(c));   // warum?
    asm("csrr %0,mepc":"=r"(e));     // wo?
    asm("csrr %0,mtval":"=r"(t));    // welche Adresse?
    puts("[M-TRAP] mcause="); puthex(c);
    puts(" mepc="); puthex(e); puts(" mtval="); puthex(t);
    for(;;) wfi;
}
```
Zusätzlich delegieren wir für die Diagnose **nichts** an S-Mode (`medeleg=0`),
damit *jeder* Fault des Kernels in M landet und sichtbar wird. So macht die
Firmware den „stummen" Kernel-Fehler sprechend.

## 21.4 Der Befund

Der Diagnose-Boot lieferte die entscheidende Zeile:
```
   [M-TRAP] mcause=0x0000000C  mepc=0x80000098  mtval=0x80000098
```
Übersetzt:
- **mcause 0x0C = 12 = Instruction Page Fault** (Fehler beim *Befehlsabruf*).
- **mepc = 0x8000_0098** – nur ~150 Bytes nach dem Kernel-Start.
- **mtval = 0x8000_0098** – die Adresse, die nicht abgebildet war.

Das ist eine sehr präzise Information: Der Kernel stirbt **genau beim frühen
Einschalten der MMU** in `head.S` ([Kapitel 20](20-linux-boot-intern.md)). Beim
Umschalten auf virtuellen Speicher ist der physische Programmzähler plötzlich nicht
mehr abgebildet → Fetch-Page-Fault.

## 21.5 Die Hypothese: die Ladeadresse (`text_offset`)

Die wahrscheinlichste Ursache: Das Image hat im Header ein **`text_offset` von
2 MB**. Der Kernel erwartet, an **RAM-Basis + 2 MB** (`0x8020_0000`) zu liegen, und
berechnet daraus die RAM-Basis zurück. Luden wir ihn an die RAM-Basis selbst
(`0x8000_0000`), stimmt diese Rechnung nicht – die frühen Seitentabellen werden
falsch aufgebaut, und das MMU-Umschalten scheitert genau wie beobachtet.

Die Korrektur (Kernel an **`0x8020_0000`** laden) brachte den Kernel tatsächlich
**deutlich weiter**: Der Fault wanderte von `relocate_enable_mmu` (0x98) nach
**`setup_vm`** (~3,7 MB in den Kernel) und wurde zu einem **`BUG_ON`** (mcause 3,
ebreak). Die Diagnose-Sonde löste die Adresse über die `System.map` auf:

```
   [M-TRAP] mcause=0x00000003  mepc=0x8059081C  →  setup_vm +0x78  (BUG_ON)
```

Dieses `BUG_ON` verrät die nächste Bedingung: **`setup_vm` verlangt eine
4-MB-ausgerichtete Ladeadresse** (PMD_SIZE bei Sv32). `0x8020_0000` ist nur
2-MB-ausgerichtet → BUG. Also muss die Ladeadresse **4-MB-ausgerichtet** sein
(`0x8000_0000` oder `0x8040_0000`). Bei `0x8000_0000` (4-MB-ausgerichtet) wiederum
faultet `relocate_enable_mmu` beim satp-Umschalten – ein MMU-Trampolin-Detail. Die
A/D-Bit-Behandlung der MMU wurde als Ursache **ausgeschlossen** (sie schreibt A/D
korrekt zurück). Der nächste Schritt ist, `relocate_enable_mmu` und das
Trampolin-Mapping des Kernels gegen das Verhalten unserer MMU zu prüfen – mehrere
Board-Iterationen.

So arbeitet sich die Diagnose Fault für Fault vor: Jeder gelöste Fehler legt den
nächsten frei, und jeder ist dank der Sonde exakt benannt statt „es tut nichts".

💡 **Hintergrund – die eigentliche Lektion.** Der Wert dieses Kapitels liegt nicht
im einen Fix, sondern in der **Methode**: Aus „es tut nichts" wurde durch eine
selbst gebaute Diagnose-Sonde eine exakte Diagnose (`cause/epc/tval`). Diese
Fähigkeit – sich die nötige Sichtbarkeit selbst zu bauen – ist beim Hardware-nahen
Debugging das wichtigste Werkzeug überhaupt.

## 21.6 Die große Grenze: 8 MB RAM

Selbst wenn der Kernel durch die MMU-Umschaltung kommt, wartet die härteste Hürde:
**2,9 MB freier RAM** ([Kapitel 18](18-linux-anforderungen.md)). Linux 6.6 könnte in
`mem_init` oder beim initramfs-Entpacken „Out of memory" melden. Ein erster Erfolg
könnte daher auch „Kernel bootet bis zur Speicherknappheit" sein – ebenfalls ein
wertvoller Nachweis, dass head.S, MMU und SBI-Konsole funktionieren.

## 21.7 Ausblick: wie es weitergehen könnte

Das Projekt ist ein Fundament, kein Endpunkt. Sinnvolle nächste Schritte:

- **Kernel weiter verkleinern.** Von `tinyconfig` statt `rv32_defconfig` aufbauen;
  jede nicht zwingende Option streichen. Jedes gesparte MB hilft gegen die
  RAM-Grenze.
- **Höherer Takt.** Der Kern schafft ~38 MHz. Mit sauberer PLL-Konfiguration ließe
  sich der Takt anheben → schnellerer Boot.
- **TLB in der MMU.** Ein kleiner Übersetzungs-Cache ([Kapitel 11](11-mmu-sv32.md))
  würde die vielen Page-Table-Walks sparen – spürbar schneller.
- **Caches.** Ein Instruktions-/Daten-Cache vor dem SDRAM wäre der größte
  Geschwindigkeitsgewinn (und ein großes eigenes Teilprojekt).
- **Pipeline.** Den mehrzykligen Kern zu pipelinen ([Kapitel 5](05-prozessor-grundlagen.md))
  hebt die Instruktionen-pro-Takt deutlich – anspruchsvoll, aber die „Königsdisziplin".
- **SPI-Flash-Boot.** Den Kernel einmal dauerhaft ins SPI-Flash schreiben und von
  dort laden, statt jedes Mal 8 Minuten über UART – komfortabler für Iterationen.

## 21.8 Was man aus diesem Projekt mitnimmt

Jenseits von Linux-Boot oder nicht – das Projekt vermittelt ein seltenes,
durchgängiges Verständnis:

- **Von unten nach oben:** von der Logikzelle (LUT/DFF) über den Prozessor und die
  MMU bis zum Betriebssystem – ohne „magische Black Box" dazwischen.
- **Testgetriebene Disziplin:** jeder Baustein einzeln bewiesen, bevor der nächste
  kam. Das ist der Grund, warum die Hardware am Ende *auf Anhieb* funktionierte.
- **Debugging als Konstruktion:** sich die nötige Sichtbarkeit selbst bauen
  (differenzielle Tests, „PASS n/n", die SBI-Diagnose-Sonde).
- **Ehrlichkeit über Grenzen:** 8 MB sind 8 MB; die Grenze wird benannt, nicht
  verschwiegen.

Ein kompletter Computer, von der Logikzelle bis zur Kernel-Übergabe, selbst gebaut
und verstanden. Die „letzte Meile" zum Prompt ist klar umrissen – und der Weg dahin
hat jede Ebene der Computertechnik berührt.

---

*Zurück zum [Inhaltsverzeichnis](00-index.md) · weiter zu den
[Anhängen](A-befehlsreferenz.md).*
