# Kapitel 8 – Die M-Extension: Multiplizieren & Dividieren (M2)

Der RV32I-Kern aus M1 kann addieren, aber nicht multiplizieren oder dividieren.
Linux und die meiste C-Software setzen das aber voraus. Meilenstein M2 ergänzt die
**M-Extension**. Datei: `rv32im_core.v` (= M1 + Multiplizierer + Dividierer).

## 8.1 Welche Befehle die M-Extension bringt

Acht Befehle, alle im R-Format (Register × Register → Register):

| Befehl | Bedeutung |
|--------|-----------|
| `MUL` | untere 32 Bit des Produkts |
| `MULH` / `MULHU` / `MULHSU` | obere 32 Bit (signed/unsigned/gemischt) |
| `DIV` / `DIVU` | Division (mit/ohne Vorzeichen) |
| `REM` / `REMU` | Rest (Modulo) |

`MULH*` ist wichtig, weil ein 32×32-Produkt **64 Bit** breit ist – die obere Hälfte
holt man mit `MULH`.

## 8.2 Der Multiplizierer: eine Zeile, ein DSP-Block

Multiplizieren ist in Verilog erstaunlich einfach – man schreibt einfach `*`:
```verilog
wire [63:0] produkt = x_rs1 * x_rs2;   // 32x32 -> 64 Bit
```
Die Synthese bildet das auf einen **DSP-Block** ab (`MULT36X36` beim GW2AR). Der
rechnet das Produkt in **einem Takt**. Keine Handarbeit nötig – wir nutzen nur die
eingebaute Hardware des FPGA (siehe [Kapitel 2](02-fpga-grundlagen.md)).

Für die vorzeichenbehafteten Varianten muss man die Operanden passend als signed
behandeln und die richtige Hälfte (`[31:0]` oder `[63:32]`) nehmen.

## 8.3 Der Dividierer: iterativ über 32 Takte

Division ist anders: Es gibt keinen „`/`-DSP-Block". Wir bauen einen klassischen
**iterativen Dividierer** (restoring division), der – wie man es per Hand mit
schriftlicher Division täte – Bit für Bit arbeitet. Das dauert **32 Takte** (ein
Takt pro Ergebnisbit).

📐 **Diagramm – Prinzip der schriftlichen Division (binär):**

```
   Dividend ─┐   Für jedes der 32 Bit (von oben):
             ▼     1. Rest um 1 nach links schieben, nächstes Bit nachziehen
   ┌──────────────┐  2. Passt der Divisor in den Rest?
   │ Rest-Register│     ja  → Ergebnisbit = 1, Rest -= Divisor
   └──────────────┘     nein → Ergebnisbit = 0
             ▲
   Divisor ──┘
```

Dafür braucht der Kern einen eigenen Zustand `S_DIV`, in dem er 32 Takte lang
iteriert, bevor er das Ergebnis zurückschreibt und zum nächsten Befehl geht. In der
FSM sieht das vereinfacht so aus:
```verilog
S_DIV: begin
    // ein Iterationsschritt: schieben, vergleichen, ggf. subtrahieren
    if (schritt == 31) begin
        regs[rd] <= (ist_rem) ? rest : quotient;
        state    <= S_FETCH;
    end else schritt <= schritt + 1;
end
```

## 8.4 Die Sonderfälle – die RISC-V-Spec ist penibel

Division hat kniffelige Randfälle, die RISC-V **exakt** vorschreibt. Hält man sich
nicht daran, laufen Programme subtil falsch:

| Fall | `DIV`/`DIVU` liefert | `REM`/`REMU` liefert |
|------|----------------------|----------------------|
| Division durch **0** | alle Einsen (−1) | den Dividenden selbst |
| `INT_MIN / −1` (Überlauf) | `INT_MIN` | 0 |

Diese Fälle müssen explizit abgefangen werden – ein `a/b` in Hardware würde sich
sonst bei `b=0` undefiniert verhalten.

## 8.5 Verifikation: differenziell, jede Instruktion erzwungen

Der Test (`sim_m2.sh` mit `tb_md.v` und `test_muldiv.c`) ist raffiniert: Das
Testprogramm erzwingt per **Inline-Assembler jede einzelne M-Instruktion** mit
mehreren Operandenpaaren – inklusive der Sonderfälle (Division durch 0,
`INT_MIN/−1`). Dann läuft dasselbe Programm auf unserem Kern **und** auf einem
PicoRV32 mit aktivierter Multiplikation/Division. Die Ausgaben müssen **byte-
identisch** sein. Ergebnis: alle 8 Befehle × 8 Operandenpaare stimmen überein.

💡 **Hintergrund – warum Inline-Assembler?** Ein C-Compiler könnte eine
Multiplikation „wegoptimieren" (z. B. `x*4` durch einen Shift ersetzen). Um
*wirklich* die `MUL`-Hardware zu testen, zwingt man den konkreten Befehl mit
`asm volatile("mul %0,%1,%2" ...)` in den Code. So prüft man die Hardware, nicht
den Optimierer.

## 8.6 Warum M so wichtig für Linux ist

Der Linux-Kernel und die C-Bibliothek sind voll von Multiplikationen und
Divisionen (Adressberechnungen, Zeitumrechnungen, Zufallszahlen …). Ohne
Hardware-`M` müsste jede davon per Software emuliert werden – in einem Bare-Metal-
Umfeld ohne libc ist das nicht verfügbar. Mit `M` dagegen erzeugt der Compiler
direkt `mul`/`div`-Befehle, die unser Kern ausführt. Deshalb ist `M` Pflicht für
„richtiges" Linux (`riscv,isa = "rv32ima"` im Device-Tree).

Praktischer Nebeneffekt: Unsere Firmware (SBI, Testprogramme) darf `%` und `/` in
C benutzen – der Compiler macht daraus `rem`/`div`, kein Bibliotheksaufruf. Das
nutzen z. B. unsere Dezimalausgaben (`v % 10`, `v / 10`).

## 8.7 Zusammenfassung

- M2 ergänzt die **M-Extension**: `MUL(H), DIV(U), REM(U)` – acht Befehle.
- **Multiplikation**: eine Verilog-Zeile `*` → ein **DSP-Block**, ein Takt.
- **Division**: iterativer Dividierer, **32 Takte**, eigener Zustand `S_DIV`.
- Die **Sonderfälle** (durch 0, `INT_MIN/−1`) sind exakt nach Spec abgefangen.
- Verifiziert **differenziell gegen PicoRV32**, jede Instruktion per Inline-Asm
  erzwungen.
- `M` ist **Pflicht für Linux** und erspart Software-Emulation.

Als Nächstes geben wir dem Kern atomare Speicheroperationen – die **A-Extension**,
Grundlage für Sperren und Mehrkern-Betriebssysteme.

---

*Weiter mit [Kapitel 9 – Die A-Extension: Atomics (M3)](09-a-extension.md).*
