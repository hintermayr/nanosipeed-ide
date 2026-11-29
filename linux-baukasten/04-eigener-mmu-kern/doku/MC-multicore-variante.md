# MC – Variante 2: Ein Multicore-System (Dual-Core-SMP)

Nachdem Kapitel KS gezeigt hat, dass der Einzelkern den GW2AR-18 erst zu rund einem
Drittel füllt, liegt die Frage nahe: **Passt ein zweiter Kern mit aufs FPGA – und
lässt sich daraus ein echtes Mehrkern-System (SMP) bauen?** Die kurze Antwort: **Ja.**
Dieses Kapitel zeigt, was dafür nötig ist, wie es umgesetzt wurde, wie es verifiziert
wird und was es auf dem FPGA kostet.

> SMP = *Symmetric Multiprocessing*: mehrere gleichberechtigte Kerne (RISC-V nennt sie
> **Harts**, „hardware threads") teilen sich einen gemeinsamen Speicher.

---

## MC.1 Was Multicore zusätzlich braucht

Zwei Kerne nebeneinanderzustellen genügt nicht. Vier Dinge kommen hinzu:

1. **Eindeutige Hart-ID.** Jeder Kern muss seine Nummer kennen (`mhartid`), um sich im
   Boot und in Datenstrukturen zu unterscheiden. Der Kern bekam dafür einen Parameter
   `HARTID`, der das CSR `0xF14` speist – rückwärtskompatibel (Standard 0).
2. **Ein Bus-Arbiter.** Beide Kerne greifen auf *denselben* Speicher zu. Ein Arbiter
   vergibt den Bus fair (Round-Robin) an genau einen Kern pro Zugriff.
3. **Unteilbare Atomics über Kerngrenzen.** Ein `amoswap`/`amoadd` liest und schreibt in
   zwei Bus-Takten. Dürfte der andere Kern dazwischen denselben Speicher anfassen, wäre
   das Atomic kaputt – und Spinlocks würden versagen. Lösung: der Kern meldet über das
   neue Signal `amo_hold`, dass er mitten in einem Read-Modify-Write steckt; der Arbiter
   **hält dann den Grant**, bis das Atomic fertig ist (**AMO-Lock**).
4. **Per-Hart-Interrupts.** Jeder Hart braucht einen eigenen Timer (`mtimecmp`) und einen
   Software-Interrupt (`msip`) für **IPIs** (Inter-Processor-Interrupts, mit denen ein
   Kern den anderen weckt). Dafür entstand der Multi-Hart-CLINT `clint_mc.v`.

---

## MC.2 Aufbau des Dual-Core-SoC

`soc_dualcore_top.v` setzt genau diese Teile zusammen:

```mermaid
flowchart TB
    C0["Kern 0 · rv32ima_mmu_core · HARTID 0"]
    C1["Kern 1 · rv32ima_mmu_core · HARTID 1"]
    ARB["Bus-Arbiter · Round-Robin · AMO-Lock via amo_hold"]
    MEM["gemeinsames Block-RAM · 32 KiB"]
    UART["UART-TX"]
    CL["Multi-Hart-CLINT · clint_mc"]
    C0 -->|Anforderung · amo_hold| ARB
    C1 -->|Anforderung · amo_hold| ARB
    ARB -->|ein Grant je Zugriff| MEM
    ARB --> UART
    ARB --> CL
    CL -->|mtip0 · msip0| C0
    CL -->|mtip1 · msip1| C1
```

- **Beide Kerne** sind exakt derselbe `rv32ima_mmu_core` – nur mit unterschiedlichem
  `HARTID`-Parameter instanziiert. Kein Kern ist „Master".
- Der **Arbiter** wählt pro Zugriff einen Kern (abwechselnd bei gleichzeitigem Wunsch).
  Steht `amo_hold` des gewählten Kerns an, bleibt der Grant bei ihm – so wird das Atomic
  unteilbar. Der nicht gewählte Kern wartet einen Takt (sein `mem_ready` bleibt 0).
- Der **Multi-Hart-CLINT** hat je Hart ein `msip` (bei `0x0000 + 4·hart`) und ein
  `mtimecmp` (bei `0x4000 + 8·hart`) bei *einer* gemeinsamen `mtime`. `mtip[h]` und
  `msip[h]` gehen an `irq_timer`/`irq_soft` des jeweiligen Kerns.

**Der Boot (`start_smp.S`):** Beide Harts starten bei PC 0. Jeder liest `mhartid` und
setzt seinen eigenen Stack (`sp = _stack_top − hartid·8 KiB`). Nur Hart 0 nullt den
BSS-Bereich; Hart 1 wartet an einer Barriere (einem `.data`-Flag, das aus dem Image mit
0 geladen wird) und läuft erst los, wenn Hart 0 die Initialisierung freigibt.

---

## MC.3 Verifikation: der SMP-Selbsttest

`test_smp.c` (gefahren von `sim_dualcore.sh` auf dem Testrahmen `tb_dualcore.v`) prüft
selbstständig die vier Kernfragen eines Mehrkern-Systems. Ergebnis:

```
== SMP Dual-Core Selbsttest ==
mhartid 0/1      OK
Spinlock-Mutex   OK
IPI 0 nach 1     OK
per-Hart-Timer   OK
PASS 0x00000004/0x00000004
counter=0x000007d0  (erwartet 0x000007d0)
```

Im Einzelnen:

| Test | Was er beweist |
|---|---|
| **mhartid 0/1** | Beide Kerne lesen ihre eindeutige Hart-ID (0 bzw. 1). |
| **Spinlock-Mutex** | Beide Harts erhöhen einen gemeinsamen Zähler je 1000-mal, geschützt durch einen `amoswap`-Spinlock. Ergebnis `0x7d0` = 2000 = exakt 2·1000 – **kein** einziges Inkrement ging durch eine Wettlaufsituation verloren. Das beweist, dass Atomics über Hart-Grenzen **unteilbar** sind (AMO-Lock wirkt). |
| **IPI 0 nach 1** | Hart 0 schreibt `msip[1]` → Hart 1 nimmt einen Machine-Software-Interrupt und quittiert ihn. Die Inter-Processor-Interrupts funktionieren. |
| **per-Hart-Timer** | Jeder Hart macht sein *eigenes* `mtimecmp` scharf und bekommt seinen eigenen Timer-Interrupt – der Multi-Hart-CLINT adressiert die Harts korrekt getrennt. |

Der Spinlock-Test ist der entscheidende: Ohne korrekte, kerngrenzen-übergreifende
Atomics käme bei 2000 konkurrierenden Inkrementen fast nie exakt 2000 heraus.

---

## MC.4 Was es auf dem FPGA kostet

Synthese + Place-and-Route von `soc_dualcore_top` auf dem **GW2AR-18C** (Tang Nano 20K),
im Vergleich zum Einzelkern-Design aus Kapitel KS:

| Ressource | Einzelkern-SoC | Dual-Core-SoC | Verfügbar | Dual-Core-Auslastung |
|---|---:|---:|---:|---:|
| LUT4 | 6 667 | 13 465 | 20 736 | 64 % |
| DFF (Register) | 2 192 | 2 739 | 15 552 | 17 % |
| ALU | 1 198 | 1 440 | 15 552 | 9 % |
| BSRAM | 10 | 16 | 46 | 34 % |
| DSP (MULT36X36) | 1 | 2 | 12 | 16 % |
| rPLL | 1 | 0 (Takt direkt) | 2 | 0 % |

Taktabschluss (Fmax `soc.clk`): **≈ 49 MHz**.

Hinweis zu einzelnen Zeilen: Der Einzelkern-SoC enthält SDRAM-Controller, SD-Controller
und PLIC (viele Register, eigene PLL), das schlanke Dual-Core-Test-SoC nicht – daher hat
es trotz **zweier** Kerne nur wenig mehr Register, keine PLL (der Testtakt geht direkt
hinein), aber deutlich mehr LUT4 (die beiden Kerne dominieren) und mehr Block-RAM
(32 KiB gemeinsamer Speicher).

**Fazit:** Der zweite Kern passt klar. Mit **64 % der LUT4**, **17 % der Register** und
**34 % des Block-RAM** bleibt spürbar Luft. Der mit Abstand größte Posten sind die beiden
Kerne (zusammen ~13 500 LUT4); die im Einzelkern-SoC enthaltene Peripherie
(SDRAM/SD/PLIC) kostet nur wenige hundert LUT4. Ein **voll ausgestatteter** Dual-Core mit
SDRAM, SD und PLIC läge daher bei grob ~70 % LUT4 – und würde damit **immer noch bequem**
auf den GW2AR-18 passen. DSP (2 von 12) und Block-RAM bleiben weit offen.

> Hinweis: Das Dual-Core-Design ist bewusst schlank (gemeinsames Block-RAM statt SDRAM,
> nur UART-TX) – es demonstriert die SMP-Mechanik, nicht die volle Peripherie. Ein
> Dual-Core mit SDRAM + SD + PLIC läge entsprechend höher, bliebe aber deutlich im Rahmen
> des Chips.

---

## MC.5 Ehrliche Grenze: bis zum SMP-Linux fehlt noch etwas

Das hier Gebaute ist ein **funktionierendes SMP-Grundgerüst** – zwei Kerne, die sich
Speicher teilen, sich per Atomics synchronisieren und sich per IPI/Timer-Interrupt
steuern. Für ein **Linux mit zwei aktiven Kernen** kämen noch dazu:

- **LR/SC über Kerngrenzen:** Unser Spinlock-Beweis nutzt `amoswap` (vom AMO-Lock
  abgesichert). Eine global korrekte **LR/SC-Reservierung**, die ein Store des anderen
  Harts bricht, ist noch nicht umgesetzt – Linux nutzt beide Primitive.
- **PLIC mit Per-Hart-Kontexten:** Externe Interrupts (UART, Netzwerk) müssen gezielt an
  einen Hart zustellbar sein.
- **Sekundär-Hart-Start über SBI (HSM):** Linux erwartet, dass Hart 0 bootet und die
  weiteren Harts über die SBI-Hart-State-Management-Erweiterung geweckt werden.

Diese Schritte sind die logische Fortsetzung – das Fundament (eindeutige Harts,
Arbiter mit unteilbaren Atomics, Multi-Hart-CLINT) steht und ist bewiesen.

---

## MC.6 Selbst ausprobieren

```bash
cd linux-baukasten/04-eigener-mmu-kern
export PATH="$HOME/oss-cad-suite/bin:$PATH"
./sim_dualcore.sh        # erwartet: PASS 0x00000004/0x00000004 + '$'
```

Beteiligte Dateien: `soc_dualcore_top.v` (SoC + Arbiter), `clint_mc.v`
(Multi-Hart-CLINT), `rv32ima_mmu_core.v` (Kern, jetzt mit `HARTID` + `amo_hold`),
`start_smp.S` + `test_smp.c` (Firmware beider Harts), `link_smp.ld`, `tb_dualcore.v`.
