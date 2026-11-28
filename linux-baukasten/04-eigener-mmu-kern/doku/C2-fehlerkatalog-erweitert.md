# C2 – Fehlerkatalog, erweitert: die Fallen aus der Praxis

Anhang C hat die erste Welle der Stolpersteine gesammelt. Dieser erweiterte Katalog
**ergänzt** sie: er schärft die alten Einträge mit den Details, die beim zweiten
Hinsehen sichtbar wurden (genaue Register, genaue Zustände, genaue Zahlen), und er
nimmt die **neueren Fallen** auf – vor allem jene aus den Peripherie-Modellen, der
seriellen Kette und dem Linux-Bau, die erst beim Ausbau des SoC auftraten.

> **Lesart jeder Zeile:** **Symptom** → was man sieht. **Ursache** → warum es
> passiert. **Lösung** → was real geholfen hat. Jede Falle hier ist in Code oder
> Doku dieses Projekts belegt; nichts ist konstruiert. Wo sinnvoll, steht ein
> Kapitelverweis.
>
> Legende der Symbole: ⚠️ echte Falle, in die wir liefen · 💡 Hintergrund/Warum ·
> 🔧 konkreter Handgriff.

Die Gruppen folgen dem Weg des Projekts von unten nach oben: vom **FPGA und Takt**
über die **Peripherie-Modelle** und das **Bare-Metal-C** bis zum **Linux-Bau**, der
**Board-Bedienung** und schließlich den **ehrlich offenen Punkten**.

---

## 1. FPGA, Synthese und Takt

Diese Gruppe entscheidet, ob das Design überhaupt **passt** und ob der Chip
**zuverlässig** rechnet. Alle drei Fallen traten beim Bau von `soc_linux_top32`
bzw. `soc_sdram_board` real auf.

| ⚠️ Symptom | 💡 Ursache | 🔧 Lösung |
|---|---|---|
| nextpnr meldet **LUT4 149 %** (nach dem ersten Fix-Versuch sogar 151 %); das Design passt nicht in den GW2A. | Das Boot-RAM lag mit **bedingtem** Leseport im großen Bus-Always-Block. Die Synthese erkennt daraus kein Block-RAM-Muster und baut die 32 768 Worte aus **LUTs** statt aus BSRAM. | Das RAM in einen **eigenen** Always-Block ziehen und den Leseport **bedingungslos** jeden Takt registrieren: `bram_do <= bram[bram_widx];`. Dann inferiert Gowin BSRAM. ([V7](V7-soc-bus-detail.md), [Kap. 14](14-soc-top.md), [K6](K6-code-sdram32.md)) |
| `gowin_pack`/Platzierung bricht ab: **VCO = 432 MHz not in range 500–1250 MHz**. | Die rPLL-VCO liegt mit 27 MHz und `ODIV_SEL=16` bei **432 MHz** – unter der Untergrenze des Oszillators. | `ODIV_SEL` von **16 auf 32** erhöhen: `VCO = 27 × 32 = 864 MHz`, mitten im gültigen Band. Der **Ausgangstakt bleibt 27 MHz**. ([V9](V9-pll-takt-detail.md)) |
| Wunschtakt **60 MHz** nie stabil; Timing-Report bleibt rot, Rechenfehler. | Der **mehrzyklige** RV32-Kern erreicht laut nextpnr nur **f_max ≈ 38 MHz**. 60 MHz liegen weit darüber – der kritische Pfad hält die Flanke nicht. | Board **bewusst mit 27 MHz** takten (klar unter 38 MHz). Der Report zeigt dann `PASS at 27.00 MHz`. ([G5](G5-pipelining-timing.md), [V9](V9-pll-takt-detail.md)) |

### 1.1 Im Detail: der BSRAM-Leseport

Block-RAM im FPGA hat einen **getakteten** Leseport, der sich nicht abschalten
lässt. Schreibt man den Verilog-Code so, dass dieser Leseport *immer* registriert
wird – ohne eine `if`-Bedingung davor – trifft man genau das Muster, das die
Synthese nach BSRAM abbildet. So steht es im `soc_linux_top32`:

```verilog
// Boot-BRAM (eigener Block mit unbedingtem registriertem Leseport -> BSRAM)
reg [31:0] bram [0:BRAM_WORDS-1];
reg  [31:0] bram_do;
always @(posedge clk) begin
    if (sel_ram && is_write) begin
        if (mem_wstrb[0]) bram[bram_widx][7:0]   <= mem_wdata[7:0];
        // ... weitere Byte-Lanes ...
    end
    bram_do <= bram[bram_widx];   // bedingungslos, jeden Takt
end
```

Entscheidend ist die **letzte Zeile außerhalb jeder Bedingung**: Jeder `if` davor
zwingt die Synthese zurück in Logik (LUT-RAM) und sprengt die Auslastung. Das
Schreiben darf bedingt sein, das Lesen nicht.

### 1.2 Im Detail: VCO versus Ausgangstakt

Eine rPLL hat zwei Takte, die man auseinanderhalten muss: die **interne VCO** und
den **Ausgangstakt**. Die VCO muss im Band **500–1250 MHz** schwingen; der Ausgang
wird daraus heruntergeteilt. Mit `ODIV_SEL=16` landet die VCO bei 432 MHz – gültig
*aussehender* Ausgangstakt, aber **ungültige VCO**. Erst `ODIV_SEL=32` bringt die
VCO auf 864 MHz:

```verilog
rPLL #(
    .FCLKIN("27"),
    .IDIV_SEL(0),       // /1
    .FBDIV_SEL(0),      // x1  -> CLKOUT = 27 MHz
    .ODIV_SEL(32),      // VCO = 27*32 = 864 MHz (gueltig: 500-1250 MHz)
    // ...
) u_pll ( .CLKIN(clk27), .CLKFB(1'b0), /* ... */ );
```

> 🔧 **Merksatz Takt:** Erst `f_max` aus dem Report ablesen, **dann** den Board-Takt
> *darunter* wählen – nie umgekehrt. Und: Ein PLL-Ausgangstakt kann gültig sein,
> obwohl die **interne VCO** es nicht ist; immer **beide** prüfen.

---

## 2. Peripherie-Simulationsmodelle

Die Verhaltensmodelle (`sd_model_multi.v`, `w5500_model.v`, `i2c_slave_model.v`)
sollen die echte Hardware *nachstellen*. Jede dieser Fallen entstand, weil das
Modell das Protokoll an **einer** Stelle anders interpretierte als die Firmware –
und der Testbench-Durchlauf dann falsch lief, ohne „kaputt" zu wirken.

| ⚠️ Symptom | 💡 Ursache | 🔧 Lösung |
|---|---|---|
| SD-CMD17-Test liest **immer denselben falschen Block** (z. B. Block 255), FAT-Parsing scheitert. | Das SD-Modell zog die Blocknummer aus den **falschen Bytes** des 6-Byte-Kommandorahmens – aus dem hinteren CRC-Byte statt aus der Nutzlast. | `cmd_arg` aus den **Kommandobytes 1..4** zusammensetzen, **nicht** aus der CRC. ([K8](K8-code-sd-fat.md), [S9](S9-eigene-peripherie-sim.md)) |
| Der TCP-Test scheitert: Firmware setzt Socket auf LISTEN, sieht aber **nie** den LISTEN-Zustand. | Das W5500-Modell schaltete nach `CR_LISTEN` **zu schnell** auf `SR_ESTABLISHED`. Die Firmware pollt `Sn_SR` und verpasst das kurze LISTEN-Fenster. | Verbindung **erst anstoßen, wenn der Host LISTEN gelesen hat**: ein `arm_connect`-Flag koppelt den Zustandswechsel an die Firmware. ([K9](K9-code-ethernet.md), [S9](S9-eigene-peripherie-sim.md)) |
| I2C-Slave-Modell **ACKt ein Bit zu früh/spät**; Schreibdaten verrutschen, Adresserkennung wackelt. | Der ACK-Takt (das 9. SCL) wurde wie ein **Datenbit** behandelt – ein klassischer **Off-by-one** in der FSM. | Einen **eigenen Zustand `st=7`** einziehen, der den ACK-Takt *überspringt*, ohne ein Bit einzulesen. ([K7](K7-code-periph.md)) |
| UART-Echo frisst Zeichen: bei schnellem Senden kommen Bytes nicht an (SoC **und** MicroPython-REPL). | Der UART hatte **keinen RX-FIFO**. Während die CPU ein Zeichen echot (TX ~87 µs), läuft ein neu ankommendes RX-Zeichen ins Leere. | Einen **16-tiefen RX-FIFO** vor den CPU-Leseport setzen, der Empfang und Echo entkoppelt. ([K11](K11-code-uart.md), [S6.6](S6-micropython.md)) |

### 2.1 Im Detail: SD – CRC ist nicht das Argument

Ein SD-Kommando über SPI ist 6 Byte lang: 1 Kommandobyte, 4 Argumentbytes, 1
CRC-Byte. Wer die Blocknummer versehentlich aus dem letzten Byte (CRC) liest,
bekommt reproduzierbaren Unsinn – oft denselben „Block" immer wieder. Das Modell
nimmt darum ausdrücklich die mittleren vier Bytes:

```verilog
cmd_idx = cmdb[0] & 8'h3F;
cmd_arg = {cmdb[1], cmdb[2], cmdb[3], cmdb[4]};   // Arg = Byte 1..4, NICHT die CRC!
```

CMD17 (Lesen) und CMD24 (Schreiben) adressieren dann korrekt
`cardmem[(cmd_arg*512)+k]`.

### 2.2 Im Detail: W5500 – das Wettrennen gegen die Firmware

Der Fehler beim W5500 war **kein Absturz**, sondern ein **Timing-Wettrennen**: Das
Modell war schneller als die reale Welt und meldete die Verbindung, bevor die
Firmware den LISTEN-Zustand überhaupt lesen konnte. Die Lösung bindet den
Zustandswechsel an eine **beobachtbare Aktion der Firmware** – das Lesen von
`Sn_SR` während LISTEN:

```verilog
// Im Kontrollbyte-Zweig, beim Lesen:
if (rb[7:3]==5'd1 && fraddr==16'h0003 && s0reg[8'h03]==SR_LISTEN)
    arm_connect <= 1'b1;   // Host liest Sn_SR waehrend LISTEN -> Verbindung anstossen
// ...
if (arm_connect && !connecting && !connected) begin
    connecting <= 1'b1; conn_cnt <= 0; arm_connect <= 1'b0;
end
// erst danach zaehlt conn_cnt hoch bis SR_ESTAB
```

So ist der Übergang LISTEN → ESTABLISHED **deterministisch an den Firmware-Ablauf
gebunden** statt an einen freien Zähler.

### 2.3 Im Detail: I2C – der ACK-Takt ist kein Datenbit

I2C überträgt pro Byte 8 Datenbits und ein 9. Takt für das ACK. Behandelt die FSM
den ACK-Takt wie ein Datenbit, verschiebt sich alles um eins. Das Modell löst das
mit einem **eigenen Zustand `st=7`**, der genau diesen einen Takt überspringt:

```verilog
// Zustaende: 0=idle,1=addr,2=ack_addr,3=wdata,4=ack_w,5=rdata,6=ack_r,7=ACK-Takt ueberspringen
// nach erkannter Adresse (negedge scl):
else begin st<=7; bitc<=0; end         // 7 = ACK-Takt ueberspringen
// an der naechsten posedge scl:
7: begin st<=3; bitc<=0; end           // erst jetzt in die Datenbits
```

### 2.4 Im Detail: der RX-FIFO – ein Fix, drei Symptome

Der UART ohne Puffer kann nicht gleichzeitig zuverlässig senden und empfangen.
Ein kleiner FIFO vor dem CPU-Leseport entkoppelt beides; er wird im selben Takt
befüllt (ankommendes Byte) und geleert (CPU-Lesen):

```verilog
// 16-tiefer RX-FIFO: entkoppelt Empfang vom CPU-Lesen (Echo blockiert sonst RX)
reg [7:0] rxfifo[0:15];
reg [3:0] rxw=0, rxr=0; reg [4:0] rxcount=0;
// befuellen und leeren ggf. gleichzeitig:
if (urx_ready && !rx_full) begin rxfifo[rxw] <= urx_byte; rxw <= rxw + 4'd1; end
rxcount <= rxcount + ((urx_ready && !rx_full) ? 5'd1 : 5'd0) - (do_pop ? 5'd1 : 5'd0);
```

> 💡 **Die gemeinsame Lehre der Modelle:** Ein Verhaltensmodell darf nicht nur
> „ungefähr" das Protokoll spielen. Genau die **Mikro-Timing-Details** – welches
> Byte zählt, wann ein Zustand wechselt, welcher Takt ACK ist – entscheiden, ob die
> Firmware im Modell *und später auf echter Hardware* funktioniert. Ein zu
> großzügiges Modell versteckt Firmware-Bugs, ein zu strenges erfindet welche.

---

## 3. Bare-Metal-C und Startcode

Ohne Betriebssystem und ohne libc gelten Regeln, die man unter Linux nie sieht.
Diese Fallen kosten verlässlich die meiste Suchzeit, weil der Fehler oft **nicht
dort** auftritt, wo die Ursache sitzt.

| ⚠️ Symptom | 💡 Ursache | 🔧 Lösung |
|---|---|---|
| Globale Variablen stehen in der Sim auf `x`; auf dem Board enthalten sie Zufallswerte, das Programm wirkt wirr. | `.bss` (uninitialisierte Globals) steht **nicht** in `firmware.hex` – nur geladene Sektionen sind drin. | Im **Startcode** zwischen `_sbss` und `_ebss` **explizit nullen**, bevor `main()` läuft. ([G8](G8-compiler-linker.md)) |
| Linker scheitert mit `undefined reference to '__divsi3'`/`__udivsi3`/`__umodsi3` – oder ein `/` läuft zur Laufzeit in einen Trap. | Der Kern ist **reines RV32I** (`ENABLE_MUL(0), ENABLE_DIV(0)`), gebaut mit `-march=rv32i` und **`-nostdlib`** – keine HW-Division und, weil `-nostdlib` auch **libgcc** weglässt, keine Software-Ersatzroutinen. | Division/Modulo auf Laufzeitwerten **vermeiden**; alternativ auf einen **M-Kern** bauen oder libgcc gezielt dazulinken. ([K12](K12-code-minikernel.md), [G2](G2-rechnen-alu.md)) |
| Ein Register-Makro wird plötzlich als **Funktionsmakro** behandelt; der Präprozessor meckert über eine „Parameterliste". | Zwischen Makroname und `(` fehlt das **Leerzeichen**: `#define REG(*(volatile...))` macht `(...)` zur Parameterliste. | **Leerzeichen** zwischen Name und Klammer setzen: `#define X (*(...))`. ([15-bare-metal](15-bare-metal.md)) |

### 3.1 Im Detail: Division ohne libgcc

Weil der SoC die M-Extension abschaltet **und** `-nostdlib` die Helferbibliothek
libgcc weglässt, fehlen sogar die Software-Ersatzroutinen. Jedes `/` oder `%` auf
Laufzeitwerten würde den Linker mit „undefined reference" scheitern lassen – oder,
schlimmer, zur Laufzeit in einen Trap laufen. Der Mini-Kernel vermeidet Division
darum **überall**:

- Im Scheduler steht `if (cur >= ntasks) cur = 0;` statt `cur % ntasks`.
- Die Dezimalausgabe nutzt wiederholte **Subtraktion** statt `v/10` und `v%10`.

### 3.2 Im Detail: das eine Leerzeichen

Das Projekt lebt von **Objekt**-Makros der Form `#define X (*(volatile unsigned*)ADDR)`
– und von einigen bewussten **Funktions**-Makros wie `#define CSRW(csr,v) ...`. Der
einzige syntaktische Unterschied ist das Leerzeichen vor der Klammer: Steht die `(`
direkt am Namen, interpretiert der Präprozessor den Inhalt als Parameterliste. Bei
einem Objekt-Makro ist das falsch und führt zu krummen Expansionen.

> 🔧 **Faustregel `.bss`:** Alles, was nicht in der `.hex`/`.bin` steht, ist beim
> Start **undefiniert**. Seitentabellen, Puffer, Zähler – im Startcode nullen oder
> in `main()` explizit setzen. (Vgl. auch den MMU-Seitentabellen-Eintrag in Anhang C.)

---

## 4. Linux-Kernel bauen

Der Kernel ist kein Bare-Metal-Programm; sein Build-System trifft eigene
Annahmen. Diese Fallen stehen zusätzlich verdichtet in der Troubleshooting-Matrix
von [S8](S8-linux-build-make-detail.md); hier mit Ursache und Gegenmaßnahme.

| ⚠️ Symptom | 💡 Ursache | 🔧 Lösung |
|---|---|---|
| Kernel-Build bricht im **vDSO**-Schritt ab (`__vdso_*` undeclared / Linkfehler). | Gebaut wurde mit dem **bare-metal**-Compiler `riscv-none-elf-gcc`; der kann die vDSO nicht erzeugen. | Den Kernel mit der **Linux-Toolchain** `riscv64-linux-gnu-gcc` bauen – auch für den 32-Bit-Kernel. ([S8.3](S8-linux-build-make-detail.md), [Kap. 19](19-kernel-bauen.md)) |
| Kernel wirft ganz früh **„illegal instruction"**; `objdump` zeigt `c.`-Befehle. | `CONFIG_RISCV_ISA_C=y` – der Kernel enthält **Compressed**-Befehle, die unser Kern nicht kennt. | `# CONFIG_RISCV_ISA_C is not set` **und** `CONFIG_NONPORTABLE=y` setzen. ([S8.4](S8-linux-build-make-detail.md), [Kap. 19](19-kernel-bauen.md)) |
| `RISCV_ISA_C` lässt sich **nicht abschalten** – nach `olddefconfig` ist es wieder `y`. | `CONFIG_EFI` macht intern `select RISCV_ISA_C` und zieht C zurück herein. | **`CONFIG_EFI` abschalten** (`# CONFIG_EFI is not set`). Erst dann bleibt `RISCV_ISA_C=n`. ([S8.4](S8-linux-build-make-detail.md)) |
| `arch/riscv/boot/Image` ist **~21 MB**, obwohl der Inhalt nur ~4,5 MB umfasst. | `CONFIG_STRICT_KERNEL_RWX=y` richtet Sektionen auf **4-MB-Grenzen** aus; das rohe Image füllt die Lücken mit **Null-Padding**. | `# CONFIG_STRICT_KERNEL_RWX is not set` (und `RELOCATABLE` aus) → Image **~4–5 MB**. ([S8.7](S8-linux-build-make-detail.md), [Kap. 19](19-kernel-bauen.md)) |
| Kernel stirbt **noch vor der ersten Ausgabe**, direkt nach dem Sprung ins Image. | Das Image wurde **nicht 4-MB-ausgerichtet** geladen; `setup_vm` (Sv32, PMD_SIZE) verlangt das und löst sonst ein `BUG_ON` aus. | Image auf eine **4-MB-Grenze** laden; wir nutzen `0x80000000` (SDRAM-Anfang). ([S8.7](S8-linux-build-make-detail.md)) |

### 4.1 Im Detail: die vier bewussten Config-Abweichungen

Diese Schalter stehen als Zeilen im `kernel-fragment.config` und werden per
`merge_config.sh` über `rv32_defconfig` gelegt – **nicht** per `menuconfig`-Klick.
Jede Abweichung ist damit dokumentiert und versionierbar:

```
CONFIG_NONPORTABLE=y
# CONFIG_RISCV_ISA_C is not set     # kein Compressed -> unser Kern hat die C-Extension nicht
# CONFIG_EFI is not set             # EFI zieht RISCV_ISA_C wieder herein -> aus
# CONFIG_STRICT_KERNEL_RWX is not set  # sonst 4-MB-Alignment -> 21-MB-Image
```

Die Kausalketten lauten: `EFI=y` → `select RISCV_ISA_C` → Kernel mit `c.`-Befehlen →
**illegaler Befehl** beim Boot; und `STRICT_RWX=y` → 4-MB-Alignment → **21-MB-Image**
über dem SDRAM-Budget.

### 4.2 Im Detail: `fence.i` / Zifencei – die Falle, die *keine* war

In RISC-V synchronisiert `fence.i` (Erweiterung **Zifencei**) Instruktions- und
Datensicht nach dem Beschreiben von Code. Man erwartet, ihn zu brauchen. Weil unser
SoC **keinen Instruktions-Cache** hat, ist die Instruktionssicht immer aktuell – die
SBI-Firmware braucht **kein `fence.i`/Zifencei** und lässt den Befehl bewusst weg.
Ein lehrreiches Beispiel dafür, dass eine fehlende Erweiterung völlig korrekt sein
kann, wenn die Hardware die Notwendigkeit gar nicht erzeugt.
([G9](G9-speicherhierarchie-cache.md), [Kap. 16](16-sbi-firmware.md))

---

## 5. Board-Bedienung und serielle Kette

Fehler, die nichts mit Logik zu tun haben, sondern mit dem **physischen
Zusammenspiel** von PC, USB und Board. Sie kosten besonders viel Zeit, weil der
Code völlig in Ordnung ist.

| ⚠️ Symptom | 💡 Ursache | 🔧 Lösung |
|---|---|---|
| „Nichts passiert": entweder lädt der Bitstream nicht, oder die Konsole bleibt stumm – je nach erwischtem Port. | Das Board meldet sich mit **zwei** seriellen Geräten: **`ttyUSB0` = JTAG (Flashen)** und **`ttyUSB1` = UART-Konsole** (115200 8N1). | Fest einprägen: **„ttyUSB0 = Flashen, ttyUSB1 = Konsole"**. Konsole z. B. `picocom -b 115200 /dev/ttyUSB1`. ([01b-board-detail](01b-board-detail.md), [S1](S1-werkzeuge-ide.md)) |
| Kernel/Programm kommt nach dem Upload **korrupt** an und faultet – obwohl der Transfer „durchlief". | Die Firmware **sendet während des Empfangs** (Fortschrittspunkte, Echo); das blockiert TX, und ohne RX-FIFO verschluckt der UART ankommende Bytes. | Während `recv()` / des Uploads **nichts senden**; erst nach vollständigem Empfang quittieren. ([V8](V8-boot-vorgang-detail.md), [Kap. 17](17-boot-chain.md)) |

### 5.1 Im Detail: ein UART-Problem mit drei Gesichtern

„Echo blockiert RX" (MicroPython, S6.6), „Senden im `recv()`" (Boot-Kette) und
„kein RX-FIFO" (SoC, Gruppe 2) sind **drei Gesichter desselben Problems**: Ein UART
ohne Puffer kann nicht gleichzeitig zuverlässig senden und empfangen. Die saubere
Lösung ist der RX-FIFO; der Workaround ist Disziplin (im Empfang schweigen, langsam
tippen). Wer alle drei Stellen kennt, erkennt das Muster beim nächsten Mal sofort.

---

## 6. Ehrlich offene Punkte

Ein Fehlerkatalog, der nur gelöste Fälle zeigt, lügt. Diese Punkte sind **bekannt
und nicht abschließend gelöst** – wichtig für jeden, der nachbaut und nicht an
derselben Stelle „an sich selbst zweifeln" soll.

| ⚠️ Symptom | 💡 Stand der Diagnose | 🔧 Nächster Schritt |
|---|---|---|
| Linux-Kernel bleibt **nach dem MMU-Setup stumm** – keine Konsolenausgabe mehr. | Die SBI-Diagnosesonde brachte den Fault vom frühen `relocate_enable_mmu` (0x98) bis in **`setup_vm`** (~3,7 MB in den Kernel), wo ein **`BUG_ON`** steht (`mcause=3`, `mepc=0x8059081C`, `setup_vm +0x78`). | `relocate_enable_mmu` und das satp-Umschalten im MMU-Trampolin prüfen; Ladeadresse/Ausrichtung variieren. ([Kap. 21](21-debugging-ausblick.md)) |
| MicroPython-**REPL-Auswertungen** sind teils **unzuverlässig**: bei schneller Eingabe gehen Zeichen verloren, Zeilen werden verstümmelt. | Dieselbe UART-ohne-FIFO-Ursache; der REPL echot jedes Zeichen (TX ~87 µs) und verliert dabei ankommende RX-Bytes. | Workaround: **langsam tippen**. Richtige Lösung: der **16-Byte-RX-FIFO** im SoC. ([S6.6](S6-micropython.md)) |

### 6.1 Im Detail: aus „stumm" wird „benennbar"

Die SBI-Diagnosesonde ist selbst das wertvollste Werkzeug aus diesen Fehlschlägen.
Mit `medeleg=0` fängt die M-Mode-Firmware **jeden** Trap ab und übersetzt
`mepc`/`mcause` über die `System.map` in einen benennbaren Funktionsnamen:

```
[M-TRAP] mcause=0x00000003  mepc=0x8059081C  →  setup_vm +0x78  (BUG_ON)
```

Damit wird aus „der Kernel ist stumm" ein präzises „`setup_vm` +0x78, BUG_ON" – ein
stummer Fehler wird sprechend. Dass `head.S`, MMU-Trampolin und SBI-Konsole bis zu
dieser Stelle funktionieren, ist dabei ein **belastbarer Zwischenstand**, kein
Fehlschlag.

---

## Querverweis

Dieser Katalog ergänzt **[Anhang C – Fehlerkatalog (alle Fallen)](C-fehlerkatalog.md)**.
Themen, die dort bereits ausführlich stehen (SDRAM liest nur 0 durch
`ioreg_in_iob`, fehlendes `.cst`-Semikolon, AMO-Timing, SDRAM-Read→Read-Deadlock,
Timer-`mtimecmp`, Stack-/Linker-RAM-Größe, fehlendes `volatile`,
„kein SENDKERNEL"-Wettrennen), sind hier **nicht** wiederholt.

*Zurück zum [Inhaltsverzeichnis](00-index.md).*
