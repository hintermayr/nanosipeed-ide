# G13 – Was ein Betriebssystem tut: Grundlagen

Bisher haben wir Hardware gebaut: eine CPU, Speicher, Privileg-Ebenen
([G13 schließt hier an Kapitel 10](10-privilegien-csr-traps.md)), eine MMU. Doch
all das ist nur die *Bühne*. Das Stück, das darauf gespielt wird, heißt
**Betriebssystem** (engl. *operating system*, OS). Dieses Kapitel klärt auf der
**allgemeinen Konzept-Ebene**, was ein Betriebssystem überhaupt ist und tut – bevor
wir in [Kapitel 18](18-linux-anforderungen.md) ganz konkret werden und auflisten,
was ausgerechnet *Linux* von unserem selbst gebauten System verlangt.

💡 **Abgrenzung.** G13 ist die Theorie-Ebene: die Begriffe, die in jedem Lehrbuch
stehen (Prozess, Scheduler, Syscall, Kernel-Modus). [Kapitel 18](18-linux-anforderungen.md)
ist die Praxis-Checkliste für *unser* Board. Wir verweisen hier oft dorthin und auf
den Mini-Kernel ([K12](K12-code-minikernel.md)), statt uns zu wiederholen.

## G13.1 Wozu überhaupt ein Betriebssystem?

Stell dir einen Rechner **ohne** Betriebssystem vor. Genau so lief unser erster
Mini-Kernel-Vorläufer und so läuft jede nackte Firmware: *ein* Programm, das die
ganze Maschine allein besitzt. Es muss dann **alles selbst** tun – jedes Gerät
direkt ansteuern, den Speicher von Hand einteilen, und wenn es abstürzt, steht die
Maschine. Für eine Blink-LED reicht das. Für einen Rechner, auf dem *mehrere*
Programme gleichzeitig laufen sollen, die sich **nicht kennen** und **nicht
vertrauen**, reicht es nicht.

Ein Betriebssystem ist die **Verwaltungsschicht** zwischen der nackten Hardware und
den Anwendungen. Es löst vier Probleme, die jedes Mehrprogramm-System hat:

| Problem | Ohne OS | Mit OS |
|---------|---------|--------|
| **Mehrere Programme, eine CPU** | nur eins läuft | Scheduler teilt die CPU reihum zu |
| **Mehrere Programme, ein Speicher** | sie überschreiben sich | jedem ein eigener Adressraum (MMU) |
| **Viele verschiedene Geräte** | jedes Programm kennt jedes Gerät | Treiber hinter einer einheitlichen Schnittstelle |
| **Ein Fehler reißt alles mit** | Totalabsturz | Schutz/Isolation, das OS überlebt |

Die klassische Liste der **Kernaufgaben** eines Betriebssystems lautet:

1. **Prozessverwaltung & Scheduling** – wer bekommt wann die CPU? (G13.5)
2. **Speicherverwaltung** – wer darf welchen Speicher sehen? (G13.6)
3. **Dateisystem** – wie werden Daten dauerhaft und benannt abgelegt? (G13.7)
4. **Geräte & Treiber** – wie spricht Software mit Hardware? (G13.8)
5. **Schutz & Isolation** – wie verhindert man, dass einer alle stört? (G13.3)

Diese fünf ziehen sich durch den Rest des Kapitels. Der rote Faden dabei ist ein
einziges Wort: **Verwalten heißt Kontrolle behalten.** Und Kontrolle setzt voraus,
dass das Betriebssystem *mehr darf* als die Programme, die es verwaltet. Damit sind
wir beim wichtigsten Grundmechanismus überhaupt.

## G13.2 Die zwei Welten: Kernel-Modus und Benutzer-Modus

Ein Betriebssystem kann seine Verwaltungsaufgabe nur erfüllen, wenn es **mächtiger**
ist als die Programme, die es beaufsichtigt. Ein Nutzerprogramm, das einfach selbst
die MMU umprogrammieren oder die Festplatte direkt löschen dürfte, könnte das
Betriebssystem jederzeit aushebeln. Darum trennen alle ernstzunehmenden Prozessoren
den Betrieb in (mindestens) **zwei Welten**:

- **Kernel-Modus** (auch *Supervisor-* oder *privilegierter Modus*): Hier läuft der
  **Kern** des Betriebssystems. Er darf alles – alle Befehle, alle Register, direkter
  Hardware-Zugriff.
- **Benutzer-Modus** (*User Mode*): Hier laufen die **Anwendungen**. Sie dürfen nur
  „harmlose" Befehle (rechnen, Speicher *ihres* Adressraums anfassen). Jeder Versuch,
  etwas Privilegiertes zu tun, wird von der Hardware **blockiert** und löst einen
  **Trap** aus – die CPU springt kontrolliert in den Kernel ([Kapitel 10](10-privilegien-csr-traps.md)).

Das ist keine Software-Konvention, die man umgehen könnte, sondern in der **CPU
selbst** verdrahtet. Ein Bit im Prozessor merkt sich die aktuelle Ebene; bestimmte
Befehle prüfen dieses Bit und verweigern sich im Benutzer-Modus.

📐 **Warum Nutzerprogramme *nicht* direkt auf Hardware dürfen.** Drei Gründe, die
alle auf dasselbe hinauslaufen:

- **Sicherheit:** Ein Programm könnte sonst das Betriebssystem oder andere Programme
  manipulieren.
- **Stabilität:** Ein fehlerhafter Direktzugriff (falsche Geräteadresse) könnte die
  Maschine aufhängen.
- **Fairness:** Nur wenn die Hardware allein über das OS erreichbar ist, kann das OS
  sie *gerecht* zwischen allen aufteilen.

### Bei RISC-V: drei Ebenen M / S / U

Unser RISC-V macht es sogar feiner als „nur zwei Welten". Er kennt **drei**
Privileg-Ebenen (ausführlich in [Kapitel 10](10-privilegien-csr-traps.md)):

```
   M (Machine)     – volle Kontrolle; unsere Firmware/SBI. Das "BIOS".
   S (Supervisor)  – das Betriebssystem (der Linux-Kernel).
   U (User)        – Anwendungen; am wenigsten Rechte.
```

Das allgemeine „Kernel-Modus" aus der Lehrbuch-Sprache ist bei uns die Ebene **S**,
das „Benutzer-Modus" die Ebene **U**. Die zusätzliche Ebene **M** darunter ist eine
RISC-V-Besonderheit: Dort sitzt die Firmware (SBI, [Kapitel 16](16-sbi.md)), die dem
Kernel wiederum grundlegende Maschinendienste anbietet. Warum Linux die Ebenen **S**
und **U** zwingend braucht, steht in [Kapitel 18](18-linux-anforderungen.md).

```mermaid
flowchart TB
    subgraph U["Benutzer-Modus (U) — am wenigsten Rechte"]
        A1["Anwendung: /init"]
        A2["Anwendung: Shell"]
        A3["Anwendung: ..."]
    end
    subgraph S["Kernel-Modus (S) — der Betriebssystemkern"]
        K["Linux-Kernel:\nScheduler · Speicher · Dateisystem · Treiber"]
    end
    subgraph M["Machine-Modus (M) — Firmware"]
        SBI["SBI / Firmware:\nTimer, Konsole, Maschinendienste"]
    end
    subgraph HW["Hardware"]
        CPU["CPU · MMU · SDRAM · UART · GPIO"]
    end
    A1 -. "ecall (Syscall)" .-> K
    A2 -. "ecall (Syscall)" .-> K
    A3 -. "ecall (Syscall)" .-> K
    K -. "ecall (SBI-Ruf)" .-> SBI
    SBI --> CPU
    K --> CPU
```

Der **gepunktete Pfeil** `ecall` ist die eine, kontrollierte Grenze zwischen den
Welten. Sie ist so wichtig, dass sie einen eigenen Abschnitt bekommt (G13.4).

## G13.3 Schutz und Isolation: warum die Trennung alles trägt

Die Privilegtrennung aus G13.2 ist nicht nur eine Aufgabe unter fünf, sondern das
**Fundament**, auf dem die anderen vier erst möglich werden. Erst wenn der Kernel
unangreifbar über den Anwendungen thront, kann er:

- **Speicher isolieren** – jedem Prozess einen eigenen Adressraum geben, in den die
  anderen nicht hineinsehen (die MMU setzt das durch, [Kapitel 11](11-mmu-sv32.md)).
- **die CPU fair verteilen** – einen Timer-Interrupt nutzen, um jedem Prozess seine
  Zeitscheibe zuzumessen, ohne dass der Prozess das verhindern kann (G13.5).
- **Geräte schützen** – den direkten Hardware-Zugriff für sich behalten und nur
  geprüfte Dienste anbieten (G13.8).

⚠️ **Der Kern ist der „Single Point of Trust".** Alles, was im Kernel-Modus läuft,
muss korrekt sein – ein Fehler *dort* kann die ganze Maschine kompromittieren
(während ein Fehler in einem Benutzerprogramm „nur" dieses eine Programm trifft).
Deshalb ist es ein Qualitätsmerkmal eines Betriebssystems, **möglichst wenig** im
privilegierten Modus laufen zu lassen. Genau an dieser Frage scheiden sich
monolithische Kernel und Mikrokernel (G13.9).

## G13.4 Systemaufrufe: die kontrollierte Grenze

Wenn ein Benutzerprogramm nichts Privilegiertes tun darf – wie bekommt es dann je
etwas Nützliches erledigt? Es will doch ein Zeichen ausgeben, eine Datei lesen,
Speicher anfordern. All das sind privilegierte Operationen. Die Antwort ist der
**Systemaufruf** (engl. *system call*, kurz **Syscall**).

Ein Syscall ist eine **Bitte an den Kernel**: „Bitte tu *du* das für mich, denn du
darfst es und ich nicht." Das Programm sagt *was* es will (z. B. „schreibe diese 5
Bytes auf die Konsole"), aber nicht *wie* es gemacht wird – das entscheidet allein
der Kernel. Genau das macht die Grenze **kontrolliert**: Der Kernel prüft jede Bitte,
bevor er sie ausführt, und kann sie ablehnen.

### Der Mechanismus: `ecall`

Auf RISC-V löst ein Benutzerprogramm einen Syscall mit dem Befehl **`ecall`**
(*environment call*) aus. Technisch ist das eine absichtlich herbeigeführte
**Ausnahme**: Die CPU springt – wie bei jedem Trap ([Kapitel 10](10-privilegien-csr-traps.md))
– kontrolliert in den Kernel-Handler, wechselt dabei in den höheren Privileg-Modus,
und der Handler liest aus den Registern, *welcher* Dienst gewünscht ist.

Nach der RISC-V/Linux-Konvention läuft das so:

| Register | Bedeutung beim Syscall |
|----------|------------------------|
| `a7` | **Syscall-Nummer** (welcher Dienst? z. B. 64 = `write`, 63 = `read`) |
| `a0..a5` | die **Argumente** (z. B. Dateideskriptor, Pufferadresse, Länge) |
| `a0` | nach der Rückkehr: der **Rückgabewert** (oder negativer Fehlercode) |

📐 **Ablauf eines `write()`-Syscalls:**

```
   Benutzer-Modus (U)                        Kernel-Modus (S)
   ─────────────────                         ────────────────
   a7 = 64  (write)
   a0 = 1   (Konsole)
   a1 = &"Hallo"
   a2 = 5   (Länge)
   ecall ───────────────── Trap ──────────►  sys_write(): prüft a0/a1/a2,
        (CPU: U → S, Sprung                   gibt die 5 Bytes aus,
         zum Trap-Handler)                    setzt a0 = 5 (Anzahl)
   weiter nach ecall ◄───── sret ──────────   kehrt zur Anwendung zurück
   (a0 = 5 = geschrieben)   (CPU: S → U)
```

Für den Programmierer sieht das aus wie ein ganz normaler Funktionsaufruf
`write(1, "Hallo", 5)`. Dahinter steckt aber dieser Welten-Wechsel – `write()` und
`read()` sind die zwei klassischen Schulbeispiele für Syscalls.

🔧 **Projektbezug – unser `/init` macht rohe `ecall`-Syscalls.** Normalerweise
versteckt die C-Bibliothek (glibc) den `ecall` hinter bequemen Funktionen. Doch für
unser 8-MB-Board ist glibc **viel zu groß** ([Kapitel 18](18-linux-anforderungen.md)).
Darum besteht unser erstes Benutzerprogramm `/init` **ohne libc** – es setzt die
Register `a7`/`a0..` von Hand und ruft `ecall` **direkt**, ein paar hundert Byte groß.
Wer die Syscall-Grenze einmal *roh* sehen will, findet sie bei uns offen im Code; die
Details stehen im Linux-Build-Kapitel [S8](S8-linux-build.md) bzw.
[Kapitel 19](19-kernel-bauen.md). Dass Linux selbst seine Konsole wiederum über
`ecall` (an die SBI) bedient, ist dieselbe Idee eine Ebene tiefer.

## G13.5 Prozesse, Threads und Scheduling

Ein **Prozess** ist ein laufendes Programm *mit seiner ganzen Umgebung*: sein Code,
seine Daten, sein eigener Speicher-Adressraum, seine offenen Dateien, sein
Privileg-Zustand. Das Betriebssystem gibt jedem Prozess die **Illusion**, die
Maschine für sich allein zu haben – obwohl in Wirklichkeit viele Prozesse sich eine
(oder wenige) CPU teilen.

Ein **Thread** ist ein **Ausführungsfaden *innerhalb*** eines Prozesses. Mehrere
Threads desselben Prozesses teilen sich **denselben Adressraum** (denselben Speicher,
dieselben offenen Dateien), haben aber **je einen eigenen Stack und eigene
Register**. Der Unterschied in einem Satz:

| | Prozess | Thread |
|---|---------|--------|
| Adressraum | **eigener**, isoliert | **geteilt** mit Geschwister-Threads |
| Stack / Register | eigen | eigen |
| Isolation | hoch (MMU-geschützt) | gering (teilen alles) |
| Analogie | eigene Wohnung | ein Zimmer in der WG |

💡 **Der gemeinsame Kern.** So verschieden Prozesse und Threads klingen – das, was
das Betriebssystem beim Umschalten tatsächlich tut, ist in beiden Fällen dasselbe:
**einen Kontext retten und einen anderen laden** (Register + Stackpointer). Genau
dieses Herzstück zeigt der Mini-Kernel in [K12](K12-code-minikernel.md) auf engstem
Raum: Sein `ctx_switch` sichert `ra` + `s0..s11` auf den alten Stack und holt den
neuen – mehr ist ein „Taskwechsel" im Kern nicht.

### Scheduling: wer bekommt die CPU?

Die Entscheidung, **welcher** lauffähige Prozess als Nächstes die CPU bekommt, trifft
der **Scheduler**. Hier gibt es zwei grundverschiedene Philosophien:

- **Kooperatives Scheduling:** Ein Prozess läuft, **bis er die CPU freiwillig
  abgibt** (z. B. durch einen Aufruf `yield()`). Der Scheduler hat *keine Macht*,
  einen Prozess zu unterbrechen. Vorteil: extrem einfach, kein Timer-Interrupt nötig.
  Nachteil: Ein Prozess, der **nie** abgibt, blockiert alle anderen.
- **Präemptives Scheduling:** Ein **Timer-Interrupt** unterbricht jeden Prozess
  **zwangsweise** nach seiner Zeitscheibe. Der Prozess merkt nichts davon; der Kernel
  rettet im Interrupt-Handler den vollen Zustand und schaltet weiter. Vorteil:
  Fairness und Robustheit – ein hängender Prozess kann das System nicht lahmlegen.
  Preis: Man braucht einen Timer und muss den **kompletten** Zustand retten können.

| | Kooperativ | Präemptiv |
|---|-----------|-----------|
| Wechsel ausgelöst durch | der Prozess selbst (`yield`) | Timer-Interrupt (Zwang) |
| Timer nötig? | nein | **ja** |
| geretteter Kontext | nur callee-saved (13 Register) | **voller** Trap-Rahmen |
| ein hängender Prozess | blockiert alle | wird einfach unterbrochen |
| **Beispiel im Buch** | **Mini-Kernel [K12](K12-code-minikernel.md)** | **Linux [Kapitel 15](15-scheduler.md)** |

🔧 **Projektbezug – kooperativ vs. präemptiv, beides im Buch.** Unser **Mini-Kernel**
([K12](K12-code-minikernel.md)) ist bewusst **kooperativ**: Die Tasks rufen `yield()`
(meist über `k_sleep_ms()`), und weil der Wechsel immer an einer *Funktionsgrenze*
passiert, muss `ctx_switch` nur 13 Register retten statt aller 31 – kein Timer-IRQ
nötig. **Linux** dagegen ist **präemptiv**: Es braucht einen Timer (bei uns über die
SBI bereitgestellt), um Prozessen ihre Zeitscheibe zwangsweise zu nehmen. Genau
dieser Unterschied ist einer der Gründe, warum der Schritt vom Mini-Kernel zu Linux
so viel mehr Hardware verlangt (G13.10).

📐 **Prozess-Zustände.** Ein Prozess ist nicht immer „am Rechnen". Der Scheduler
verwaltet ihn in einem von wenigen **Zuständen**:

```mermaid
stateDiagram-v2
    direction LR
    [*] --> Bereit: erzeugt (fork/exec)
    Bereit --> Laufend: Scheduler wählt ihn aus (dispatch)
    Laufend --> Bereit: Zeitscheibe abgelaufen (Präemption)
    Laufend --> Blockiert: wartet auf E/A (z. B. read())
    Blockiert --> Bereit: Ereignis da (Daten gekommen)
    Laufend --> [*]: beendet (exit)
    note right of Blockiert
        Blockierte Prozesse
        kosten keine CPU –
        der Scheduler über-
        springt sie einfach.
    end note
```

Nur **ein** Prozess je CPU ist zur selben Zeit *Laufend*; alle anderen lauffähigen
warten im Zustand *Bereit*, und wer auf Daten wartet, liegt *Blockiert* und
verbraucht keine Rechenzeit. Der Mini-Kernel kennt diese Feinheit übrigens **nicht**
– bei ihm ist jeder angelegte Task immer lauffähig (kein `BLOCKED`/`READY`), was in
[K12](K12-code-minikernel.md) ehrlich so vermerkt ist. Das ist genau der
Komplexitätssprung, den „echtes" Scheduling mitbringt.

## G13.6 Speicherverwaltung: jedem seinen eigenen Raum

Mehrere Prozesse teilen sich **einen** physischen Speicher (bei uns 8 MB SDRAM).
Dürften sie alle dieselben Adressen direkt benutzen, würden sie sich gegenseitig
überschreiben. Die Lösung heißt **virtueller Speicher**: Das Betriebssystem gibt
jedem Prozess einen **eigenen, privaten Adressraum**. Die **MMU** (Memory Management
Unit) übersetzt bei jedem Zugriff die *virtuelle* Adresse des Prozesses in eine
*physische* Adresse im echten Speicher – gesteuert durch **Seitentabellen**, die der
Kernel pflegt.

Das bringt drei Dinge auf einmal:

- **Isolation:** Prozess A kann die Adressen von Prozess B gar nicht *ansprechen* –
  sie existieren in seinem Adressraum nicht.
- **Komfort:** Jeder Prozess darf glauben, er starte bei derselben Adresse und habe
  den ganzen Adressraum für sich.
- **Schutz:** Seiten können „nur lesen" oder „nicht ausführbar" markiert werden; ein
  Verstoß löst einen **Seitenfehler** (Trap) aus.

Die konkrete Umsetzung auf unserem RISC-V ist die **Sv32-MMU**, der ein ganzes
eigenes Kapitel gewidmet ist ([Kapitel 11](11-mmu-sv32.md)). Für G13 genügt die
Einsicht: **Ohne MMU keine echten Prozesse.** Genau deshalb hat der Mini-Kernel aus
[K12](K12-code-minikernel.md) auch keine – seine Tasks teilen sich *einen* Adressraum
und sind nicht voreinander geschützt. Erst die MMU hebt ein System von „Multitasking"
auf „geschützte Prozesse".

## G13.7 Das Dateisystem: Daten benennen und dauerhaft ablegen

Speicher (RAM) ist flüchtig und wird über Adressen angesprochen. Menschen und
Programme wollen Daten aber **dauerhaft** ablegen und über **Namen** wiederfinden –
`/etc/hosts`, `/init`, `/home/mammut/datei.txt`. Diese Abstraktion liefert das
**Dateisystem**: Es bildet eine baumartige Struktur aus **Verzeichnissen** und
**Dateien** auf die rohen Blöcke eines Speichermediums ab und verwaltet dazu
Verwaltungsdaten (welche Blöcke gehören zu welcher Datei, wer darf sie lesen).

💡 **„Alles ist eine Datei."** Unter Unix/Linux geht das Dateisystem-Konzept weit
über echte Dateien hinaus: Auch Geräte (`/dev/...`), Kernel-Zustände (`/proc/...`)
und die Konsole erscheinen als *Dateien*. Dadurch funktionieren dieselben Syscalls
`read()`/`write()` (G13.4) für fast alles – ein Zeichen auf die Konsole „schreiben"
ist derselbe Mechanismus wie in eine Datei schreiben. Diese Einheitlichkeit ist einer
der elegantesten Züge von Unix.

🔧 **Projektbezug.** Unser Minimal-Linux braucht kein großes Dateisystem auf einem
Datenträger: Es bekommt ein winziges **initramfs** (ein im RAM entpacktes
Mini-Dateisystem), in dem im Wesentlichen nur das Programm `/init` liegt. Mehr passt
in die knappen ~2,9 MB freien RAM ohnehin nicht ([Kapitel 18](18-linux-anforderungen.md)).
Das Dateisystem ist hier also auf das absolute Minimum geschrumpft – aber das Konzept
(ein benannter `/init`-Einstiegspunkt, den der Kernel sucht und startet) ist voll da.

## G13.8 Geräte und Treiber

Jedes Stück Hardware – UART, Timer, Massenspeicher, Netzwerk – spricht seine **eigene
Sprache** aus Registern und Protokollen. Es wäre absurd, wenn jedes Anwendungsprogramm
diese Details kennen müsste. Darum schiebt das Betriebssystem eine Schicht dazwischen:
den **Treiber** (engl. *driver*).

Ein Treiber ist das Stück Kernel-Code, das **ein bestimmtes Gerät** bedient und es
hinter einer **einheitlichen, abstrakten Schnittstelle** versteckt. Die Anwendung
sagt nur noch „lies von diesem Gerät" (`read()`), und der Treiber übersetzt das in die
konkreten Registerzugriffe *dieses* Chips. Tauscht man das Gerät gegen ein anderes,
tauscht man nur den Treiber – die Anwendungen merken nichts.

⚠️ **Projektfalle – der Treiber, den wir *nicht* haben.** Hier lauert eine echte
Hürde unseres Projekts: Unser UART ist **selbst gebaut** – Linux kennt dafür keinen
Treiber, und einen kernelbekannten UART (z. B. „ns16550") exakt nachzubauen, wäre
viel Arbeit. Die elegante Lösung: Linux bekommt **gar keinen** UART-Treiber, sondern
redet über die **SBI-Konsole** – jedes Zeichen geht per `ecall` an unsere Firmware
([Kapitel 16](16-sbi.md)). Die Treiber-Problematik und ihr Ausweg stehen ausführlich
in [Kapitel 18](18-linux-anforderungen.md). G13 zeigt nur das Prinzip: *Treiber sind
die Übersetzer zwischen abstraktem Syscall und konkretem Chip* – und manchmal spart
man sich einen, indem man die Aufgabe eine Ebene tiefer (SBI) delegiert.

## G13.9 Monolithischer Kernel vs. Mikrokernel

Wir haben gesehen (G13.3), dass alles, was im Kernel-Modus läuft, absolut korrekt
sein muss. Daraus ergibt sich eine der großen Architekturfragen der
Betriebssystem-Welt: **Wie viel** soll überhaupt im privilegierten Kernel-Modus
laufen?

- **Monolithischer Kernel:** *Alles* Betriebssystem-Wesentliche – Scheduler,
  Speicherverwaltung, Dateisysteme **und** Treiber – läuft gemeinsam im Kernel-Modus,
  als ein großer Block. Vorteil: schnell (kein Welten-Wechsel zwischen den Teilen).
  Nachteil: ein Treiberfehler sitzt im Kernel und kann alles mitreißen.
- **Mikrokernel:** Im Kernel-Modus läuft nur ein **winziger Kern** (Scheduling,
  Speicher, Nachrichtenaustausch). Treiber, Dateisysteme usw. laufen als **normale
  Benutzer-Prozesse**. Vorteil: Ein Treiberabsturz trifft nur diesen einen Prozess,
  nicht den Kern. Nachteil: Jede Zusammenarbeit kostet einen Welten-Wechsel
  (Nachricht statt Funktionsaufruf) – tendenziell langsamer.

| | Monolithisch | Mikrokernel |
|---|-------------|-------------|
| im Kernel-Modus | fast alles | nur das Nötigste |
| Treiber laufen | im Kernel | als User-Prozesse |
| Geschwindigkeit | hoch | geringer (viele Nachrichten) |
| Robustheit gegen Treiberfehler | gering | hoch |
| Beispiele | **Linux**, BSD | Minix, QNX, seL4 |

🔧 **Projektbezug – Linux ist monolithisch, aber modular.** Linux gehört klar zu den
**monolithischen** Kerneln: Treiber und Dateisysteme stecken im Kern. Es mildert den
größten Nachteil – den starren Riesenblock – durch **ladbare Module**: Kernel-Teile,
die man **zur Laufzeit nachladen** kann, ohne den Kernel neu zu bauen. Sie laufen zwar
immer noch im Kernel-Modus (es wird dadurch kein Mikrokernel), aber die Struktur
bleibt beweglich. Wie man ein solches Modul baut und lädt, zeigt das Kapitel zum
Kernel-Modul ([S7](S7-kernel-modul.md)). Für unser Minimal-Linux heißt das praktisch:
Wir kompilieren nur hinein, was wir wirklich brauchen – jedes Modul kostet schließlich
vom knappen RAM.

## G13.10 Der Weg in diesem Buch: vier OS-Stufen

Dieses Buch nähert sich dem Betriebssystem nicht in einem Sprung, sondern in **vier
Stufen** wachsender Vollständigkeit – vom Spielzeug zum echten Linux. Jede Stufe fügt
genau eine der Fähigkeiten hinzu, die wir in diesem Kapitel besprochen haben:

| Stufe | Was läuft | Scheduling | MMU / Schutz | Privilegien |
|-------|-----------|------------|--------------|-------------|
| **D – Mini-Kernel** ([K12](K12-code-minikernel.md)) | 3 eigene Tasks | **kooperativ** (`yield`) | **keine** (ein Adressraum) | keine (nur M) |
| **C – Buildkit** (`../02-buildkit`) | fertige Bausteine kombiniert | — | teils | — |
| **B – VexRiscv** (`../03-vexriscv`) | OS auf fremdem MMU-Kern | präemptiv | ja | S/U |
| **A – eigener MMU-Kern** (`../04-...`) | **echtes Linux** | **präemptiv** | **Sv32-MMU** | **M/S/U** |

💡 **Der rote Faden.** Lies die Tabelle von oben nach unten – sie ist die Liste der
Konzepte aus G13, Zeile für Zeile angeschaltet:

- Stufe **D** zeigt den **nackten Kern** des Multitaskings: mehrere Stacks und ein
  Kontextwechsel ([K12](K12-code-minikernel.md)). Kooperativ, ohne MMU, ohne
  Privilegtrennung – aber vollständiges Multitasking.
- Die mittleren Stufen führen **präemptives** Scheduling und **Speicherschutz** ein.
- Stufe **A** krönt das Ganze mit **echtem Linux** auf unserem selbst gebauten
  MMU-Kern.

### Warum Linux so viel mehr verlangt

Der Sprung von Stufe D (Mini-Kernel) zu Stufe A (Linux) ist genau der Sprung von „ein
paar hundert Zeilen" zu „Millionen Zeilen" – und er zieht konkrete
**Hardware-Anforderungen** nach sich, die jede einzelne eine Konzeptebene aus G13
spiegeln:

| Linux braucht … | … weil (Konzept aus G13) | Kapitel |
|-----------------|--------------------------|---------|
| **Privileg-Ebenen S + U** | Kernel-/Benutzer-Trennung (G13.2) | [10](10-privilegien-csr-traps.md) |
| **Sv32-MMU** | eigener Adressraum pro Prozess (G13.6) | [11](11-mmu-sv32.md) |
| **Timer** | präemptives Scheduling (G13.5) | [15](15-scheduler.md) |
| **SBI / Firmware** | Maschinendienste + Konsole ohne eigenen Treiber (G13.8) | [16](16-sbi.md) |
| **genug RAM** | Kernel + Prozesse + Dateisystem gleichzeitig | [18](18-linux-anforderungen.md) |

Der Mini-Kernel kommt ohne jede dieser Zeilen aus – das ist der Grund, warum er auf
dem nackten PicoRV32 (RV32I, keine MMU, kein Timer-Zwang) läuft. Linux kann das
**nicht**, und genau deshalb haben wir die Meilensteine M4 (Privilegien), M5 (MMU),
M6/SBI (Timer/Konsole) überhaupt gebaut. Die vollständige „Checkliste der
Linux-Tauglichkeit" – mit allen Fallen, von glibc bis zum knappen RAM – ist das Thema
von [Kapitel 18](18-linux-anforderungen.md), auf das dieses Grundlagen-Kapitel
hinführt.

## G13.11 Zusammenfassung

- Ein **Betriebssystem** ist die Verwaltungsschicht zwischen Hardware und
  Anwendungen. Seine **Kernaufgaben**: Prozesse/Scheduling, Speicherverwaltung,
  Dateisystem, Geräte/Treiber, Schutz/Isolation.
- Alles ruht auf der **Privilegtrennung** zwischen **Kernel-Modus** und
  **Benutzer-Modus** – bei RISC-V den Ebenen **M/S/U** ([Kapitel 10](10-privilegien-csr-traps.md)).
  Nutzerprogramme dürfen nicht direkt auf Hardware, aus Gründen von Sicherheit,
  Stabilität und Fairness.
- **Systemaufrufe** (`ecall`) sind die *eine, kontrollierte Grenze*, über die ein
  Benutzerprogramm einen Dienst des Kerns anfordert (`write()`/`read()`). Unser
  `/init` macht diese Syscalls **roh**, ohne libc ([S8](S8-linux-build.md)).
- **Prozesse** haben eigene Adressräume, **Threads** teilen sie. Scheduling ist
  entweder **kooperativ** (Mini-Kernel [K12](K12-code-minikernel.md)) oder
  **präemptiv** (Linux [Kapitel 15](15-scheduler.md)).
- **Monolithische** Kernel (Linux) packen alles in den Kern; **Mikrokernel** lagern
  Treiber aus. Linux ist monolithisch, aber durch **Module** beweglich
  ([S7](S7-kernel-modul.md)).
- Das Buch geht in **vier OS-Stufen** vom kooperativen Mini-Kernel bis zum echten
  Linux – und Linux verlangt genau deshalb **MMU + Privilegien + Timer + SBI**.

Mit diesen Begriffen im Gepäck können wir in [Kapitel 18](18-linux-anforderungen.md)
ganz konkret werden: *Was braucht ausgerechnet Linux von unserem 8-MB-Board – und
wo wird es eng?*

---

*Weiter mit [Kapitel 18 – Was Linux vom System verlangt](18-linux-anforderungen.md).*
