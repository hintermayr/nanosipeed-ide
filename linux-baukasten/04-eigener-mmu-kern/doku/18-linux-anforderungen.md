# Kapitel 18 – Was Linux vom System verlangt

Bevor wir den Kernel bauen (Kapitel 19) und booten (Kapitel 20), klären wir: Was
genau braucht Linux, damit es auf unserem selbst gebauten System überhaupt laufen
*kann*? Dieses Kapitel ist die „Checkliste der Linux-Tauglichkeit" – und erklärt,
warum wir überhaupt so viel Aufwand (MMU, SBI, SDRAM) getrieben haben.

## 18.1 Die harte Untergrenze: ISA, MMU, Speicher

Linux ist kein kleines Programm. Es verlangt vom Prozessor:

| Anforderung | Warum | Bei uns |
|-------------|-------|---------|
| **M + A** (Mul/Div, Atomics) | Kernel & glibc nutzen beides | ✅ M2/M3 |
| **Privileg-Ebenen S + U** | Kernel läuft in S, Programme in U | ✅ M4 |
| **Sv32-MMU** | virtueller Speicher, Prozess-Schutz | ✅ M5 |
| **Timer** | Scheduler-Takt | ✅ M6/SBI |
| **mehrere MB RAM** | Kernel + Prozesse | ⚠️ nur 8 MB |
| **Konsole** | Ausgabe/Eingabe | ✅ SBI-Konsole |
| **Firmware (SBI)** | M-Mode-Dienste | ✅ M8/M9b.4 |

Die ersten sechs Zeilen haben wir in den Meilensteinen M1–M8 gebaut. Die kritische
Zeile ist **RAM**: 8 MB sind sehr knapp.

## 18.2 Die Readiness-Prüfung des Kerns

Bevor man einen echten Kernel-Boot versucht (jeder Versuch dauert wegen des
8-Minuten-Transfers lange), lohnt eine **Readiness-Prüfung** am Kern-Code: Hat er
wirklich alles, was Linux im frühen Boot anfasst? Drei Punkte wurden geprüft:

1. **Zeit-CSR (`rdtime`).** Linux liest die Zeit über den Befehl `rdtime` (CSR
   `time`, 0xC01). Unser Kern implementiert `time`/`cycle`/`instret` (sie liefern
   den Taktzähler). ✅ – sonst würde Linux beim ersten Zeitzugriff abstürzen.

2. **`misa` meldet RV32IMASU.** Linux liest `misa`, um die Fähigkeiten zu erfahren.
   Unser Wert `0x40141101` kodiert korrekt **I, M, A, S, U** (32-Bit). ✅ – fehlte
   das S- oder U-Bit, würde Linux den MMU/User-Betrieb verweigern.

3. **Nachsicht bei unbekannten CSRs.** Linux tastet beim Boot viele optionale CSRs
   ab. Unser Kern liefert bei unbekannten CSRs `0` und ignoriert Schreibzugriffe
   (statt „illegaler Befehl"). ✅ – diese Nachsicht ([Kapitel 10](10-privilegien-csr-traps.md))
   verhindert frühe Abstürze.

Alle drei grün → der Kern ist **ISA-seitig Linux-fähig**. Diese billige Prüfung am
Code ersparte potenziell stundenlange Fehlversuche am Board.

## 18.3 Die Konsole: der Treiber, den wir nicht haben

Ein überraschendes Problem: Unser UART ist selbst gebaut – Linux hat dafür **keinen
Treiber**. Normalerweise bräuchte man einen kernelbekannten UART (z. B. „ns16550"
oder „liteuart") und müsste dessen Register exakt nachbauen. Das wäre viel Arbeit.

Die elegante Lösung: **Konsole über die SBI** ([Kapitel 16](16-sbi.md)). Mit den
Boot-Parametern `earlycon=sbi` und `console=hvc0` schickt Linux jedes Zeichen per
`ecall` an unsere SBI. Linux „sieht" nur die SBI-Konsole, nicht unseren UART. So
umgehen wir das Treiber-Problem vollständig – ein großer Vorteil der SBI-Schicht.

## 18.4 Das Userspace-Problem: glibc passt nicht in 8 MB

Ein Kernel allein ist nutzlos – er braucht ein **Userspace**, mindestens ein erstes
Programm `/init`. Normalerweise baut man das mit **Buildroot** (ein Werkzeug, das
Kernel + Userspace erzeugt). Doch hier lauerte eine böse Überraschung:

⚠️ **Falle (real, fundamental).** Für **RISC-V 32-Bit** bietet Buildroot nur
**glibc** als C-Bibliothek an – die kleineren Alternativen **musl** und **uClibc**
sind dort nur für RISC-V **64-Bit** freigegeben. glibc ist mehrere MB groß und passt
zusammen mit dem Kernel **niemals in 8 MB**. Der Buildroot-Volluserspace-Weg ist auf
dieser Hardware schlicht **nicht gangbar**.

Die Konsequenz: Statt eines libc-Userspace bauen wir ein **winziges statisches
`/init` ohne libc** – ein wenige hundert Byte großes Programm, das direkt die
Linux-Systemaufrufe nutzt. Details in [Kapitel 19](19-kernel-bauen.md).

## 18.5 Die RAM-Rechnung

Machen wir die 8-MB-Rechnung konkret:
```
   8192 KB   gesamtes SDRAM
  −5268 KB   Linux-Kernel-Image
  ───────
  ≈2900 KB   frei für ALLES andere:
             - Kernel-Seitentabellen, Slab-Caches, Stacks
             - das initramfs (entpackt)
             - jeden laufenden Prozess
```
Rund 2,9 MB freier Arbeitsspeicher für einen Linux-6.6-Kernel – das ist **unter dem
Komfortbereich**. Linux 6.6 erwartet eher ≥ 16 MB. Ob es in 2,9 MB bis zum ersten
Programm kommt, ist offen – es kann auch „Out of memory" geben. Diese Grenze ist der
härteste Gegner des Projekts (siehe [Kapitel 21](21-debugging-ausblick.md)).

## 18.6 „Ohne C" bis in den Kernel

Weil unser Kern **keine Compressed-Befehle** kann ([Kapitel 6](06-riscv-isa.md)),
muss **auch der Kernel ohne C** übersetzt werden. Ein Kernel *mit* C-Befehlen würde
beim ersten komprimierten Befehl „illegaler Befehl" auslösen und sofort abstürzen.
Das durchzusetzen ist in der Kernel-Konfiguration überraschend knifflig (Kapitel 19).

## 18.7 Die Werkzeugfrage: welche Toolchain?

Der Kernel braucht eine **Linux-gerichtete** RISC-V-Toolchain – die bare-metal-
Toolchain (`riscv-none-elf-gcc`) kann eine Kernel-Komponente (die „vDSO") nicht
bauen. Wir nutzen `riscv64-linux-gnu-gcc` (per `apt` installierbar), der rv32
kompiliert. Das `/init` dagegen baut weiterhin die bare-metal-Toolchain (es braucht
keine libc). Auch das vertieft Kapitel 19.

## 18.8 Zusammenfassung

- Linux verlangt **M, A, S/U, Sv32-MMU, Timer, Konsole, SBI** – alles gebaut
  (M1–M8) – und **genug RAM**: hier der Engpass.
- Eine **Readiness-Prüfung** (rdtime ✅, misa=RV32IMASU ✅, nachsichtige CSRs ✅)
  bestätigte die ISA-Tauglichkeit, bevor ein teurer Boot-Versuch startete.
- Die **Konsole läuft über die SBI** – unser UART braucht keinen Linux-Treiber.
- **Userspace-Falle:** Buildroot bietet für RV32 nur glibc (zu groß) → wir bauen ein
  **winziges statisches `/init` ohne libc**.
- **RAM-Rechnung:** ~2,9 MB frei – unter Linux' Komfortbereich.
- **Ohne C** muss bis in den Kernel durchgezogen werden.

Jetzt wissen wir, *was* Linux braucht. Im nächsten Kapitel bauen wir den Kernel
wirklich – mit allen Konfigurations-Fallen.

---

*Weiter mit [Kapitel 19 – Den Linux-Kernel bauen](19-kernel-bauen.md).*
