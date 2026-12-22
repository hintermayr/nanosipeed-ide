# KT23 – RISC-V-Assembler-Grundlagen

Wer das Startup (`crt0.S`, [KT14](KT14-crt0-linker-baremetal.md)) oder den Kern
([T3](T3-prozessor-architektur.md)) verstehen will, braucht ein Grundgefühl für
RISC-V-Assembler. Dieser Anhang gibt es – kompakt, mit genau den Befehlen, die im Projekt
vorkommen.

## KT23.1 – Register und ihre Namen (ABI)

RV32 hat 32 Register `x0…x31`. Die Aufruf-Konvention (ABI) gibt ihnen Rollen:

| Register | ABI-Name | Rolle |
|---|---|---|
| x0 | `zero` | fest 0 |
| x1 | `ra` | Rücksprungadresse |
| x2 | `sp` | Stackpointer |
| x3 | `gp` | Global Pointer ([KT14](KT14-crt0-linker-baremetal.md)!) |
| x5–x7, x28–31 | `t0–t6` | temporär (Aufrufer sichert) |
| x8–x9, x18–27 | `s0–s11` | gesichert (Aufgerufener sichert) |
| x10–x17 | `a0–a7` | Argumente / Rückgabewerte |

`a0` ist Argument 1 und Rückgabewert; `a0…a7` reichen für 8 Argumente, der Rest geht über den
Stack.

## KT23.2 – Die wichtigsten Befehle

```asm
# Rechnen (R-/I-Typ):
add  a0, a1, a2     # a0 = a1 + a2
addi a0, a1, 10     # a0 = a1 + 10        (Immediate)
sub  a0, a1, a2     # a0 = a1 - a2
mul  a0, a1, a2     # a0 = a1 * a2        (braucht 'M'-Extension!)
slli a0, a1, 3      # a0 = a1 << 3        (Shift links logisch)
srai a0, a1, 2      # a0 = a1 >> 2        (Shift rechts arithmetisch)

# Laden/Speichern (I-/S-Typ):
lw   a0, 0(a1)      # a0 = Speicher[a1+0]   (load word) ← so liest man NPU-Register
sw   a0, 4(a1)      # Speicher[a1+4] = a0   (store word) ← so schreibt man sie
lb / lbu            # load byte (signed / unsigned)  ← Vorzeichen beachten!

# Konstanten:
li   a0, 0x2000     # a0 = 0x2000           (Pseudo-Befehl: lui+addi)
la   gp, label      # a0 = Adresse von label

# Sprünge:
jal  ra, func       # Aufruf: ra = Rücksprung, springe zu func  (= 'call')
jalr x0, 0(ra)      # Rücksprung                                  (= 'ret')
beq  a0, a1, label  # springe, wenn a0 == a1
bne / blt / bge     # ≠ / < / ≥
j    label          # unbedingter Sprung
```

Mehr braucht man für das Projekt kaum. Der NPU-Treiber in C compiliert letztlich zu `sw`
(Register/Scratchpads schreiben) und `lw` (Status/Ergebnis lesen) auf die MMIO-Adressen.

## KT23.3 – Ein Funktionsaufruf, zerlegt

C-Code `int y = add3(x);` mit `int add3(int v){ return v+3; }`:

```asm
# Aufrufer:
    mv   a0, s0          # x nach a0 (Argument 1)
    jal  ra, add3        # Aufruf (ra = Rücksprung)
    mv   s1, a0          # Rückgabewert a0 nach y

# add3:
add3:
    addi a0, a0, 3       # a0 = a0 + 3 (Rückgabewert)
    jalr x0, 0(ra)       # ret
```

So übersetzt sich jede C-Funktion: Argumente in `a0…`, Ergebnis in `a0`, Rücksprung über `ra`.
Der Pipeline-Kern ([T3](T3-prozessor-architektur.md)) führt genau diese Befehle im Fließband
aus.

## KT23.4 – Pseudo-Befehle

Assembler kennt bequeme Kürzel, die zu echten Befehlen werden:

| Pseudo | echt |
|---|---|
| `li a0, N` | `lui` + `addi` (für große N) |
| `la a0, sym` | `auipc` + `addi` |
| `mv a0, a1` | `addi a0, a1, 0` |
| `call f` | `jal ra, f` |
| `ret` | `jalr x0, 0(ra)` |
| `nop` | `addi x0, x0, 0` (= `0x00000013`) |

Das `nop` ist `0x00000013` – genau das Byte-Muster, das beim `gp`-Bug
([KT14](KT14-crt0-linker-baremetal.md)) „gelesen" wurde, als Datenzugriffe im Code landeten.

## KT23.5 – Warum RISC-V so einfach ist

RISC-V ist eine **Load-Store-Architektur**: Gerechnet wird nur mit Registern; Speicher berührt
man ausschließlich mit `lw`/`sw`. Feste 32-Bit-Befehle, wenige Formate, keine versteckten
Seiteneffekte. Das macht den Dekoder klein ([T3.7](T3-prozessor-architektur.md)) und die ISA
überschaubar – einer der Gründe, warum man einen RISC-V-Kern überhaupt selbst bauen kann.

> 🦣 **Die Lehre dieses Anhangs.** RISC-V-Assembler ist eine kleine, reguläre Sprache: 32
> Register mit klaren Rollen, Rechnen nur in Registern, Speicher nur über `lw`/`sw`, Aufrufe
> über `ra`. Der ganze NPU-Treiber kocht auf dieser Ebene zu `sw`/`lw` auf MMIO-Adressen ein –
> und `crt0.S` ist nur ein halbes Dutzend dieser Befehle.
