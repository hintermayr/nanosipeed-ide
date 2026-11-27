# Anhang C – Fehlerkatalog (alle Fallen)

Die wertvollste Sammlung des Projekts: jede Falle, die real auftrat – mit Symptom,
Ursache und Lösung. Wer nachbaut, spart sich damit Stunden.

## C.1 FPGA / Synthese

### BRAM wird zu LUT-RAM (149 % Auslastung)
- **Symptom:** nextpnr meldet „LUT4 149 %", das Design passt nicht.
- **Ursache:** Das Boot-RAM steht mit *bedingtem* Leseport im großen Bus-Block →
  die Synthese baut es aus LUTs statt BSRAM.
- **Lösung:** RAM in **eigenen** Always-Block, **bedingungsloser** registrierter
  Leseport (`bram_do <= bram[widx];` jeden Takt). → 27 %, 8 BSRAM. ([Kapitel 14](14-soc-top.md))

### gowin_pack: VCO not in range
- **Symptom:** `Exception: VCO = ... MHz not in range 500.0 - 1250.0 MHz`.
- **Ursache:** PLL-VCO zu niedrig. `VCO = FCLKIN × ODIV_SEL`. Bei 27 MHz × 16 = 432.
- **Lösung:** `ODIV_SEL` so wählen, dass VCO in **500–1250 MHz** liegt (z. B. 32 →
  864 MHz), Ausgang bleibt 27 MHz. ([Kapitel 13](13-sdram.md))

### SDRAM liest nur 0
- **Symptom:** alle SDRAM-Lesezugriffe liefern 0.
- **Ursache:** nextpnr mit `--vopt ioreg_in_iob` gebaut (bekannter Bug).
- **Lösung:** dieses Flag **weglassen**. ([Kapitel 4](04-toolchain.md))

### .cst-Zeile wird ignoriert
- **Symptom:** ein Pin ist nicht zugeordnet, obwohl in der Constraints-Datei.
- **Ursache:** fehlendes **Semikolon** am Zeilenende (Parser überspringt die Zeile).
- **Lösung:** jede `.cst`-Zeile mit `;` abschließen. ([Kapitel 4](04-toolchain.md))

### Timing nicht erfüllt (fmax < Zieltakt)
- **Symptom:** nextpnr meldet fmax deutlich unter dem Takt; Chip rechnet falsch.
- **Ursache:** zu hoher Takt gewählt (z. B. 60 MHz bei fmax 38 MHz).
- **Lösung:** Takt ≤ fmax wählen (wir: 27 MHz). ([Kapitel 2](02-fpga-grundlagen.md))

## C.2 Prozessor-Design (Verilog)

### AMO schreibt falschen Wert
- **Symptom:** Atomic-Test schlägt fehl, falscher Wert im Speicher.
- **Ursache:** Der neue Wert wurde aus einem noch *alten* Registerinhalt berechnet
  (ein Takt zu früh).
- **Lösung:** neuen Wert aus dem **frisch geladenen** `mem_rdata` berechnen.
  ([Kapitel 9](09-a-extension.md))

### SDRAM-Controller verklemmt bei Read→Read
- **Symptom:** Timeout in der Sim bei direkt aufeinanderfolgenden Lesezugriffen.
- **Ursache:** Der nächste `req` wird gesetzt, bevor der Controller „req war low"
  erkennt → Deadlock.
- **Lösung:** `armed`-Flag: wird gesetzt, sobald `req` low; IDLE akzeptiert nur
  `req && armed`. ([Kapitel 13](13-sdram.md))

### MMU liest Zufallswerte aus Seitentabellen
- **Symptom:** MMU-Test faultet unerwartet; Übersetzung falsch.
- **Ursache:** Seitentabellen im BSS sind in der Sim undefiniert (nicht in
  `firmware.hex`).
- **Lösung:** Tabellen in `main()` explizit nullen, bevor man sie nutzt.
  ([Kapitel 11](11-mmu-sv32.md))

### Timer feuert nie
- **Symptom:** Timer-Interrupt bleibt aus.
- **Ursache:** `mtimecmp` ist nach Reset all-ones; nur das untere Wort gesetzt →
  Vergleichswert bleibt riesig.
- **Lösung:** das **obere** `mtimecmp`-Wort auf 0 setzen. ([Kapitel 12](12-clint-plic.md))

## C.3 Firmware / Bare-Metal

### Linker-Fehler `__mulsi3`/`__udivsi3` undefined
- **Symptom:** Firmware linkt nicht.
- **Ursache:** Laufzeit-`*`/`/`/`%` ohne M-Extension und ohne libc (kein `__mulsi3`).
- **Lösung:** auf M-Kern bauen, oder in C `*`/`/` vermeiden (Dezimal per
  Subtraktion). ([Kapitel 7](07-rv32i-kern.md))

### Stack-Absturz
- **Symptom:** Firmware stürzt unerklärlich ab.
- **Ursache:** Linker-Skript-RAM größer als das echte BRAM → Stackpointer außerhalb.
- **Lösung:** `LENGTH` im Linker-Skript an die echte RAM-Größe anpassen.
  ([Kapitel 15](15-bare-metal.md))

### Hardware-Register „ändert sich nicht"
- **Symptom:** Warteschleife auf ein Statusbit hängt oder wird übersprungen.
- **Ursache:** Zugriff ohne `volatile` → Compiler optimiert ihn weg.
- **Lösung:** Hardware-Register immer als `volatile` deklarieren. ([Kapitel 15](15-bare-metal.md))

## C.4 Serielles Laden / Boot-Chain

### Korrupter Kernel nach Upload
- **Symptom:** Transfer läuft durch, Kernel bootet nicht / faultet.
- **Ursache:** Firmware sendet beim Empfang (z. B. Fortschrittspunkte) → blockiert
  TX, verschluckt RX-Bytes (UART ohne FIFO).
- **Lösung:** während des Empfangs **nichts** senden. ([Kapitel 17](17-boot-chain.md))

### „kein SENDKERNEL" / beide warten ewig
- **Symptom:** Host-Skript meldet Timeout, Board hängt.
- **Ursache:** Board sendet „SENDKERNEL" einmalig; Host öffnet den Port zu spät und
  verpasst es (Wettrennen).
- **Lösung:** Host kurz lauschen, dann **trotzdem senden** (Board wartet schon).
  ([Kapitel 17](17-boot-chain.md))

## C.5 Linux-Kernel-Bau

### „No C library enabled" (Buildroot)
- **Symptom:** Buildroot bricht ab.
- **Ursache:** Für RV32 bietet Buildroot nur glibc (musl/uClibc nur RV64) → mit
  falscher ISA keine libc wählbar; und glibc passt nicht in 8 MB.
- **Lösung:** Buildroot-Userspace aufgeben; stattdessen statisches `/init` ohne libc.
  ([Kapitel 18](18-linux-anforderungen.md))

### vDSO-Build-Fehler
- **Symptom:** `error: '__vdso_rt_sigreturn_offset' undeclared`.
- **Ursache:** bare-metal-Toolchain kann die vDSO nicht bauen.
- **Lösung:** Kernel mit **`riscv64-linux-gnu-gcc`** (Linux-Toolchain) bauen.
  ([Kapitel 19](19-kernel-bauen.md))

### Kernel hat Compressed-Befehle (obwohl abgeschaltet)
- **Symptom:** `objdump | grep c.` findet `c.`-Befehle; Kernel würde „illegal
  instruction" auslösen.
- **Ursache:** `CONFIG_EFI` macht `select RISCV_ISA_C` → C lässt sich nicht
  abschalten.
- **Lösung:** **`CONFIG_EFI` ausschalten**, dann bleibt `RISCV_ISA_C` aus.
  ([Kapitel 19](19-kernel-bauen.md))

### Image 21 MB (passt nicht in 8 MB)
- **Symptom:** `arch/riscv/boot/Image` ist ~21 MB, obwohl der Inhalt ~4,5 MB ist.
- **Ursache:** `CONFIG_STRICT_KERNEL_RWX` richtet Sektionen auf 4-MB-Grenzen aus →
  16 MB Null-Padding im rohen Image.
- **Lösung:** `CONFIG_STRICT_KERNEL_RWX` abschalten → Image ~5 MB.
  ([Kapitel 19](19-kernel-bauen.md))

## C.6 Linux-Boot (letzte Meile)

### Kernel stumm, Instruction Page Fault in relocate_enable_mmu (0x98)
- **Symptom:** nach „Starte Linux" nichts; SBI-Diagnose zeigt
  `mcause=12, mepc=mtval=0x80000098` (= `relocate_enable_mmu`).
- **Ursache:** Image an RAM-Basis geladen → MMU-Umschaltung scheitert früh.
- **Lösung:** Kernel an **`0x8020_0000`** laden → Fault wandert weiter nach
  `setup_vm` (nächster Eintrag). ([Kapitel 20/21](20-linux-boot-intern.md))

### BUG_ON in setup_vm (mcause 3, ebreak)
- **Symptom:** SBI-Diagnose zeigt `mcause=3, mepc=0x8059081C` → `setup_vm +0x78`.
- **Ursache:** `setup_vm` verlangt eine **4-MB-ausgerichtete** Ladeadresse
  (PMD_SIZE bei Sv32). `0x8020_0000` ist nur 2-MB-ausgerichtet.
- **Lösung (offen):** 4-MB-ausgerichtete Ladeadresse (`0x8000_0000`/`0x8040_0000`);
  bei `0x8000_0000` ist dann aber `relocate_enable_mmu` zu prüfen (MMU-Trampolin).
- **Technik:** SBI-Diagnose-Sonde (`mdiag`, `medeleg=0`) + `System.map`-Auflösung
  macht jeden Fault exakt benennbar. ([Kapitel 21](21-debugging-ausblick.md))

---

*Zurück zum [Inhaltsverzeichnis](00-index.md).*
