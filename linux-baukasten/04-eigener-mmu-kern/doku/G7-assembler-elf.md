# G7 – Maschinensprache, Assembler und das ELF-Format

Unser Prozessor aus Teil II versteht nur eines: **32-Bit-Zahlen**, die er als
Befehle deutet ([Kapitel 6](06-riscv-isa.md)). Niemand schreibt Software aber als
nackte Zahlenkolonne. Zwischen dem lesbaren Quelltext und dem, was im Befehls-RAM
liegt, steht eine ganze Übersetzungskette. Dieses Kapitel verbindet die drei
Ebenen, über die bisher getrennt gesprochen wurde:

```
   Assembler-Text   ↔   Maschinencode   ↔   ELF-Datei
   addi x1,x0,5          0x00500093          bootlx.elf
```

Kapitel 6 hat die **Befehle** aufgezählt. G7 zeigt, *wie* aus `addi x1,x0,5` die
Zahl `0x00500093` wird, wie der Übersetzer das in eine `.elf`-Datei packt, und
wie wir daraus am Ende die `firmware.hex` gewinnen, die unser Kern per
`$readmemh` einliest. Die ISA-Tabelle wird hier **nicht** wiederholt – sie steht
in Kapitel 6 und [Anhang A](A-befehlsreferenz.md).

## G7.1 Vier Ebenen zwischen Mensch und Gatter

Ein Programm durchläuft auf dem Weg zur Hardware mehrere Darstellungen. Jede ist
dieselbe Information, nur anders geschrieben:

| Ebene | Beispiel | Wer erzeugt es |
|-------|----------|----------------|
| Hochsprache (C) | `x = 5;` | Mensch |
| Assembler (Text) | `addi a0, zero, 5` | Compiler (`gcc -S`) |
| Maschinencode (Zahlen) | `0x00500093` | Assembler (`as`) |
| Bits im RAM | `…0000 1001 0011` | `$readmemh` lädt es |

Der entscheidende Punkt für dieses Kapitel: **Assembler ist kein eigener
Befehlssatz, sondern nur die lesbare Textform des Maschinencodes.** Jede
Assembler-Zeile (von den Pseudobefehlen in G7.6 abgesehen) entspricht *genau
einem* 32-Bit-Wort. Es gibt keine Magie dazwischen – nur eine andere Schreibweise
derselben Zahl.

💡 **Hintergrund – warum überhaupt Assembler lesen können?** Für den Alltag
schreiben wir C. Aber an den Rändern des Projekts – der Boot-Code `bootlx.elf`,
der Trap-Handler der SBI, ein „illegal instruction"-Absturz – zählt das letzte
Bit. Dann disassemblieren wir (G7.8) und müssen den Maschinencode lesen können.
Die MMU-Fehlersuche in [Kapitel 11](11-mmu-sv32.md) wäre ohne `objdump`
aussichtslos gewesen.

## G7.2 Die sechs Befehlsformate als Bit-Bausatz

Kapitel 6 hat gezeigt: Jeder RV32I-Befehl ist **32 Bit breit** und gehört zu
einem von sechs Formaten – R, I, S, B, U, J. Die Formate unterscheiden sich nur
darin, *wo* im 32-Bit-Wort die Felder stehen. Fünf Feldarten tauchen auf:

- `opcode` (7 Bit, immer `[6:0]`) – die grobe Befehlsklasse.
- `funct3` (3 Bit) und `funct7` (7 Bit) – die Feinunterscheidung innerhalb einer
  Klasse.
- `rd` (5 Bit) – das Zielregister (0–31).
- `rs1`, `rs2` (je 5 Bit) – die Quellregister.
- `imm` – eine im Befehl eingebettete Konstante, je Format anders zusammengesetzt.

📐 **Diagramm – die sechs Formate und ihre Feldlage:**

```
   31        25 24   20 19   15 14 12 11    7 6      0
  ┌───────────┬───────┬───────┬─────┬────────┬────────┐
R │  funct7   │  rs2  │  rs1  │ fn3 │   rd   │ opcode │  ADD, SUB, AND …
  ├───────────┴───────┼───────┼─────┼────────┼────────┤
I │   imm[11:0]       │  rs1  │ fn3 │   rd   │ opcode │  ADDI, LW, JALR
  ├───────────┬───────┼───────┼─────┼────────┼────────┤
S │ imm[11:5] │  rs2  │  rs1  │ fn3 │imm[4:0]│ opcode │  SW, SH, SB
  ├──────┬────┴───────┼───────┼─────┼────┬───┼────────┤
B │i[12] │imm[10:5]rs2│  rs1  │ fn3 │im  │i11│ opcode │  BEQ, BNE … (Sprünge)
  ├──────┴────────────┴───────┴─────┴────┴───┼────────┤
U │              imm[31:12]                  │   rd   │ opcode │  LUI, AUIPC
  ├──────────────────────────────────────────┴────────┤
J │   imm[20|10:1|11|19:12]                  │   rd   │ opcode │  JAL
  └───────────────────────────────────────────────────┘
```

Man sieht das System dahinter:

- `opcode`, `rd`, `rs1`, `rs2`, `funct3` liegen **immer an derselben Stelle** –
  egal in welchem Format sie vorkommen. Genau deshalb konnte unser Decode in
  [K1.3](K1-code-rv32i.md) die Felder *bedingungslos* herausschneiden, bevor
  überhaupt klar ist, welcher Befehl vorliegt.
- Nur die **Immediate-Bits** wandern. R-Befehle brauchen keine Konstante, I/S/B
  haben kleine (12-Bit-)Konstanten, U/J große (20-Bit-)Konstanten.

⚠️ **Die „krumme" Immediate-Verteilung.** Bei B und J sind die Immediate-Bits
scheinbar wild über das Wort verstreut (`imm[12|10:5|…|11]`). Das ist kein
Fehler, sondern Absicht: RISC-V hält die Bits `rs1`, `rs2`, `rd` an fester Stelle
und schiebt dafür die Konstante um sie herum. Für den Menschen unübersichtlich,
für die **Hardware** aber ein Gewinn – das Vorzeichenbit `imm[31]` sitzt immer
oben, und die Felder müssen beim Decode weniger verdrahtet werden. Genau diese
Zerstückelung spiegelt sich in den `imm_b`/`imm_j`-Zeilen aus
[K1.4](K1-code-rv32i.md) wider.

## G7.3 Ein Befehl, durchgerechnet: `addi x1, x0, 5`

Nehmen wir den wohl einfachsten sinnvollen Befehl: „Lade die Zahl 5 in Register
`x1`." In Assembler:

```asm
    addi  x1, x0, 5      # x1 = x0 + 5 = 0 + 5 = 5
```

`addi` ist ein **I-Format**-Befehl (Rechnen mit Konstante). Wir brauchen vier
Werte, die wir aus Kapitel 6 / Anhang A ablesen:

| Feld | Wert | Bits | Herkunft |
|------|------|------|----------|
| `opcode` | OP-IMM | `0010011` | Klasse „Rechnen mit Immediate" |
| `funct3` | ADD | `000` | unterscheidet ADDI von ANDI, ORI … |
| `rd` | x1 | `00001` | Zielregister 1 |
| `rs1` | x0 | `00000` | Quellregister 0 |
| `imm` | 5 | `000000000101` | die Konstante (12 Bit, vorzeichenbehaftet) |

Nun setzen wir die Felder an ihre Plätze (I-Format aus G7.2):

```
  31                  20 19   15 14 12 11  7 6       0
 ┌──────────────────────┬───────┬─────┬─────┬─────────┐
 │  000000000101        │ 00000 │ 000 │00001│ 0010011 │
 └──────────────────────┴───────┴─────┴─────┴─────────┘
    imm[11:0]=5            rs1=x0  f3    rd=x1  opcode
    └── obere 12 Bit ──┘                └─ untere 20 Bit ─┘

  als durchgehende 32-Bit-Zahl:
  0000 0000 0101   0000 0   000   0000 1   0010011
  └──────────┬─────────────────────────────────────┘
             │ in Vierergruppen (Nibbles) zusammengefasst:
  0000 0000 0101 0000 0000 0000 1001 0011
    0    0    5    0    0    0    9    3
```

Das Ergebnis:

```
   addi x1, x0, 5   →   0x00500093
```

🔧 **Selbst nachprüfen.** Man muss das nicht glauben – man kann es der Toolchain
zeigen lassen. Eine einzige Zeile Assembler, übersetzt und wieder
disassembliert:

```bash
echo 'addi x1, x0, 5' | riscv-none-elf-as -march=rv32i -o t.o -
riscv-none-elf-objdump -d t.o
#   0:   00500093    addi    ra,zero,5
```

`objdump` zeigt links die Adresse (`0:`), dann das Maschinenwort `00500093`, dann
die Rückübersetzung. (Dass `x1` als `ra` und `x0` als `zero` erscheint, ist die
ABI aus dem nächsten Abschnitt.) Die Zahl stimmt mit unserer Handrechnung
überein – Assembler-Text und Maschinencode sind wirklich dasselbe.

💡 **Die 5 als 12-Bit-Konstante.** Warum passen nur Konstanten von −2048 bis
+2047 direkt in ein `addi`? Weil das `imm`-Feld im I-Format nur 12 Bit hat. Für
größere Werte braucht es zwei Befehle (`lui` + `addi`) – genau das steckt hinter
dem Pseudobefehl `li` in G7.6.

## G7.4 Die Register-ABI: Namen und Rollen

Die Hardware kennt nur `x0`…`x31`. Welche *Rolle* ein Register spielt, legt nicht
der Prozessor fest, sondern die **ABI** (Application Binary Interface) – eine
reine Software-Konvention ([Kapitel 5.2](05-prozessor-grundlagen.md)). Damit sich
getrennt übersetzte Teile (unser C-Code, die SBI, später der Linux-Kernel)
verstehen, halten sich alle an dieselben Namen und Regeln:

| Register | ABI | Rolle | gesichert von |
|----------|-----|-------|---------------|
| x0 | `zero` | fest 0 | — |
| x1 | `ra` | Rücksprungadresse | Aufrufer (caller) |
| x2 | `sp` | Stapelzeiger (Stack Pointer) | Aufgerufener (callee) |
| x3 | `gp` | globaler Zeiger | — |
| x4 | `tp` | Thread-Zeiger | — |
| x5–x7 | `t0`–`t2` | temporär | Aufrufer |
| x8 | `s0`/`fp` | gesichert / Rahmenzeiger | Aufgerufener |
| x9 | `s1` | gesichert | Aufgerufener |
| x10–x11 | `a0`–`a1` | Argumente **und** Rückgabe | Aufrufer |
| x12–x17 | `a2`–`a7` | weitere Argumente | Aufrufer |
| x18–x27 | `s2`–`s11` | gesichert | Aufgerufener |
| x28–x31 | `t3`–`t6` | temporär | Aufrufer |

Die **Aufrufkonvention** (calling convention) in Kurzform:

- **Argumente** einer Funktion gehen in `a0`–`a7` (bis zu acht; mehr landet auf
  dem Stapel).
- Der **Rückgabewert** kommt in `a0` (ein zweites 32-Bit-Wort ggf. in `a1`).
- Die **Rücksprungadresse** steht in `ra` – `jal`/`jalr` legen sie dort ab
  ([K1.10](K1-code-rv32i.md)), `ret` springt dorthin zurück.
- **caller-saved** (`t*`, `a*`, `ra`): Wer eine Funktion aufruft, muss diese
  Register selbst retten, wenn er sie über den Aufruf hinweg braucht – die
  gerufene Funktion darf sie überschreiben.
- **callee-saved** (`s*`, `sp`): Wer sie benutzt, muss sie am Anfang auf dem
  Stapel sichern und am Ende wiederherstellen – der Aufrufer darf sich darauf
  verlassen, dass sie unverändert zurückkommen.

💡 **Wo uns das konkret begegnet.** Beim Sprung in den Linux-Kernel übergibt
unsere SBI die Hart-ID in `a0` und den Device-Tree-Zeiger in `a1` – die
festgelegte Boot-Konvention ([Kapitel 6.3](06-riscv-isa.md)). Hätten wir ein
anderes Register genommen, würde der Kernel ins Leere greifen. Die ABI ist
unsichtbar, bis man sie verletzt.

## G7.5 Ein kleines Programm in beiden Sprachen

Wie C-Code und Assembler zusammenhängen, zeigt eine Funktion, die zwei Zahlen
addiert. Links das C, rechts was der Compiler (`gcc -S`) daraus macht:

```c
int add(int a, int b) {        // a kommt in a0, b in a1
    return a + b;              // Ergebnis muss nach a0
}
```

```asm
add:
    add   a0, a0, a1     # a0 = a0 + a1  (Rückgabewert in a0)
    ret                  # = jalr x0, 0(ra)  → zurück zum Aufrufer
```

Man liest die ABI direkt ab: Die beiden Argumente *liegen schon* in `a0` und
`a1` (so hat der Aufrufer sie hingelegt), das Ergebnis muss nach `a0`, und `ret`
springt an die Adresse in `ra` zurück. Ein `add a0,a0,a1` ist R-Format und wird
zu `0x00b50533` – eine einzige 32-Bit-Zahl für die ganze Rechnung.

⚠️ **Compiler-Ausgabe ist nicht 1:1 unsere Handschrift.** Mit Optimierung
(`-O1`, wie unser Boot-Code es nutzt) ordnet `gcc` Befehle um, hält Werte in
Registern und lässt überflüssiges weg. Der *erzeugte* Assembler kann darum anders
aussehen als erwartet – gleichwertig, aber nicht wörtlich. Wer genau wissen will,
was läuft, disassembliert die fertige `.elf` (G7.8), nicht den Quelltext.

## G7.6 Pseudobefehle: Bequemlichkeit für den Menschen

Manche Dinge schreibt man ständig, aber sie haben keinen eigenen Maschinenbefehl.
Dafür gibt es **Pseudobefehle** (pseudo-instructions): lesbare Kürzel, die der
Assembler auf einen oder mehrere *echte* Befehle abbildet. Sie existieren nur im
Text – im Maschinencode steht immer ein regulärer RV32I-Befehl.

| Pseudobefehl | Bedeutung | wird zu | Trick |
|--------------|-----------|---------|-------|
| `nop` | tue nichts | `addi x0, x0, 0` | Ergebnis nach `x0` = verworfen |
| `mv rd, rs` | kopiere | `addi rd, rs, 0` | plus 0 |
| `li rd, 5` | lade kleine Zahl | `addi rd, x0, 5` | aus `x0`=0 |
| `li rd, 0x12345` | lade große Zahl | `lui rd, …` + `addi rd, rd, …` | oberer + unterer Teil |
| `j ziel` | springe | `jal x0, ziel` | Rücksprung nach `x0` = verworfen |
| `ret` | kehre zurück | `jalr x0, 0(ra)` | springe an `ra` |
| `not rd, rs` | bitweise NICHT | `xori rd, rs, -1` | XOR mit lauter Einsen |
| `beqz rs, ziel` | springe wenn 0 | `beq rs, x0, ziel` | Vergleich mit `x0` |

Fast alle diese Tricks nutzen das besondere Register `x0`: Ein Schreiben nach
`x0` **verwirft** das Ergebnis (darum ist `j` ein `jal`, dessen Rücksprungadresse
niemand speichert), und ein Lesen aus `x0` **liefert 0** (darum ist `li rd, 5`
ein `addi rd, x0, 5`). Der `x0`-Trick aus [Kapitel 5.2](05-prozessor-grundlagen.md)
zahlt sich hier doppelt aus.

💡 **`li` mit großen Zahlen – zwei Befehle.** Weil in ein `addi` nur 12 Bit
Konstante passen (G7.3), zerlegt der Assembler eine 32-Bit-Zahl: `lui` lädt die
oberen 20 Bit, `addi` ergänzt die unteren 12. Aus einer Textzeile werden also
**zwei** Maschinenworte – der seltene Fall, in dem eine Assembler-Zeile *nicht*
1:1 einem 32-Bit-Wort entspricht.

## G7.7 Das ELF-Format: die Verpackung des Maschinencodes

Der Assembler erzeugt nicht einfach einen Strom von Zahlen, sondern eine
strukturierte Datei im **ELF-Format** (*Executable and Linkable Format*) – der
Standard für ausführbare Dateien unter Linux und in der Embedded-Welt. Unser
`riscv-none-elf-gcc` produziert `bootlx.elf`, der Linux-Kernel ist ein ELF, jedes
übersetzte C-Programm ist eines. Eine ELF-Datei besteht aus drei Teilen:

📐 **Diagramm – Aufbau einer ELF-Datei:**

```mermaid
graph TD
  subgraph ELF["bootlx.elf"]
    H["ELF-Header<br/>Magic 0x7F 'ELF', 32-Bit, RISC-V,<br/>Einstiegspunkt (entry)"]
    PH["Program-Header-Tabelle<br/>(Segmente: was wird wohin geladen)"]
    subgraph SEC["Sektionen"]
      T[".text — Programmcode"]
      R[".rodata — Konstanten"]
      D[".data — initialisierte Variablen"]
      B[".bss — Nullvariablen (nur Größe)"]
    end
    SH["Section-Header-Tabelle<br/>(für Linker & Werkzeuge)"]
  end
  H --> PH --> SEC --> SH
```

Die wichtigsten Bestandteile:

- **ELF-Header** (ganz vorn): beginnt mit der Kennung `0x7F 'E' 'L' 'F'` (der
  „magischen Zahl"), gefolgt von Architektur (RISC-V), Bitbreite (32),
  Endianness – und dem **Einstiegspunkt** (`entry`), also der Adresse, bei der die
  Ausführung beginnt.
- **Sektionen** (sections) – die inhaltliche Gliederung:

| Sektion | Inhalt | im RAM |
|---------|--------|--------|
| `.text` | der Maschinencode (die Befehle) | ja, nur-lesbar |
| `.rodata` | konstante Daten (`const`, Zeichenketten) | ja, nur-lesbar |
| `.data` | mit Werten vorbelegte Variablen | ja, beschreibbar |
| `.bss` | Variablen, die mit 0 starten | ja – belegt Platz, steht aber **nicht** in der Datei (nur die Größe) |

- **Segmente** / Program-Header: Während Sektionen für den *Linker* gedacht sind,
  fassen **Segmente** zusammen, was der *Lader* zur Laufzeit wohin kopieren muss
  (z. B. „lade 0x2000 Bytes an Adresse 0x80000000, davon ausführbar"). Mehrere
  Sektionen können in einem Segment stecken.

💡 **Warum `.bss` nicht in der Datei steht.** Ein Array aus tausend Nullen muss
nicht als tausend Null-Bytes gespeichert werden – es genügt der Vermerk „reserviere
tausend Bytes und setze sie auf 0". Das hält ELF-Dateien klein. Der Startcode
(oder der Lader) nullt den `.bss`-Bereich, bevor `main` läuft.

## G7.8 Von der `.elf` zum `firmware.hex` – unser Weg

Unser FPGA-Kern kann keine ELF-Datei lesen. Er will beim Start schlicht **rohe
32-Bit-Worte** im Befehls-RAM vorfinden ([K1.9](K1-code-rv32i.md) startet bei PC
0). Die ELF-Struktur – Header, Section-Tabellen, Symbolnamen – ist für die
Hardware nur Ballast. Darum schälen wir den reinen Maschinencode heraus. Genau
diesen Dreischritt macht unser Build-Skript `build_boot_linux.sh`:

📐 **Diagramm – die Werkzeugkette von C bis in den RAM:**

```mermaid
graph LR
  C["bootlx.c<br/>(C-Quelltext)"] -->|"riscv-none-elf-gcc<br/>-march=rv32ima_zicsr<br/>-mabi=ilp32"| E["bootlx.elf<br/>(Header + Sektionen)"]
  E -->|"riscv-none-elf-objcopy<br/>-O binary"| B["bootlx.bin<br/>(rohe Bytes, kein Header)"]
  B -->|"python3 bin2hex.py"| HEX["firmware.hex<br/>(ASCII-Hex, ein Wort je Zeile)"]
  HEX -->|"$readmemh"| RAM["Befehls-RAM<br/>im FPGA"]
```

Schritt für Schritt – die echten Befehle aus dem Projekt:

```bash
# 1) Übersetzen + Linken:  C  →  ELF
riscv-none-elf-gcc -march=rv32ima_zicsr -mabi=ilp32 -O1 -ffreestanding -nostdlib \
    ... -o bootlx.elf  bootlx.c

# 2) Nur den Maschinencode herausschälen:  ELF  →  rohes Binärabbild
riscv-none-elf-objcopy -O binary bootlx.elf bootlx.bin

# 3) In ASCII-Hex wandeln (ein Wort je Zeile):  BIN  →  HEX
python3 -I bin2hex.py bootlx.bin firmware.hex
```

Was dabei passiert:

1. **`riscv-none-elf-gcc`** übersetzt den C-Code und linkt ihn zur `bootlx.elf`.
   `-march=rv32ima_zicsr` wählt exakt unseren Befehlssatz (RV32IMA + Zicsr,
   **ohne C**, siehe [Kapitel 6.9](06-riscv-isa.md)!), `-mabi=ilp32` die
   Aufrufkonvention aus G7.4.
2. **`objcopy -O binary`** wirft die gesamte ELF-Verpackung weg – Header,
   Section-Tabellen, Symbole – und schreibt **nur** die geladenen Sektionen
   (`.text`, `.rodata`, `.data`) als nackte Bytefolge in `bootlx.bin`. Das ist
   genau das, was ab Adresse 0 im RAM stehen soll.
3. **`bin2hex.py`** zerlegt die Bytes in 32-Bit-Worte und schreibt sie als
   Hexadezimal-Zeilen in `firmware.hex`.

Die `firmware.hex` sieht so aus – und hier schließt sich der Kreis zu G7.3:

```
00500093
...
```

4. In der Verilog-Simulation (und beim Bitstream) lädt **`$readmemh`** diese
   Datei beim Start ins Befehls-RAM-Array:

```verilog
   reg [31:0] mem [0:N-1];
   initial $readmemh("firmware.hex", mem);   // füllt den RAM vor Takt 1
```

Ab da zeigt der PC auf 0, der Kern holt das erste Wort `0x00500093`, dekodiert es
als `addi x1,x0,5` – und die Reise vom Transistor zur Software ist in beide
Richtungen durchgängig.

⚠️ **`objcopy` ordnet nichts an – das macht der Linker.** Dass `.text` bei Adresse
0 landet (und nicht z. B. `.data`), bestimmt das **Linker-Skript** beim gcc-Aufruf,
nicht `objcopy`. `objcopy -O binary` kopiert die Sektionen stur in der Reihenfolge
ihrer Ladeadressen. Stimmt das Layout nicht, startet der Kern im Nichts. Das
Linker-Skript und der Startcode sind darum Projektdateien, an denen man selten,
aber mit Bedacht dreht (siehe [S5 – Linux selbst bauen](S5-linux-selbst-bauen.md)
und [S8](S8-linux-build-make-detail.md)).

## G7.9 Die Werkzeuge zum Hineinsehen

Zur `riscv-none-elf`-Toolchain gehören Programme, die ELF-Dateien *lesbar* machen.
Sie erzeugen nichts – sie zeigen, was drinsteckt, und sind bei der Fehlersuche
unbezahlbar:

| Werkzeug | Zweck | typischer Aufruf |
|----------|-------|------------------|
| `objdump -d` | **Disassemblieren**: Maschinencode → Assembler (mit Adressen) | `riscv-none-elf-objdump -d bootlx.elf` |
| `nm` | **Symboltabelle**: welche Funktionen/Variablen bei welcher Adresse liegen | `riscv-none-elf-nm bootlx.elf` |
| `readelf -a` | **ELF-Innenleben**: Header, Sektionen, Segmente, Einstiegspunkt | `riscv-none-elf-readelf -a bootlx.elf` |
| `size` | Größe von `.text`/`.data`/`.bss` – passt es in den RAM? | `riscv-none-elf-size bootlx.elf` |

Wann braucht man was?

- **`objdump -d`** ist das wichtigste Werkzeug dieses Kapitels: Es übersetzt den
  Maschinencode zurück in Assembler – genau die Rückrichtung von G7.3. Bei einem
  „illegal instruction"-Trap findet man so heraus, *welches* Wort der Kern nicht
  mochte (oft ein versehentlich eingeschlichener C-Befehl aus
  [Kapitel 6.9](06-riscv-isa.md)).
- **`nm`** beantwortet „wo liegt `main`?" oder „warum ist das Symbol doppelt?".
- **`readelf`** zeigt den Einstiegspunkt und das Segment-Layout – nützlich, um zu
  prüfen, dass `.text` wirklich bei der erwarteten Adresse beginnt, bevor
  `objcopy` zuschlägt.
- **`size`** verrät in einer Zeile, ob der Code noch in unser knappes Boot-RAM
  passt.

🔧 **Der Reflex bei jedem Hardware-Software-Rätsel.** Wenn der Kern „spinnt",
lautet die erste Frage fast immer: *Läuft wirklich der Code, den ich meine?* Ein
`objdump -d` auf die `.elf` und ein Blick in die `firmware.hex` klären das in
Sekunden – die Zahl im RAM lügt nicht.

## G7.10 Zusammenfassung

- **Assembler** ist nur die lesbare **Textform des Maschinencodes** – jede Zeile
  (außer manchen Pseudobefehlen) ist genau ein 32-Bit-Wort.
- Die sechs Formate **R/I/S/B/U/J** legen fest, *wo* `opcode`, `funct`, `rd`,
  `rs1`, `rs2` und `imm` im Wort sitzen. Register- und Funktionsfelder stehen
  immer gleich – nur die Konstante wandert. Das macht das Decode in
  [K1.3](K1-code-rv32i.md) so einfach.
- Durchgerechnet: `addi x1,x0,5` → **`0x00500093`**; die Felder lassen sich
  Bit für Bit zusammensetzen und mit `objdump` nachprüfen.
- Die **ABI** (`zero/ra/sp/a0…`, Argumente in `a0`–`a7`, Rückgabe in `a0`,
  caller-/callee-saved) ist Software-Konvention, kein Hardware-Zwang – aber
  verbindlich, sobald getrennt übersetzte Teile zusammenarbeiten.
- **Pseudobefehle** (`li, mv, j, nop, ret`) sind bequeme Kürzel, die auf echte
  Befehle abgebildet werden – meist mit dem `x0`-Trick.
- Das **ELF-Format** verpackt den Code in Header, Sektionen (`.text/.rodata/
  .data/.bss`) und Segmente mit einem Einstiegspunkt.
- Unser Weg: `riscv-none-elf-gcc` → `bootlx.elf`, dann **`objcopy -O binary`** →
  rohes Abbild, **`bin2hex`** → `firmware.hex`, das **`$readmemh`** in den RAM
  lädt. `objdump`, `nm`, `readelf` sehen jederzeit hinein.

Damit ist die Brücke zwischen der ISA aus [Kapitel 6](06-riscv-isa.md) und der
echten Software geschlagen: Wir können einen Befehl von Hand kodieren,
disassemblieren und bis ins Befehls-RAM verfolgen. Dieses Verständnis trägt durch
den gesamten Code-Durchgang in [Teil VIII](K1-code-rv32i.md) und den
Linux-Bau in [S5](S5-linux-selbst-bauen.md)/[S8](S8-linux-build-make-detail.md).

---

*Weiter mit [G8 – Vom C-Programm zum laufenden Prozess](G8-c-zum-prozess.md).*
