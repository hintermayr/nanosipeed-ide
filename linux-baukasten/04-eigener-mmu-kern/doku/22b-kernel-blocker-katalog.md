# Kapitel 22b – Der vollständige Blocker-Katalog: acht Bugs zwischen Kernel und Konsole

[Kapitel 22](22-linux-boot-geschafft.md) zeigte das Ziel – `Run /init as init
process` – und erzählte zwei der acht Blocker (den Clocksource-Hänger und
Jitterentropy) ausführlich. Dieses Kapitel ist das **vollständige Protokoll**:
jeder einzelne Blocker auf dem Weg vom frisch gebauten Kernel-Image bis zur
laufenden Konsole, nach demselben Schema **Problem → Analyse → Lösung**, mit den
**echten Logs** vom Board und den Fixes Schritt für Schritt.

Eines vorweg, denn es ist die wichtigste Lehre des ganzen Kapitels: **Die zwei
schwersten Bugs liefen in der Simulation fehlerfrei.** Sie traten erst auf dem
echten FPGA auf. Ein Simulator prüft die *Logik* eines Verilog-Modells; er prüft
nicht, was die Synthese daraus macht, und er reproduziert nicht jedes
1-Takt-Rennen eines mehrzyklischen Kerns unter dem exakten Zugriffsmuster, das
ein 5-MB-Kernel erzeugt. Wer nur simuliert, findet diese Klasse von Fehlern nie.

Darum beginnt dieses Kapitel nicht mit einem Bug, sondern mit dem **Werkzeug**,
das sie überhaupt sichtbar machte.

---

## 22b.1 Die Diagnose-Werkzeuge: debuggen ohne JTAG-Debugger

Für diesen selbst gebauten SoC gibt es keinen gdb-Stub, kein OpenOCD-Register-Peek
in den laufenden Kern. Es gibt eine serielle Leitung und sechs LEDs. Daraus wurde
eine kleine Diagnose-Werkstatt gebaut:

**1. Der PC-Sampler (M-Timer).** Die Boot-Firmware (`boot_sd.c`) armt einen
Maschinen-Timer, der alle paar Millisekunden zuschlägt – auch während Linux im
S-Mode läuft (M-Interrupts greifen immer, solange `priv < M`). Der Handler druckt
den unterbrochenen Programmzähler (`mepc`) plus ein Flag `b/p` (bare/paging, aus
`satp`). So entsteht eine **Spur, wo der Kernel gerade steckt**.

**2. Der Dedup-Trick (ein hart erkämpftes Detail).** Die erste Version druckte
*jedes* Sample. Das hatte zwei fatale Nebenwirkungen:

* Es **flutete die UART** (~10 000 Zeichen/s) und brachte die FT2232-Brücke zum
  Verstummen – „Board still" war dann gar kein CPU-Hang, sondern ein
  Brücken-Wedge.
* Noch schlimmer: Ein Timer-IRQ, der *in* eine enge Store-Schleife (`clear_bss`)
  feuert, **verfälschte deren Ablauf** – der PC klebte scheinbar 175 s lang bei
  einer Adresse, die in Wahrheit in Millisekunden durchlief.

Die Lösung: den PC **nur bei Änderung** drucken, dazu ein seltener Herzschlag.
Erst damit war die Spur glaubwürdig.

**3. Der Hardware-Wedge-Detektor (LEDs).** Parallel zählt im Board-Top ein
Register die Befehls-Fetches (`fetch_stb = mem_valid & mem_instr & mem_ready`) und
latcht bei jedem neuen Stall-Maximum den FSM-Zustand des Kerns. Das Ergebnis geht
auf die LEDs:

```
led = ~{ pll_lock, fetch_heartbeat, wedge_state[3:0] };
```

Das ist CPU-**unabhängig**: Selbst wenn der Kern komplett festhängt und nichts
mehr über die UART kommt, zeigen die LEDs, *ob* er noch Befehle holt und *in
welchem FSM-Zustand* er zuletzt feststeckte. Diese vier LED-Bits lösten später den
zentralen Bug.

**4. Die Replik-Firmware.** Wenn ein Verdacht auf eine bestimmte Kernel-Phase
fiel (z. B. `clear_bss`), wurde diese Phase als winzige Bare-Metal-Firmware
**nachgebaut** und isoliert vermessen – ohne Linux, ohne SD-Laden, sofort
bootend. So ließ sich „Kern+SDRAM sind schuld" sauber bestätigen oder ausschließen.

**5. Die Hardware-Regel, die alles durchzieht:** Das FT2232 ist ein Dual-Chip
(ttyUSB0 = JTAG, ttyUSB1 = UART). Ein JTAG-Flash über ttyUSB0 bringt ttyUSB1 zum
Verstummen, bis **USB-C einmal aus- und wieder eingesteckt** wird. Jede
Board-Iteration folgt darum: *erst flashen (UART-Port zu), dann Power-Cycle, dann
mitlesen.*

Mit dieser Werkstatt im Rücken – hier sind die acht Blocker.

---

## 22b.2 Blocker 0 – Die Relocation-Falle: wenn die Diagnose den Fehler stiehlt

### Symptom

Nach dem Einschalten der MMU war sofort Schluss. Mit der schärfsten
Diagnose-Einstellung (`medeleg = 0` – *alle* Exceptions landen zur Inspektion im
M-Mode) feuerte im selben Moment:

```
[M-TRAP] mcause=0x0C (Instruction Page Fault) mepc=0x80000098 satp=0x80080528
```

### Analyse

`mcause 0x0C` ist ein **Instruction Page Fault**, und `mepc=0x80000098` zeigt auf
die erste Instruktion *nach* dem `csrw satp` im Kernel-Head. Ein manueller Walk
durch die Seitentabelle (die Firmware kann das) ergab: Der Eintrag für diese
Adresse war schlicht `0x00000000` – **ungemappt**.

Das sieht nach einem Bug aus, ist aber **Absicht des Kernels**. Der RISC-V-Linux-
Head-Code benutzt einen Relocation-Trick: Er lädt `satp` mit einer
Trampolin-Seitentabelle, die **nur den virtuellen** Kernelbereich abbildet, nicht
die physische Identität. Der nächste Fetch an der physischen Adresse *soll*
faulten; der vorher gesetzte `stvec` fängt diesen Fault im S-Mode ab und springt
damit an die **virtuelle** Fortsetzung. Der Fault ist das Sprungbrett.

```
0x90  sfence.vma
0x94  csrw satp, a0        ; Paging an (Trampolin)
0x98  auipc a0, 0          ; erster Fetch danach -> SOLL faulten
```

Mit `medeleg = 0` stahl der M-Mode genau diesen Fault. Der S-Mode-Handler bekam
ihn nie – **die Relocation konnte nie stattfinden.**

### Lösung

Der Instruction Page Fault (Bit 12) **muss an S delegiert** werden, zusammen mit
den anderen Fault-Ursachen, die Linux selbst behandelt:

```c
medeleg = 0xB1FB;   // Bits 0,1,3,4,5,6,7,8,12,13,15
// delegiert u.a. Bit12 = Instruction Page Fault (Relocation!)
// NICHT delegiert: Bit2 Illegal (Diagnosenetz), Bit9 S-ecall (=SBI), Bit11 M-ecall
```

Damit war der M-Trap weg, und die Relocation griff. **Lehre:** Ein Diagnose-Modus,
der *alles* abfängt, kann die normale Funktion zerstören, die er beobachten soll.
Die richtige Einstellung delegiert die erwarteten Faults und fängt nur die
*unerwarteten* ab.

---

## 22b.3 Blocker 1 – Der A_LOW-Handshake-Deadlock (der zentrale Bug)

### Symptom

Nach dem Relocation-Fix lief der Kernel weiter – und blieb dann **hart** stehen.
Kein SBI-Aufruf, kein Trap, keine Reaktion auf Interrupts. Der PC-Sampler feuerte
einen letzten Treffer direkt nach der Paging-Aktivierung und dann: Stille.

```
0xC0000098p        <- 1 Sample, Paging an
(dann nichts mehr)
```

Dass der M-Timer danach *nicht* mehr feuerte, war der entscheidende Hinweis: Der
Kern kam nicht einmal mehr an eine Befehlsgrenze, an der ein Interrupt greifen
könnte. Ein **harter Wedge**.

### Analyse: die LEDs verraten den Zustand

Hier zahlte sich der LED-Wedge-Detektor aus. Nach dem Hang las das Board:

```
LED6 an      pll_lock = 1          (Takt lebt)
LED5 statisch Fetch-Heartbeat steht (CPU holt KEINE Befehle mehr)
LED1 an, LED4/3/2 aus  ->  wedge_state = 0b0001 = 1 = S_FWAIT
```

`S_FWAIT` ist der Zustand, in dem der Kern auf das `mem_ready` eines
**Instruktions-Fetches** wartet. Er wartet ewig. Gegenüber stand der
SDRAM-Adapter – und dessen FSM hatte einen Zustand `A_LOW` mit dieser Zeile:

```verilog
A_LOW: if (!mem_valid) astate <= A_IDLE;   // <-- die Falle
```

Der Adapter wartete also darauf, dass der Kern `mem_valid` auf 0 zieht. Beim
**Sv32-Page-Walk** aber setzt der Kern in den Zuständen `S_TR_L1W/L2W` im selben
Takt `mem_valid <= 0` und – über den `do_dispatch`-Pfad – `mem_valid <= 1`. In
Verilog sind das nicht-blockierende Zuweisungen: die letzte gewinnt, `mem_valid`
**bleibt high**. Der Adapter sah die Deassertion nie:

```
Kern (S_FWAIT):      wartet auf mem_ready vom Adapter
Adapter (A_LOW):     wartet auf !mem_valid vom Kern
                     -> keiner gibt nach = Deadlock
```

Das traf **jeden übersetzten Zugriff** – der allererste Paging-Fetch nach der
Relocation (um `0xC0000098`) blieb hängen. In der Simulation trat es **nie** auf,
weil die Core-only-Testbänke (`test_mmu_exec`) diesen A_LOW-Adapter gar nicht
enthalten.

Dass es kein Durchsatzproblem war, bewies die Replik-Firmware `boot_sdramloop.c`,
die `clear_bss` exakt nachbaute:

```
iter = 0xD2E2 (54002 exakt)   takte = 0x163DE4 (~54 ms)   -> FERTIG
```

Kern und SDRAM führten dieselbe Schreibschleife in 54 ms einwandfrei aus. Der
Hang lag **nicht** an Geschwindigkeit, sondern am Handshake.

### Lösung

Der Adapter darf nicht auf `!mem_valid` warten. Ein **einziger** Gap-Takt in
`A_LOW` genügt als Doppelstart-Schutz – in ihm quittiert der Kern, im folgenden
`A_IDLE` ist `mem_valid` dann aktuell:

```verilog
A_LOW: astate <= A_IDLE;   // bedingungslos, genau EIN Takt Luecke
```

Der Fix kam in **beide** SoC-Tops (`soc_linux_top32.v` und `soc_sdlinux_top.v`).
Regression `sim_m9b2`: unverändert `PASS 11/11` (normale Zugriffe und Byte-RMW
laufen weiter, kein Doppelstart).

### Ergebnis

Schlagartig lief der Kernel durch die MMU:

```
0xC036EBxx  p     <- virtuelle Adressen, Paging aktiv
[SBI: erster ecall eid=0x00000010]   <- Kernel spricht mit unserer SBI!
```

Der Kernel erreichte die SBI-Base-Probe und war damit **Millionen Befehle tief**
im Boot – der mit Abstand weiteste Punkt bis dahin.

---

## 22b.4 Blocker 2 – `SRA` synthetisierte logisch statt arithmetisch

### Symptom

Nach dem A_LOW-Fix hängte der Kernel an einer neuen Stelle: in `number()`, der
Ganzzahl-Formatierung von `vsnprintf`, beim Formatieren der allerersten
Boot-Meldung:

```
pr_info("SBI specification v%lu.%lu detected\n", major, minor);
```

Der Register-Dump zeigte den Padding-Zähler `a1` bei **~16,7 Millionen**
(`0xFFCF26`), herunterzählend in einer Endlosschleife.

### Analyse

`struct printf_spec` speichert `signed int field_width : 24` – ein 24-Bit-Bitfeld.
Für `"%lu"` (ohne Breitenangabe) ist `field_width = -1`, in 24 Bit also `0xFFFFFF`.
Beim Entpacken macht der Compiler daraus `int fw = spec.field_width;` – ein
`srai`-Shift, der das Vorzeichen korrekt auf `-1` erweitern **müsste**.

Der Verdacht fiel auf genau diesen arithmetischen Rechtsshift. Ein
Mikro-Test (`boot_sratest.c`) bestätigte es auf dem Silizium:

```
SRAI(0xFFFFFF00, 8)  =  0x00FFFFFF   (FALSCH)
erwartet:               0xFFFFFFFF
```

Die Zeile im Kern lautete:

```verilog
3'b101: alu = f7[5] ? ($signed(x_rs1) >>> shamt) : (x_rs1 >> shamt);
```

In iverilog ist das korrekt arithmetisch. Aber **`synth_gowin` baute daraus einen
rein logischen Shifter** – das Vorzeichen ging bei der Zuweisung des
signed-`>>>`-Ausdrucks an das unsigned `reg alu` verloren. `SRAI(0xFFFFFF00,8)`
füllte oben mit Nullen statt Einsen.

Die Wirkung auf Linux: `field_width` wurde `0x00FFFFFF = 16 777 215` statt `-1`,
und `while (--field_width >= 0)` lief 16,7 Millionen Mal. Der `a1`-Wert `0xFFCF26`
war genau dieses `0xFFFFFF` minus der bereits gezählten Iterationen. Die
Diff-Tests gegen PicoRV32 (Band 1) hatten negative `SRA`-Werte nie abgedeckt –
darum blieb der Bug bis hierher unsichtbar.

### Lösung

Explizite 64-Bit-Vorzeichenerweiterung plus logischer Shift – synthese-sicher:

```verilog
3'b101: alu = f7[5]
    ? (({{32{x_rs1[31]}}, x_rs1} >> shamt) & 32'hFFFFFFFF)
    : (x_rs1 >> shamt);
```

### Ergebnis

```
SRAI(0xFFFFFF00, 8) = 0xFFFFFFFF   OK
field_width = -1                   OK
```

`vsnprintf` lief durch, und die SBI-Konsole druckte die erste echte Zeile. Dies
war – nach A_LOW – der **zweite Silizium-Bug**, der in der Simulation unsichtbar
war.

---

## 22b.5 Blocker 3 – `rdtime` ≠ CLINT-`mtime`: die Zeit driftet

### Symptom

Weiter im Boot, dann ein Soft-Lockup beim Umschalten der Zeitquelle:

```
watchdog: BUG: soft lockup ... timekeeping_notify+0xc8
```

### Analyse

Die RISC-V-Spezifikation verlangt: Das `time`-CSR (`rdtime`) **muss** denselben
Zähler liefern wie die CLINT-`mtime`. In unserem Kern lief der interne `cyclecnt`
(hinter `rdtime`) **ab Power-On**, die CLINT-`mtime` dagegen **ab `resetn`**. Zwei
Zähler, die um die Reset-Dauer auseinanderliefen. Linux nahm `rdtime` als
Clocksource, programmierte Deadlines aber gegen CLINT-`mtimecmp` – die beiden
drifteten, und `__clocksource_select → timekeeping_notify` hängte.

### Lösung

`cyclecnt` mit demselben `resetn` takten wie die CLINT-`mtime` – damit sind beide
bit-identisch:

```verilog
if (!resetn) cyclecnt <= 0;
else         cyclecnt <= cyclecnt + 1;
```

### Ergebnis

```
[8.17] clocksource: Switched to clocksource riscv_clocksource
```

Die Zeitquelle schaltete sauber um.

---

## 22b.6 Blocker 4 – `FLATMEM` statt `SPARSEMEM`

### Symptom

```
Kernel panic ... __populate_section_memmap -> memmap_alloc
```

### Analyse

Ein Stack-Walk führte die Panic-Kette auf `start_kernel → setup_arch →
sparse_init → __populate_section_memmap → panic` zurück. **SPARSEMEM** verwaltet
den Speicher in Sektionen und braucht dafür eine `mem_map`-Struktur, die bei nur
8 MB RAM (Kernel allein ~5,6 MB) nicht mehr unterzubringen war.

### Lösung

Das flache Speichermodell in der Kernel-Config:

```
CONFIG_FLATMEM_MANUAL=y
# CONFIG_SPARSEMEM_MANUAL is not set
```

`FLATMEM` braucht nur eine einzige, ~128 KB kleine `mem_map`.

### Ergebnis

```
Memory: 2584K/8192K available (...)
```

Das Speichermodell bootete durch.

---

## 22b.7 Blocker 5 – Die Konsole bleibt stumm: `DBCN` statt Legacy-`putchar`

### Symptom

Der Kernel lief (laut PC-Sampler) tief in den Boot, aber es kam **kein einziges
Zeichen** auf der seriellen Konsole an.

### Analyse

Unsere SBI implementierte anfangs nur die **Legacy**-Konsole (`eid=1`,
`console_putchar`). Moderne Kernel (6.6) sprechen die Konsole aber über die
**DBCN**-Erweiterung (Debug Console, `eid = 0x4442434E`) an. Fehlt DBCN, schreibt
der Kernel ins Leere.

### Lösung

`EXT_DBCN` in der SBI implementieren – inklusive der Adressumrechnung
(virtuelle Kernel-Adressen `≥ 0xC0000000` zurück nach physisch):

```c
case EXT_DBCN:            // 0x4442434E
    if (fid == 0) {       // console_write(len, addr_lo, addr_hi)
        unsigned addr = a1;
        if (addr >= 0xC0000000u) addr -= 0x40000000u;  // VA -> PA
        for (...) uart_putc(((char*)addr)[i]);
    }
    // fid 2 = console_write_byte
    // + in probe_extension melden!
```

### Ergebnis

```
printk: console [hvc0] enabled
```

Der volle Boot-Log erschien.

---

## 22b.8 Blocker 6 – Kein Scheduler-Tick: der Timer-IRQ muss zu S

### Symptom

Die Konsole lief, aber die Kernel-Zeit stand – kein periodischer Tick, kein
Fortschritt in zeitgesteuerten Phasen.

### Analyse

Linux armt seinen Timer über `sbi_set_timer`. Der eigentliche Interrupt kommt aber
als **Maschinen**-Timer-IRQ (MTIP) im M-Mode an. Er muss als **Supervisor**-Timer-
IRQ (STIP) an S weitergereicht werden, sonst sieht der Kernel ihn nie.

### Lösung

Im M-Timer-Handler den M-Timer abschalten und den S-Timer-Pending setzen; die
Delegation macht `mideleg`:

```c
// im M-Timer-Handler:
csrc mie, MTIE;     // Maschinen-Timer aus
csrs mip,  STIP;    // Supervisor-Timer-Pending setzen
// einmalig: mideleg = 0x222  (STIP an S delegiert)
```

### Ergebnis

Der Kernel-Tick lief, zeitgesteuerte Boot-Phasen kamen voran – bis zu den beiden
letzten Blockern.

---

## 22b.9 Blocker 7 und 8 – Clocksource-Clamp und Jitterentropy

Diese beiden sind in [Kapitel 22](22-linux-boot-geschafft.md) ausführlich erzählt;
hier nur die Kurzfassung, damit der Katalog vollständig ist:

* **Blocker 7 – Clocksource-Hänger (`timekeeping_notify`).** Der mehrzyklische,
  TLB-lose Kern konnte einen Timer-Tick nicht in einer `HZ=250`-Periode (4 ms)
  abarbeiten → Catch-up-Interrupt-Sturm. **Fix:** ein Mindest-Deadline-Clamp in
  der SBI (`MIN_DELTA`), der die IRQ-Rate kappt; die Uhr (`rdtime`) bleibt exakt.
  → siehe Kapitel 22.3. *(Mit dem TLB aus [Kapitel 24](24-tempo-tlb-takt.md) ist
  die Ursache entschärft – der Clamp bleibt als Sicherheitsnetz.)*
* **Blocker 8 – Jitterentropy.** Der Power-Up-Selbsttest (1024 Runden SHA3 durch
  die damals TLB-lose MMU auf einem deterministischen Kern) hängte `jent_stuck`
  über 190 s. Per Config nicht abschaltbar. **Fix:** ein kleiner Kernel-Patch, der
  `jent_entropy_init()` früh `return 0;` gibt, idempotent vom Build-Skript
  angewendet. → siehe Kapitel 22.4.

Nach diesen acht fiel die letzte Marke:

```
[134.23] Run /init as init process
```

---

## 22b.10 Das Muster: warum die Simulation nicht reichte

Von den acht Blockern (plus der Relocation-Falle) ordnen sich die Ursachen in drei
Klassen:

| Klasse | Blocker | in iverilog sichtbar? |
|---|---|---|
| **Synthese-/Silizium-Verhalten** | 1 (A_LOW-Deadlock), 2 (SRA logisch) | **nein** – erst auf dem FPGA |
| **Kern-/SBI-Semantik** | 0 (Relocation), 3 (Zeit-Drift), 5 (DBCN), 6 (Timer) | teils (mit passendem Testbett) |
| **Kernel-Konfiguration** | 4 (FLATMEM), 7 (Clamp), 8 (jent) | nein – Laufzeitverhalten |

Die beiden teuersten Bugs – A_LOW und SRA – gehören in die erste Klasse. Beide
waren in der Verilog-Simulation **nachweislich korrekt**:

* Der **A_LOW-Deadlock** entstand aus einem 1-Takt-Rennen nicht-blockierender
  Zuweisungen, das nur unter dem exakten Page-Walk-Zugriffsmuster auftrat – und
  die Core-only-Testbänke hatten den Adapter gar nicht.
* Der **SRA-Bug** war ein reiner Synthese-Effekt: `synth_gowin` übersetzte einen
  in iverilog korrekten `>>>`-Ausdruck in einen logischen Shifter.

Die Konsequenz für die Methodik dieses Projekts: Simulation beweist die *Logik*,
aber **nur das Board beweist die Implementierung**. Die selbst gebaute
Diagnose-Werkstatt aus 22b.1 – PC-Sampler mit Dedup, LED-Wedge-Detektor,
Replik-Firmware – war kein Beiwerk, sondern die Voraussetzung, diese Fehlerklasse
überhaupt zu finden. Der LED-Wert `wedge_state = S_FWAIT` zeigte in einer Sekunde,
was Stunden an Quellcode-Lesen nicht gezeigt hätten: *wo* der Kern wartet.

> **Was man mitnimmt:** Ein Bug, der in der Simulation nicht auftritt, ist nicht
> abwesend – er ist nur unsichtbar. Für Logik, die auf echtes Silizium geht,
> braucht es Beobachtbarkeit *in der Hardware*: ein paar LEDs und ein
> Timer-Sampler können mehr wert sein als der schönste Testbench.
