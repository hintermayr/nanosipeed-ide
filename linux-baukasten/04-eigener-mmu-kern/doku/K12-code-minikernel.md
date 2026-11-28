# K12 – Der kooperative Mini-Kernel im Code (Multitasking)

Dieser Code-Durchgang führt durch die **einfachste der vier Betriebssystem-Varianten**
des Baukastens: einen winzigen, aber vollständigen **kooperativen Multitasking-Kernel**
(`../01-minikernel/`). Er läuft ohne MMU, ohne Atomics und ohne Timer-Zwang direkt auf
dem echten PicoRV32 (RV32I) – und zeigt trotzdem alles, was Multitasking ausmacht:
mehrere Stacks, einen Kontextwechsel in Assembler und einen Scheduler in C.

Alles, was hier steht, steht so auch im Quelltext. Drei Dateien tragen den Kernel:

| Datei | Rolle |
|-------|-------|
| `start.S` | Reset-Einstieg: Stackpointer setzen, `.bss` nullen, `kmain()` rufen |
| `ctx.S` | der eigentliche Kontextwechsel `ctx_switch` (sichert `ra` + `s0..s11`) |
| `kernel.c` | Task-Tabelle, Round-Robin-Scheduler, `yield()`, `k_sleep_ms()`, Demo-Tasks |

## K12.1 Kooperativ vs. präemptiv

Zwei Wege führen zum Multitasking. Beim **präemptiven** Scheduling (so macht es Linux,
[Kapitel 15](15-scheduler.md)) unterbricht ein **Timer-Interrupt** jeden Task zwangsweise,
der Kernel rettet im IRQ-Handler den vollen Zustand und schaltet weiter – der Task merkt
nichts davon und muss nichts dafür tun.

Beim **kooperativen** Scheduling gibt es **keinen Zwang**. Ein Task läuft so lange, bis er
die CPU **freiwillig abgibt** – hier durch den Aufruf von `yield()` (direkt oder über
`k_sleep_ms()`). Das hat zwei große Vorteile für einen Mini-Kernel:

1. **Kein Timer-IRQ nötig.** Der generische SoC wird mit `ENABLE_IRQ(0)` gebaut
   (siehe `tb_soc.v`, Abschnitt K12.10) – die CPU muss keine Interrupts können.
2. **Der Kontext ist winzig.** Weil der Wechsel immer an einer *Funktionsaufruf*-Grenze
   (`ctx_switch`) passiert, müssen nur die **aufrufer-erhaltenen** Register gerettet werden,
   nicht alle 31. Dazu gleich mehr.

Der Preis steht ehrlich in der `README.md`: Ein Task, der **nie** `yield()` ruft,
blockiert alle anderen. Kooperation ist Pflicht, nicht Option. Der Kommentar in
`kernel.c` nennt den Ausbauweg:

```c
/* Erweiterbar auf preemptives Scheduling über PicoRV32s eigenen Timer-IRQ
 * (ENABLE_IRQ=1) – siehe README. */
```

## K12.2 Die Task-Tabelle

Der gesamte Kernel-Zustand sind fünf statische Variablen in `kernel.c`:

```c
#define MAXTASKS 4
#define STACKW   256            /* Wörter pro Task-Stack (1 KiB) */

typedef void (*taskfn)(void);

static unsigned task_stack[MAXTASKS][STACKW];
static unsigned *task_sp[MAXTASKS];     /* gesicherter Stackpointer je Task */
static int ntasks = 0;
static int cur = 0;
```

Das ist die **Task-Tabelle** – und sie ist bewusst minimal:

- `task_stack[i]` ist der **eigene Stack** von Task `i` (256 Wörter = 1 KiB). Jeder Task
  hat seinen eigenen, damit sich die Aufrufketten nicht ins Gehege kommen.
- `task_sp[i]` ist das **Herzstück**: der gesicherte Stackpointer des Tasks. Solange Task
  `i` nicht läuft, steht in `task_sp[i]` genau die Stelle seines Stacks, an der sein
  geretteter Kontext liegt. **Das ist der ganze „Prozesszustand".** Kein eigenes Struct,
  kein Register-Array – der Zustand *steckt auf dem Stack*, und `task_sp[i]` zeigt darauf.
- `ntasks` zählt die angelegten Tasks, `cur` ist der Index des **laufenden** Tasks.

Es gibt hier keinen Task-Namen, keine Priorität, keinen Zustand `BLOCKED/READY`. Für
Round-Robin braucht man das nicht. Jeder angelegte Task ist immer lauffähig.

## K12.3 Einen Task anlegen: der gefälschte Startkontext

Jetzt kommt der erste Trick, und er ist der Schlüssel zum Verständnis des ganzen
Kernels. Der Kontextwechsel `ctx_switch` (K12.4) kann immer nur **zu einem Task
*zurückkehren*** – er stellt einen geretteten Zustand wieder her und springt dorthin.
Ein brandneuer Task wurde aber noch nie gerettet. Lösung: Wir **fälschen** seinen
Startkontext so, dass der erste echte Wechsel „in ihn hinein zurückkehrt".

```c
/* Task anlegen: gefälschten Startkontext auf den Stack legen, damit der erste
 * ctx_switch nach `entry` "zurückkehrt". Layout wie ctx.S: [ra, s0..s11]. */
static void task_create(taskfn entry) {
    int i = ntasks++;
    unsigned *sp = &task_stack[i][STACKW];   /* Stack wächst nach unten */
    sp -= 13;
    sp[0] = (unsigned)entry;                 /* ra -> Task-Einsprung */
    for (int k = 1; k < 13; k++) sp[k] = 0;  /* s0..s11 = 0 */
    task_sp[i] = sp;
}
```

Schritt für Schritt:

- `sp = &task_stack[i][STACKW]` zeigt ans **obere Ende** des Stacks (ein Wort hinter dem
  letzten Element) – denn der Stack wächst auf RISC-V **nach unten**.
- `sp -= 13` schiebt den Zeiger um genau 13 Wörter nach unten. 13, weil `ctx_switch`
  genau 13 Register sichert: `ra` plus `s0..s11` (K12.4).
- `sp[0] = (unsigned)entry` legt die **Task-Funktion als Rücksprungadresse** `ra` ab.
  Wenn `ctx_switch` später dieses `ra` lädt und `ret` ausführt, landet die CPU am
  Anfang von `task_a` / `task_b` / `task_c`.
- Die restlichen 12 Wörter (`s0..s11`) werden auf 0 gesetzt – ein frischer Task braucht
  keine erhaltenen Register.

So sieht der gefälschte Frame im Speicher aus, direkt nach `task_create`:

```
   höhere Adressen
   &task_stack[i][STACKW] ─►  ┌───────────────┐  ← oberes Stack-Ende
                              │   (frei, der   │
                              │   echte Stack  │
                              │   des Tasks)   │
                              ├───────────────┤
                   sp+48  ──► │  s11  =  0     │
                   sp+44  ──► │  s10  =  0     │
                     ...      │   ...  =  0    │   12 Wörter s0..s11
                   sp+ 4  ──► │  s0   =  0     │
   task_sp[i]  ──►  sp+ 0  ──► │  ra = &entry  │  ← hierhin "kehrt" ctx_switch zurück
                              └───────────────┘
   niedrigere Adressen        (gefälschter Kontext, 13 Wörter = 52 Byte)
```

`task_sp[i]` zeigt also auf das unterste Wort dieses Blocks – genau dorthin, wo
`ctx_switch` gleich zu lesen beginnt.

## K12.4 Der Kontextwechsel `ctx_switch` (ctx.S)

Jetzt das Assembler-Herzstück. `ctx_switch` tauscht zwei Tasks: Es rettet den aktuellen
Zustand auf den alten Stack und holt den gespeicherten Zustand des neuen Stacks zurück.
Seine Signatur ist eine ganz normale C-Funktion:

```c
extern void ctx_switch(unsigned **old_sp, unsigned *new_sp);
```

- `a0` = `old_sp`: Zeiger auf das `sp`-Feld des **alten** Tasks (dort wird der neue
  Stackpointer gespeichert).
- `a1` = `new_sp`: der gesicherte `sp` des **neuen** Tasks.

### Welche Register – und warum nur diese?

Hier wirkt die kooperative Idee aus K12.1 direkt im Code. Der Kommentar in `ctx.S`
sagt es wörtlich:

```asm
/* Gesichert werden nur die aufrufer-erhaltenen Register (ra + s0..s11), weil
 * ctx_switch wie ein normaler Funktionsaufruf wirkt: die Caller-Save-Register
 * (t*, a*) darf der Compiler ohnehin als zerstört annehmen.
 * Kontext-Layout auf dem Stack (13 Wörter): [ra, s0, s1, ..., s11].
 */
```

Weil der Wechsel immer **mitten in einem Funktionsaufruf** stattfindet (irgendjemand hat
`yield()` gerufen, das ruft `ctx_switch`), gilt die RISC-V-Aufrufkonvention: Die
**temporären** Register (`t0..t6`) und die **Argumentregister** (`a0..a7`) darf ein
aufgerufener Funktion ohnehin überschreiben. Der Compiler hat sie, falls sie noch
gebraucht würden, längst selbst auf den Stack gelegt. Zu retten bleiben nur:

- `ra` – die Rücksprungadresse (damit der Task da weitermacht, wo er `yield` rief),
- `s0..s11` – die 12 **callee-saved** Register.

Das sind 13 Wörter. Ein präemptiver Kernel müsste hier **alle** 31 Register plus den
Programmzähler retten (der IRQ schlägt an beliebiger Stelle zu). Kooperation spart genau
diesen Aufwand.

### Die erste Hälfte: alten Kontext retten

```asm
ctx_switch:
    addi sp, sp, -52
    sw   ra,  0(sp)
    sw   s0,  4(sp)
    sw   s1,  8(sp)
    ...
    sw   s10,44(sp)
    sw   s11,48(sp)

    sw   sp, 0(a0)      /* *old_sp = aktueller sp (mit gesichertem Kontext) */
```

`addi sp, sp, -52` macht 52 Byte (13 Wörter) Platz; die 13 `sw`-Befehle schreiben `ra`
und `s0..s11` dort hinein – **exakt das Layout, das `task_create` von Hand gefälscht
hat**. Dann die entscheidende Zeile: `sw sp, 0(a0)` speichert den aktuellen Stackpointer
in `*old_sp`, also in `task_sp[prev]`. Ab jetzt weiß der Kernel, wo der alte Task
„eingefroren" liegt.

### Die zweite Hälfte: neuen Kontext laden

```asm
    mv   sp, a1         /* auf den Stack des neuen Tasks umschalten */

    lw   ra,  0(sp)
    lw   s0,  4(sp)
    ...
    lw   s11,48(sp)
    addi sp, sp, 52
    ret                 /* springt in den neuen Task (bzw. dessen Einsprung) */
```

`mv sp, a1` ist der **eigentliche Stackwechsel** – ein einziger Befehl tauscht die
komplette Identität: Wir arbeiten jetzt auf dem Stack des neuen Tasks. Die 13 `lw`-Befehle
holen dessen `ra` und `s0..s11` zurück, `addi sp, sp, 52` gibt den Kontextplatz frei, und
`ret` springt an die geladene `ra`.

Für einen *laufenden* Task ist dieses `ra` die Stelle hinter seinem letzten `yield`. Für
einen **frischen** Task ist es die Task-Funktion selbst – weil `task_create` sie dort
hingelegt hat. Derselbe `ret`-Befehl erledigt beides.

```
   ZWEI STACKS, EIN TAUSCH
   ───────────────────────

   Task prev (gibt ab)              Task cur (übernimmt)
   ┌──────────────┐                 ┌──────────────┐
   │   ...Stack   │                 │   ...Stack   │
   ├──────────────┤                 ├──────────────┤
   │ s11 ... s0   │  ← sw (retten)  │ s11 ... s0   │  ← lw (laden)
   │ ra = @yield  │                 │ ra = @yield  │
   └──────────────┘                 └──────────────┘
          ▲                                ▲
          │ sw sp,0(a0)                    │ mv sp,a1
     task_sp[prev]                    task_sp[cur]  ───►  ret springt hierhin
```

## K12.5 Der Scheduler: `yield()` und Round-Robin

Der Scheduler ist erstaunlich kurz, weil `ctx_switch` die ganze schwere Arbeit macht:

```c
/* Kooperativer Taktwechsel: zum nächsten Task im Round-Robin umschalten. */
void yield(void) {
    int prev = cur;
    cur = cur + 1;
    if (cur >= ntasks) cur = 0;              /* Round-Robin ohne Modulo */
    if (cur == prev) return;                 /* nur ein Task -> nichts zu tun */
    ctx_switch(&task_sp[prev], task_sp[cur]);
}
```

**Round-Robin** heißt „reihum": `cur` wandert einen Schritt weiter und springt am Ende der
Tabelle wieder auf 0. Beachte `if (cur >= ntasks) cur = 0` statt `cur % ntasks` – das ist
**kein Stilmittel, sondern Notwendigkeit** (siehe die Projektfalle in K12.9: RV32I hat
keine Hardware-Division, und `%` wäre genau das). Die Zeile `if (cur == prev) return`
fängt den Fall „nur ein einziger Task" ab, damit `ctx_switch` nicht Stack mit sich selbst
tauscht.

Der Rest ist der Aufruf `ctx_switch(&task_sp[prev], task_sp[cur])`: Rette den aktuellen
Task an `task_sp[prev]`, lade den Task an `task_sp[cur]`. Aus Sicht des abgebenden Tasks
*kehrt `yield()` einfach irgendwann zurück* – nämlich dann, wenn er beim nächsten
Round-Robin-Umlauf wieder dran ist.

```mermaid
stateDiagram-v2
    direction LR
    [*] --> A: sched_start (cur=0)
    A --> B: yield (cur=1)
    B --> C: yield (cur=2)
    C --> A: yield, cur>=ntasks -> cur=0
    note right of C
        3 Tasks, ntasks=3
        Reihum, immer +1,
        bei Überlauf zurück auf 0
    end note
```

## K12.6 Kooperativ schlafen: `k_sleep_ms()`

Fast alle Tasks warten lieber, als dauernd `yield` zu rufen. Dafür gibt es `k_sleep_ms`,
und es ist das Vorbild für „richtiges" Verhalten in einem kooperativen System:

```c
/* Kooperativ schlafen: gibt während der Wartezeit die CPU ab. */
void k_sleep_ms(unsigned ms) {
    while (ms--) {
        unsigned t0 = TIMER;
        while ((TIMER - t0) < MS_TICKS) yield();
    }
}
```

`TIMER` ist der 32-Bit-Zyklenzähler des SoC (MMIO `0x02000010`, @27 MHz). `MS_TICKS` sind
die Takte pro Millisekunde. Entscheidend ist die innere Schleife: Solange die Millisekunde
noch nicht um ist, ruft der Task **in jeder Runde `yield()`** – er wartet also nicht
*blockierend*, sondern gibt die CPU immer wieder ab. Alle anderen Tasks kommen dadurch
regelmäßig dran. Erst wenn `MS_TICKS` Takte vergangen sind, zählt die äußere Schleife
eine Millisekunde herunter.

Zwei Feinheiten aus dem echten Code: `(TIMER - t0)` funktioniert auch über einen
**Zählerüberlauf** hinweg korrekt, weil die vorzeichenlose Subtraktion modulo 2³² rechnet.
Und `MS_TICKS` ist überschreibbar – in der Simulation mit `-DMS_TICKS=100` (`sim.sh`),
damit nicht Millionen Takte simuliert werden müssen; auf dem Board gilt `CLK_HZ / 1000`:

```c
#ifndef MS_TICKS
#define MS_TICKS  (CLK_HZ / 1000u)
#endif
```

## K12.7 Den Scheduler starten: der erste Sprung

Beim Hochlauf existiert noch kein „vorheriger Task". `sched_start` löst das elegant,
indem es den Boot-Kontext (den von `kmain`) genauso behandelt wie einen Task:

```c
static unsigned *boot_sp;                    /* Platz für den Boot-Kontext */
static void sched_start(void) {
    cur = 0;
    ctx_switch(&boot_sp, task_sp[0]);
}
```

`ctx_switch(&boot_sp, task_sp[0])` rettet den aktuellen (Boot-)Zustand nach `boot_sp` –
der wird nie wieder gebraucht – und lädt den **gefälschten** Kontext von Task 0. Dessen
`ra` ist `task_a`, also springt das abschließende `ret` von `ctx_switch` zum ersten Mal in
echten Task-Code. Ab hier läuft der Kernel. `kmain` selbst ruft das nur noch auf und
hängt danach in einer Endlosschleife, die „nie erreicht" wird:

```c
void kmain(void) {
    uart_puts("\nNanoSipeed Mini-Kernel (kooperativ) auf PicoRV32\n");
    uart_puts("Tasks: A=blink B=lauflicht C=zaehler\n\n");
    task_create(task_a);
    task_create(task_b);
    task_create(task_c);
    sched_start();
    for (;;) { }   /* nie erreicht */
}
```

## K12.8 Der Startcode `start.S`

Ganz am Anfang, direkt nach dem Reset, steht kein C, sondern Assembler. `start.S` schafft
die Grundlage, auf der C überhaupt laufen kann:

```asm
    .section .text.init
    .global _start
_start:
    la   sp, _stack_top
    /* .bss nullen (firmware.hex lädt nur initialisierte Abschnitte) */
    la   t0, _sbss
    la   t1, _ebss
1:  bgeu t0, t1, 2f
    sw   zero, 0(t0)
    addi t0, t0, 4
    j    1b
2:  call kmain
3:  j    3b        /* kmain kehrt nie zurück */
```

Drei Aufgaben:

1. **Stackpointer setzen:** `la sp, _stack_top`. `_stack_top` liefert der Linker
   (`link.ld`) als `ORIGIN(RAM) + LENGTH(RAM)`, also das obere RAM-Ende. Das ist der
   **Boot-Stack**, auf dem `kmain` und `sched_start` zunächst laufen (bis `ctx_switch` auf
   die Task-Stacks umschaltet).
2. **`.bss` nullen:** Die Schleife von `_sbss` bis `_ebss` schreibt überall 0. Nötig, weil
   `firmware.hex` nur *initialisierte* Abschnitte lädt – uninitialisierte globale Variablen
   (wie `ntasks`, `cur`, die Task-Stacks) müssen von Hand genullt werden.
3. **`kmain` rufen.** Kehrte es je zurück, fängt `j 3b` die CPU in einer sicheren
   Endlosschleife.

Der Abschnitt heißt bewusst `.text.init` und wird vom Linker-Script als Allererstes
platziert, damit `_start` an der Reset-Adresse 0 liegt:

```
.text   : { *(.text.init) *(.text*) } > RAM
```

## K12.9 ⚠️ Projektfalle: RV32I kann nicht dividieren

Das ist die lehrreichste Stelle des ganzen Kernels – eine echte Falle, über die jeder
stolpert, der für nacktes RV32I baut.

Der SoC ist ein **reines RV32I** ohne die M-Extension: `tb_soc.v` instanziiert den
PicoRV32 mit `.ENABLE_MUL(0), .ENABLE_DIV(0)`, und gebaut wird mit `-march=rv32i`,
**`-nostdlib -nostartfiles`** (`build.sh`). Damit gibt es **keine Hardware-Multiplikation
und -Division** – und weil `-nostdlib` auch die Helfer-Bibliothek libgcc weglässt, fehlen
sogar die Software-Ersatzroutinen (`__divsi3`, `__udivsi3`, `__umodsi3`). Jedes `/` oder
`%` auf Laufzeitwerten im C-Code würde den Linker mit „undefined reference" scheitern
lassen – oder, schlimmer, zur Laufzeit in einen Trap laufen.

Deshalb vermeidet der Kernel Division **überall**. An zwei Stellen sieht man das direkt:

- Im Scheduler steht `if (cur >= ntasks) cur = 0` statt `cur % ntasks` (K12.5).
- Die **Dezimalausgabe** für Task C darf nicht `v % 10` / `v / 10` benutzen. Stattdessen
  bestimmt `uart_dec` jede Ziffer durch **wiederholte Subtraktion von Zehnerpotenzen**:

```c
/* Dezimalausgabe ohne Division/Modulo (RV32I hat keine HW-Division):
   je Zehnerpotenz die Ziffer durch wiederholte Subtraktion bestimmen. */
static void uart_dec(unsigned v) {
    static const unsigned pow10[10] = {
        1000000000u, 100000000u, 10000000u, 1000000u, 100000u,
        10000u, 1000u, 100u, 10u, 1u
    };
    int started = 0;
    for (int i = 0; i < 10; i++) {
        unsigned d = 0;
        while (v >= pow10[i]) { v -= pow10[i]; d++; }
        if (d || started || i == 9) { uart_putc('0' + d); started = 1; }
    }
}
```

Die Idee: Für die Milliarder-Stelle zieht man so oft `1000000000` ab, wie es geht – die
Anzahl der Abzüge **ist** die Ziffer. Dann die Hunderter-Millionen-Stelle, und so weiter
bis zur Einerstelle. Die `started`-Variable unterdrückt führende Nullen, `i == 9`
erzwingt, dass bei `v == 0` wenigstens eine `0` ausgegeben wird. Nur Vergleiche,
Subtraktionen, ein Tabellenzugriff – nichts, was RV32I nicht beherrscht.

Auch `k_sleep_ms` ist bewusst so geschrieben, dass es **keine Laufzeit-Multiplikation**
braucht: Statt `ms * MS_TICKS` zu rechnen, zählt es `ms`-mal je eine feste Millisekunde ab
(der Kommentar im Code weist eigens darauf hin).

## K12.10 Verifiziert – in Simulation und auf echter Hardware

Der Kernel ist kein Papiermodell. Er läuft auf **demselben** PicoRV32-Kern, der auch die
Firmware des generischen SoC trägt.

**In der Simulation** baut `sim.sh` den Kernel mit kleiner Zeitkonstante und lässt ihn in
`tb_soc.v` auf dem echten `picorv32.v` laufen. Die Testbench schneidet den UART-TX
(`0x02000008`) mit und zählt die Ausgabezeilen:

```verilog
end else if (mem_addr == 32'h0200_0008) begin
    $write("%c", mem_wdata[7:0]);        // UART-TX
    if (mem_wdata[7:0] == 8'h0A) lines = lines + 1;
end
...
if (lines >= 20) begin
    $display("\n--- %0d Zeilen UART-Ausgabe, Multitasking bestaetigt ---", lines);
    $finish;
end
```

Die erwartete Ausgabe zeigt das entscheidende Merkmal – das **Interleaving** der drei
Tasks `[A]`, `[B]`, `[C]`, die wegen ihrer verschiedenen Schlafzeiten (200 / 120 / 300 ms)
in unterschiedlichem Rhythmus durcheinander melden:

```
NanoSipeed Mini-Kernel (kooperativ) auf PicoRV32
[A] blink
[B] run
[C] tick 0
[B] run
[A] blink
...
```

Wären die Tasks nicht wirklich unabhängig und würde der Kontextwechsel nicht sauber
funktionieren, käme hier nur ein einziges Präfix in Endlosschleife. Das verschränkte
`[A]`/`[B]`/`[C]` **ist** der Beweis, dass drei Stacks, `ctx_switch` und der Round-Robin
zusammenspielen.

**Auf echter Hardware** (Tang Nano 20K, generischer SoC) ist derselbe Kernel ebenfalls
verifiziert: `build.sh` erzeugt `firmware.hex`, LEDs 0–3 zeigen Blinken und Lauflicht,
und über UART (115200 Baud) erscheint dieselbe verschränkte `[A]`/`[B]`/`[C]`-Ausgabe.

## K12.11 Einordnung: die einfachste der vier OS-Varianten

Dieser Mini-Kernel ist die **Variante D** des Linux-Baukastens und bewusst der
*einfachste* Einstieg ins Thema Betriebssystem. Er zeigt den harten Kern des
Multitaskings – mehrere Stacks und einen Kontextwechsel – auf engstem Raum und ganz ohne
die großen Brocken, die echtes Linux verlangt:

- **Keine MMU, kein Speicherschutz.** Alle Tasks teilen sich denselben Adressraum; der
  PicoRV32 hat keine Memory Management Unit. Genau *diese* Lücke füllt die Variante
  „eigener MMU-Kern" ([Kapitel 7](07-rv32i-kern.md) ff.) und macht damit erst echte
  Prozesse möglich.
- **Kooperativ statt präemptiv.** Echtes Linux unterbricht Tasks per Timer-IRQ zwangsweise
  ([Kapitel 15](15-scheduler.md)). Der Ausbauweg dahin – PicoRV32 mit `ENABLE_IRQ=1` und
  `yield()` aus dem IRQ-Handler – ist in der `README.md` skizziert.
- **13 Register statt voller Trap-Rahmen.** Der schlanke Kontext aus K12.4 ist nur möglich,
  weil der Wechsel an einer Funktionsgrenze liegt. Der SBI-Trap-Rahmen aus
  [K2](K2-code-sbi.md) muss dagegen den *kompletten* Zustand an beliebiger Stelle retten –
  das ist der Unterschied zwischen kooperativ und präemptiv, einmal in Assembler
  nebeneinandergelegt.

Wer `ctx_switch`, die Task-Tabelle und den gefälschten Startkontext hier verstanden hat,
erkennt sie in jedem großen Kernel wieder – nur umgeben von MMU, Interrupts und
Scheduler-Klassen. Der nächste Schritt zum echten Linux sind genau diese Erweiterungen;
die Schwester-Varianten (`../02-buildkit`, `../03-vexriscv`, `../04-eigener-mmu-kern`)
gehen ihn.
