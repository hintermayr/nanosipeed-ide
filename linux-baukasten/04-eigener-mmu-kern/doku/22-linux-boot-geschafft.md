# Kapitel 22 – Die letzte Meile: Linux bootet durch bis `/init`

Dieses Kapitel ist das Protokoll der **letzten Meile**: vom „der Kernel wird
übergeben, tut aber scheinbar nichts" bis zum entscheidenden Satz auf der
seriellen Konsole:

```
[  134.232746] Run /init as init process
========================================
  Eigener RISC-V (RV32IMA+Sv32) bootet
  Linux -> /init laeuft im User-Mode!
========================================
```

Ein **selbst gebauter** RV32IMA-Kern mit Sv32-MMU, auf einem 8-MB-FPGA, bootet
einen echten, unmodifizierten Linux-Kernel durch die eigene Seitentabellen-Logik
bis in den **User-Mode**. Dieses Kapitel zeigt **jedes Problem, jede
Lösungsfindung und jedes Ergebnis** Schritt für Schritt – mit den Original-Logs
und den Befunden, die zur Lösung geführt haben.

> **Roter Faden.** Fast alle Bugs der letzten Meile haben **eine gemeinsame
> Wurzel**: Der Core ist ein **Multi-Cycle-Entwurf OHNE TLB** – jeder einzelne
> Speicherzugriff (Instruktion holen, laden, speichern) läuft den **vollen
> zweistufigen Sv32-Page-Walk** (zwei zusätzliche SDRAM-Lesezugriffe). Das ist
> funktional korrekt, aber **sehr langsam**. Zwei der härtesten Hänger entpuppten
> sich nicht als Logikfehler, sondern als Folgen genau dieser Langsamkeit.

---

## 22.1 Die Diagnose-Methode: die SBI als Sonde

Auf dem Board sieht man **nur die UART**. Hängt der Kernel, weiß man nicht *ob*,
*wo* oder *warum*. Der Schlüssel: Unsere **SBI-Firmware läuft in M-Mode und sieht
jeden Trap** – auch die des Kernels. Daraus wurden drei Werkzeuge:

1. **M-Trap-Diagnose** – jede *unerwartete* Ausnahme (kein normaler `ecall`) gibt
   `mcause`/`mepc`/`mtval` über die UART aus. So wurde aus „nichts" ein PC.
2. **Backtrace lesen** – der Kernel-Soft-Lockup-Watchdog druckt `epc` + Stack.
   Den `epc` haben wir mit `objdump -d vmlinux` **auf die genaue Instruktion**
   zurückgerechnet. Das ist die zentrale Technik dieses Kapitels.
3. **Gezielte Mini-Firmwares** – kleine Bare-Metal-Programme, die **eine einzige
   Hypothese** auf echter Hardware prüfen (z. B. „ist SRA arithmetisch?").

Eine wichtige Lektion vorweg zum Backtrace-Lesen:

> Der oberste `epc` ist der **echte** Steck-PC. Die Zeilen `[<...>]` darunter sind
> **Rücksprungadressen auf dem Stack** – also die Instruktion *nach* einem `jal`.
> Wer das verwechselt, sucht in der falschen Funktion (siehe 22.7).

---

## 22.2 Vorgeschichte: sechs Blocker bis zur Konsole

Bevor die zwei großen Hänger dieses Kapitels drankamen, fielen sechs Blocker –
hier kompakt, weil sie an anderer Stelle ausführlich stehen (Fehlerkatalog):

| # | Symptom | Befund | Fix | Ergebnis |
|---|---------|--------|-----|----------|
| 1 | Kernel fetcht nicht weiter | SDRAM-Adapter-FSM `A_LOW` wartete auf `!mem_valid`, das beim Page-Walk nie kam → Deadlock | `A_LOW` → `A_IDLE` **bedingungslos** (1 Takt Lücke) | Kernel bootet durch die MMU |
| 2 | Hang kurz nach `vsnprintf` | `SRAI(0xFFFFFF00,8)=0x00FFFFFF` statt `0xFFFFFFFF` → **SRA war logisch statt arithmetisch** (synth_gowin baute keinen Vorzeichen-Shifter) | explizite Vorzeichenerweiterung in `alu` | `printf`-Breitenfeld (24-bit signed) korrekt |
| 3 | Zeitlogik driftet | `time`/`cycle`-CSR nur 32-bit | 64-bit `cyclecnt`, `*h`-CSRs | `time` == CLINT `mtime` |
| 4 | `Kernel panic` in `memmap_alloc` | **SPARSEMEM** passt nicht zu 8 MB/32-bit | `FLATMEM` in der Kernel-Config | Speichermodell bootet |
| 5 | Gar keine Konsole | Kernel nutzt **DBCN** (Debug Console), nicht Legacy-`putchar` | `EXT_DBCN` in der SBI; VA→PA-Übersetzung | **voller Boot-Log erscheint** |
| 6 | Kein Scheduler-Tick | S-Timer-IRQ wurde nicht an S weitergereicht | M-Timer-IRQ → `mip.STIP` setzen (`mideleg`) | Kernel-Zeit läuft, Ticks kommen |

Nach diesen sechs lief der Boot **~17 s weit** – Version, Speicher, SBI, Konsole
`hvc0`, BogoMIPS, devtmpfs … – und blieb dann **reproduzierbar** an derselben
Stelle stehen. Hier beginnt die eigentliche Detektivarbeit.

---

## 22.3 Problem 7 – Der Clocksource-Hänger

### Symptom

Der Soft-Lockup-Watchdog meldete immer denselben Ort:

```
[  126.284960] watchdog: BUG: soft lockup - CPU#0 stuck for 112s! [swapper:1]
[  126.372031] epc : timekeeping_notify+0xc8/0x10c
[  126.433195] epc : c0086d04 ra : c0086ce8 sp : c07cde60
             ...
             status: 00000120 badaddr: 00000000 cause: 80000005
[  ...      ] [<c0086d04>] timekeeping_notify+0xc8/0x10c
[  ...      ] [<c0088af4>] __clocksource_select+0xdc/0x190
[  ...      ] [<c0393fc4>] clocksource_done_booting+0x40/0x60
```

`cause=0x80000005` = **Supervisor-Timer-Interrupt**. Der Kernel wollte gerade von
der Boot-Clocksource (`jiffies`) auf `riscv_clocksource` umschalten.

### Lösungsfindung

**Schritt 1 – den echten PC bestimmen.** `__clocksource_select+0xdc` (`0xc0088af4`)
sieht nach Schleife aus, ist aber nur die Rücksprungadresse. Der Disassembler
zeigt: Die Stelle ist das `bnez a0, ...` **nach** `jal timekeeping_notify`, und
sein Sprungziel ist der **Funktions-Epilog** (`ret`) – also *keine* Schleife.
Der echte Steck-PC ist der oberste `epc`: `timekeeping_notify+0xc8`.

**Schritt 2 – die Instruktion.** `objdump -d vmlinux` an `0xc0086d04`:

```
c0086d00:  100aa073   csrs  sstatus,s5      ; S-Interrupts WIEDER einschalten
c0086d04:  09d0d0ef   jal   c00945a0 <tick_clock_notify>   <-- hier steckt die CPU
```

Der Kern hängt **genau auf dem `jal` direkt nach dem Wieder-Einschalten der
Interrupts**. Das ist die Signatur eines **Interrupt-Sturms**: Sobald `SIE`
wieder an ist, feuert ein anstehender S-Timer sofort; der Handler kehrt nach
`0xc0086d04` zurück, der Timer steht sofort wieder an, das `jal` kommt nie dran.

**Schritt 3 – Logikfehler ausschließen.** Reihum geprüft und *verworfen*:

* `tick_clock_notify` nutzt `amoor.w` → aber `amo_compute` (`o|d`) ist korrekt und
  der `rd=x0`-Schutz greift (Mini-Firmware bestätigte AMOs).
* **SSTC?** Nutzt der Kernel `stimecmp` direkt (das unser Core ignoriert)? Nein:
  die DTB meldet `riscv,isa = "rv32ima"` (kein `sstc`), und `riscv_clock_next_event`
  nimmt den **SBI-Pfad** (`j` statt `csrw stimecmp`). Unsere Firmware bedient also
  den Timer – korrekt.
* Zwei Zähler? `time`-CSR (`cyclecnt`) und CLINT-`mtime` sind **bit-identisch**
  (beide reset→0, +1/Takt) – keine Deadline-Verschiebung daraus.

**Schritt 4 – die wahre Ursache.** Übrig bleibt: Der Core ist **zu langsam**.
Mit `CONFIG_HZ=250` ist eine Tickperiode 4 ms. Die lange kritische Sektion in
`timekeeping_notify` (`stop_machine`, `printk`, `SIE` aus) staut Ticks auf. Beim
Wieder-Einschalten versucht der hrtimer, die verpassten Ticks **aufzuholen** –
aber das Abarbeiten *eines* Ticks (Trap → MMU-Walks ohne TLB → Handler → SBI-Trap
→ zurück) dauert länger als die Tickperiode. Der hrtimer fällt mit jedem Durchlauf
**weiter zurück** → **Catch-up-Todesspirale**. Die Uhr (`rdtime`) läuft real
weiter, der PC kommt nie am `jal` vorbei.

### Fix: Mindest-Deadline-Clamp in der SBI

Die robuste Lösung sitzt in der Firmware, nicht im Kernel: Ein Hart, der eine
Interrupt-Rate nicht bedienen kann, darf **gar nicht so oft** unterbrochen werden.
In `mset_timer` (boot_sd.c) wird jede angeforderte Deadline auf **mindestens
`jetzt + 100 ms`** angehoben:

```c
#define MIN_DELTA 2700000ull   /* ~100 ms @ 27 MHz: >> Handler-Laufzeit */
static void mset_timer(unsigned lo, unsigned hi){
    unsigned long long req   = ((unsigned long long)hi<<32)|lo;
    unsigned long long floor = rd_mtime() + MIN_DELTA;
    if (req < floor) req = floor;          /* Deadline in der Vergangenheit -> anheben */
    ...                                     /* mtimecmp = req; MTIE an; STIP loeschen */
}
```

Das kappt die IRQ-Rate **HZ-unabhängig** auf ≤ ~10/s und gibt dem Kernel echte
Laufzeit zwischen den Ticks. Die **Uhrzeit bleibt exakt** (der Kernel liest
`rdtime` direkt) – nur die Tick-*Granularität* wird grob, was fürs Booten egal ist.

### Ergebnis

```
[Timer-Clamp aktiv: Deadline war Vergangenheit -> +100ms (langsamer Core ohne TLB)]
[    8.177652] clocksource: Switched to clocksource riscv_clocksource
```

Der Marker beweist die Diagnose (der Kernel forderte tatsächlich eine Deadline in
der Vergangenheit an), und der Clocksource-Wechsel **gelingt**. Der alte Hänger
ist weg.

---

## 22.4 Problem 8 – Jitterentropy frisst den Boot

### Symptom

Direkt dahinter der nächste Dauer-Hänger – an völlig anderer Stelle:

```
[  252.121499] epc : jent_delta+0x28/0x68
[  252.153825]  ra : jent_stuck+0x64/0x10c
[  252.573592] [<c0248910>] jent_entropy_init+0x16c/0x410
[  252.606124] [<c03a2520>] jent_mod_init+0x8c/0xf4
[  254.715270] BUG: workqueue lockup - pool cpus=0 ... stuck for 238s!
```

Über **192 s hinweg** steckte die CPU in `jent_entropy_init` → `jent_stuck` →
`jent_delta`, und Workqueue-Lockups häuften sich.

### Lösungsfindung

`jent_entropy_init` ist der **Power-Up-Selbsttest der Jitterentropy-RNG** (SP800-90B):
er misst CPU-Timing-Jitter über **1024** Runden `SHA3`/`keccak` + Speicherzugriffe.
Zwei Dinge treffen hier aufeinander:

* **Wieder der TLB-lose Core**: jede der tausenden `keccakf`-Runden läuft über die
  MMU ohne Cache → Minuten statt Millisekunden.
* **Determinismus**: Ein so regelmäßiger Core liefert kaum „Jitter" → `jent_stuck`
  schlägt ständig an, der Test kriecht durch alle Iterationen.

Per Config abschalten? Geprüft und **verworfen**: `CONFIG_CRYPTO_RNG_DEFAULT`
zieht `CRYPTO_DRBG_MENU`, das `CRYPTO_JITTERENTROPY` **zwingend** `select`ed – und
viele Crypto-Nutzer ziehen wiederum den Default-RNG. Sauber deaktivieren geht nicht.

### Fix: den Selbsttest überspringen (Kernel-Patch)

Der chirurgische Eingriff – `jent_entropy_init` meldet sofort Erfolg
(`linux/patches/0001-jitterentropy-selbsttest-ueberspringen.patch`, idempotent von
`build-kernel.sh` angewendet):

```c
int jent_entropy_init(void *hash_state)
{
    struct rand_data ec = { 0 };
    /* ... Multi-Cycle-Core OHNE TLB: Selbsttest dauert Minuten und haengt den
     * Boot (jent_stuck/Workqueue-Lockups). Jitter hier ohnehin nicht
     * aussagekraeftig -> Selbsttest ueberspringen, Erfolg melden. */
    return 0;
    ...
}
```

Vertretbar für ein Lehr-/Hobby-Board: Die RNG registriert sofort, der Boot läuft
weiter. Sicherheitskritische Entropie steht hier ohnehin nicht zur Debatte.

### Ergebnis

```
[  134.154364] Freeing unused kernel image (initmem) memory: 200K
[  134.232746] Run /init as init process
...
  Eigener RISC-V (RV32IMA+Sv32) bootet
  Linux -> /init laeuft im User-Mode!
```

Kein jent-Hang mehr – der Kernel initialisiert vollständig und **übergibt an
`/init` im User-Mode**.

---

## 22.5 Ein Praxis-Fallstrick: Flashen tötet die UART

Zwischen den Software-Fixes stand ein hartnäckiges Hardware-Detail: Der FT2232
hat **ein JTAG- und ein UART-Interface auf demselben Chip**. Ein **SRAM-Flash
über JTAG** ließ das UART-Interface-B **verstummen** – und ein SRAM-Load startete
das bereits hängende System nicht sauber neu (der FPGA war beim Flashen „busy").

**Lösung des Henne-Ei-Problems:** Bitstream **in den persistenten SPI-Flash**
schreiben (`openFPGALoader -f`), dann **per USB-C neu starten**. Das Board lädt
den Bitstream beim Einschalten **selbst aus dem Flash** – ganz ohne JTAG, daher
bleibt die UART lebendig, und Core + SDRAM sind garantiert frisch zurückgesetzt.

Das ist die verlässliche Routine für jede neue Firmware-Version:

```
openFPGALoader -f -b tangnano20k sd_linux.fs   # in den Flash
#   -> USB-C aus/an (Power-Cycle)
cat /dev/ttyUSB1                                # UART lebt, frischer Boot
```

---

## 22.6 Das Gesamtergebnis

| Ebene | Status |
|-------|--------|
| Eigener RV32IMA-Kern (ISA, M/S/U, Sv32) | ✅ Simulation + Board |
| CLINT/PLIC, 32-bit-SDRAM-Controller | ✅ am Board |
| SBI (Konsole DBCN, Timer, RFENCE, Base) | ✅ am Board |
| Linux-Kernel 6.6.52 (rv32ima, FLATMEM) | ✅ gebaut & geladen (SD/FAT32) |
| Boot durch die **eigene Sv32-MMU** | ✅ relocate + `satp` + Page-Walks |
| Clocksource-Wechsel | ✅ `riscv_clocksource` |
| **Übergabe an `/init` (User-Mode)** | ✅ **läuft** |

Der **gesamte selbst gebaute Stack** – jede Logikzelle, jede Zeile Verilog, die
komplette SBI-Firmware – trägt einen echten Linux-Kernel **bis ins Userland**.

## 22.7 Was man mitnimmt

* **Rechne `epc` auf die Instruktion zurück.** Erst der Disassembler verrät, ob
  ein Hänger eine Schleife, ein Interrupt-Sturm oder ein echter Fault ist. Und:
  oberster `epc` = echter PC, `[<...>]` darunter = Rücksprungadressen.
* **Ein langsamer Core ist eine eigene Fehlerklasse.** Kein Logikbug, aber Timer
  und Timing-Selbsttests brechen, wenn das Abarbeiten länger dauert als die
  erwartete Periode. Zwei der härtesten Blocker hatten **dieselbe** Wurzel: **kein
  TLB**. Der naheliegende nächste Schritt für mehr Tempo wäre genau das – ein TLB.
* **Fixe dort, wo es robust ist.** Der Timer-Clamp sitzt in der SBI (M-Mode), nicht
  im Kernel – damit gilt er HZ-unabhängig und überlebt jeden Kernel-Neubau.
* **Kenne deine Hardware-Macken.** Das FT2232-Flash-tötet-UART-Problem kostet
  ohne das Flash-Rezept (22.5) viele ratlose Minuten pro Versuch.
