# Vom Transistor zum Linux
### oder: ich baue meinen Prozessor selbst
#### Ein komplett selbst gebauter RISC-V-Computer auf dem Tang Nano 20K

**von Mammut**

*Superdetailliertes Lehrbuch & Schritt-für-Schritt-Anleitung zum Selbermachen*

---

Dieses Buch beschreibt – von Grund auf und für Neulinge wie Fortgeschrittene
verständlich – wie auf einem 20-Euro-FPGA-Board ein **kompletter, selbst
entworfener Computer** entsteht: eigener RISC-V-Prozessor, eigener
Speichercontroller, eigene Firmware, bis hin zum Versuch, **Linux** darauf zu
booten. Jeder Baustein wird erklärt – nicht nur *wie*, sondern *warum*.

> **Für wen ist das?** Für alle, die verstehen wollen, wie ein Computer *wirklich*
> funktioniert – von der Logikzelle im FPGA über den Befehlssatz des Prozessors
> bis zum Betriebssystem. Vorwissen hilft, ist aber nicht nötig: Die Grundlagen
> werden in Teil I aufgebaut.

---

## Wie dieses Buch zu lesen ist

Das Buch hat vier Teile plus Anhänge. Jeder Teil baut auf dem vorigen auf, aber
die Kapitel sind so geschrieben, dass man auch quer einsteigen kann. Diagramme
(als ASCII-Blockbilder und Mermaid) veranschaulichen Abläufe und Strukturen.

**Symbole im Text:**
- 💡 **Hintergrund** – vertiefendes Know-how, das man nicht zwingend braucht.
- ⚠️ **Falle** – ein konkreter Stolperstein, den wir real getroffen haben.
- 🔧 **Praxis** – ein Befehl oder Schritt zum Selbermachen.
- 📐 **Diagramm** – eine Skizze.

---

## Inhaltsverzeichnis

### Teil I – Grundlagen (Background-Know-how)
1. [Einleitung & Projektüberblick](01-einleitung.md)
1b. [Das Tang Nano 20K im Detail (Board, Schaltplan, Daten)](01b-board-detail.md)
- [H1. Die Hardware im Detail: Modul, Schaltplan und der GW2AR-FPGA](H1-hardware-fpga-detail.md)
- [H2. Der offizielle Schaltplan Blatt für Blatt (mit Original-Blättern)](H2-schaltplan.md)

**Elektronik- & Logik-Grundlagen (vom Transistor aufwärts):**
- [G1. Vom Transistor zum Logikgatter](G1-transistor-gatter.md)
- [G2. Zahlensysteme und Rechnen in Hardware](G2-zahlensysteme.md)
- [G3. Boolesche Algebra und Schaltnetze](G3-boolesche-logik.md)
- [G4. Flipflops, Register und Zustandsautomaten](G4-flipflops-fsm.md)
- [G5. Takt, Timing und Pipelining](G5-pipelining-timing.md)
- [G6. Speicher: SRAM, DRAM, Flash & ROM](G6-speicher-technologien.md)
- [G7. Maschinensprache, Assembler und das ELF-Format](G7-assembler-elf.md)
- [G8. Vom C-Code zum Programm: Compiler, Linker, Linker-Skript](G8-compiler-linker.md)
- [G9. Speicherhierarchie und Caches](G9-speicherhierarchie-cache.md)
- [G10. Memory-mapped I/O und Busprotokolle](G10-mmio-busse.md)
- [G11. Interrupts und Ausnahmen: das Konzept](G11-interrupts-konzept.md)
- [G12. Virtueller Speicher: das Konzept](G12-virtueller-speicher-konzept.md)
- [G13. Was ein Betriebssystem tut: Grundlagen](G13-betriebssystem-grundlagen.md)
- [G14. Serielle Schnittstellen und Busse im Vergleich](G14-serielle-busse.md)
- [G15. Fehlererkennung: Parität, Prüfsummen und CRC](G15-fehlererkennung-crc.md)
- [G16. Rechnerarchitektur: Von-Neumann, Harvard und der Befehlszyklus](G16-von-neumann-befehlszyklus.md)
- [G17. Digitale Signale in der Praxis (Pegel, Metastabilität, Entprellen)](G17-digitale-signale.md)
- [G18. Der Open-Source-FPGA-Flow: yosys, nextpnr, apicula](G18-open-source-fpga-flow.md)

2. [Wie ein FPGA funktioniert](02-fpga-grundlagen.md)
3. [Digitale Logik & Verilog-Crashkurs](03-verilog-crashkurs.md)
4. [Die Open-Source-FPGA-Toolchain](04-toolchain.md)
5. [Wie ein Prozessor funktioniert](05-prozessor-grundlagen.md)
6. [Die RISC-V-Architektur im Detail](06-riscv-isa.md)

### Teil II – Der eigene Prozessor
7. [RV32I – der Basiskern (M1)](07-rv32i-kern.md)
8. [Die M-Extension: Multiplizieren & Dividieren (M2)](08-m-extension.md)
9. [Die A-Extension: Atomics (M3)](09-a-extension.md)
10. [Privilegien, CSRs & Traps (M4)](10-privilegien-csr-traps.md)
11. [Die Sv32-MMU: virtueller Speicher (M5)](11-mmu-sv32.md)
12. [CLINT & PLIC: Timer und Interrupts (M6)](12-clint-plic.md)
13. [SDRAM: Physik und Controller (M7/M9b.2)](13-sdram.md)
14. [Der SoC-Top und die Bus-Fabric (M9a)](14-soc-top.md)
- [KS. Schematische Übersicht des Kerns und FPGA-Ressourcen](KS-kern-schema-ressourcen.md)
- [MC. Variante 2: Ein Multicore-System (Dual-Core-SMP)](MC-multicore-variante.md)
- [CO. Variante 3: Ein Co-Prozessor (zweiter Kern als Helfer)](CO-co-prozessor-helfer.md)

### Band 2 – Einführung
0. [Eine kurze Einführung in Linux](00-einfuehrung-linux.md)

### Teil III – Software & Firmware
15. [Bare-Metal-Programmierung des Kerns](15-bare-metal.md)
16. [SBI: die Firmware-Schnittstelle (M8/M9b.4)](16-sbi.md)
17. [Der Boot-Prozess und die Boot-Chain](17-boot-chain.md)

### Teil IV – Linux
18. [Was Linux vom System verlangt](18-linux-anforderungen.md)
19. [Den Linux-Kernel bauen](19-kernel-bauen.md)
20. [Der Linux-Boot-Vorgang von innen](20-linux-boot-intern.md)
21. [Debugging, Grenzen und Ausblick](21-debugging-ausblick.md)
22. [Die letzte Meile: Linux bootet durch bis /init](22-linux-boot-geschafft.md)
22b. [Der vollständige Blocker-Katalog: acht Bugs zwischen Kernel und Konsole](22b-kernel-blocker-katalog.md)
23. [Eine eigene Shell: mit dem selbst gebauten Kern reden](23-interaktive-shell.md)
24. [Schneller und schärfer: TLB, Werkzeug-Shell und 36 MHz](24-tempo-tlb-takt.md)
25. [Ein echtes Dateisystem von der SD-Karte: der erste eigene Linux-Treiber](25-sd-dateisystem.md)
26. [Das Userland ausbauen: eine Shell, die man benutzen kann](26-userland-ausbau.md)

### Teil V – Vertiefungen (superdetailliert)
- [V1. Der Datenpfad Takt für Takt](V1-datenpfad-detail.md)
- [V2. Sv32-Übersetzung Schritt für Schritt](V2-mmu-walk-beispiel.md)
- [V3. SDRAM-Timing im Detail](V3-sdram-timing.md)
- [V4. Ein SBI-Aufruf Takt für Takt](V4-sbi-aufruf-detail.md)
- [V5. Der Trap- und Interrupt-Pfad Takt für Takt](V5-trap-irq-detail.md)
- [V6. Atomare Befehle (lr/sc, AMO) Takt für Takt](V6-atomics-detail.md)
- [V7. Der SoC-Bus und die Adressdekodierung Takt für Takt](V7-soc-bus-detail.md)
- [V8. Der Boot-Vorgang Takt für Takt: vom Reset bis S-Mode](V8-boot-vorgang-detail.md)
- [V9. Takterzeugung mit der rPLL (und die SDRAM-Phase)](V9-pll-takt-detail.md)
- [V10. Multiplizieren und Dividieren in Hardware (M-Extension) Takt für Takt](V10-m-extension-detail.md)
- [V11. Ein SD-Blocklesezugriff (CMD17) Takt für Takt](V11-sd-blockread-detail.md)
- [V12. Der CANopen-Nachrichtenfluss auf dem Bus](V12-canopen-fluss-detail.md)
- [V13. Ein Timer-Interrupt von Ende zu Ende (CLINT → Handler) Takt für Takt](V13-timer-irq-detail.md)

### Teil VI – Selbermachen: Schritt für Schritt
- [S1. Werkzeuge installieren & die NanoSipeed IDE](S1-werkzeuge-ide.md)
- [S2. Die NanoSipeed IDE bedienen](S2-ide-bedienen.md)
- [SIM. Die CPU im Simulator erstellen, prüfen und verifizieren](SIM-cpu-im-simulator.md)
- [S3. Den eigenen Kern simulieren (M1–M9 nachstellen)](S3-kern-simulieren.md)
- [S4. Vom Kern zum Bitstream aufs Board](S4-bitstream-board.md)
- [S5. Linux komplett selbst bauen und booten](S5-linux-selbst-bauen.md)
- [S8. Der Linux-Build superausführlich: vom Quelltext zum Image](S8-linux-build-make-detail.md)
- [L1. Kernel/Linux Schritt für Schritt bauen (punktgenaue Anleitung)](L1-kernel-schritt-fuer-schritt.md)
- [S6. MicroPython bauen und aufspielen](S6-micropython.md)
- [S7. Kernel-Modul kompilieren (Schritt für Schritt)](S7-kernel-modul.md)
- [KP1. Kernel-Programmierung: Grundlagen und Denkweise](KP1-kernel-programmierung-grundlagen.md)
- [KP2. Kernel-Module programmieren (mit Beispielen)](KP2-kernel-module-programmieren.md)
- [KP3. Zeichengeräte-Treiber programmieren (/dev, read/write)](KP3-kernel-zeichengeraete.md)
- [KP4. Hardwarenahe Kernel-Treiber (MMIO, Interrupts, Device Tree)](KP4-kernel-treiber-hardware.md)
- [S9. Simulieren, Testen und Fehler finden (Methodik)](S9-simulation-debugging.md)
- [S10. Eine eigene Peripherie hinzufügen (End-zu-End)](S10-eigene-peripherie.md)
- [S11. Den Bitstream dauerhaft brennen und von Flash booten](S11-flash-brennen.md)
- [S12. Eigene Bare-Metal-Firmware schreiben, bauen und testen](S12-bare-metal-workflow.md)
- [CP1. Hardwarenahes C: Datentypen, Zeiger, Bits und Register](CP1-c-hardwarenah-grundlagen.md)
- [CP2. Compilieren: die Toolchain von C bis Binär](CP2-c-compilieren-toolchain.md)
- [CP3. Debuggen hardwarenah: ohne Debugger zur Ursache](CP3-c-debuggen.md)
- [CP4. Übertragung zum Zielsystem: von der Firmware aufs Silizium](CP4-c-uebertragung-zielsystem.md)
- [S13. MicroPython nutzen: REPL, eigene Skripte, Grenzen](S13-micropython-nutzen.md)
- [S14. Taktgrenze ausreizen: SDRAM-Wand, Serial→SD-Update und L1-Cache](S14-takt-cache-sd-update.md)

### Teil VII – Erweiterungen (Peripherien & Stacks)
- [E1. CAN-Bus & CANopen-Stack](E1-can-canopen.md)
- [CANH. CAN-Kommunikation komplett: Hardware-Controller und CANopen](CANH-can-hardware-canopen.md)
- [E2. PWM, SPI, I2C, I2S (Hardware + Treiber)](E2-pwm-spi-i2c-i2s.md)
- [E3. Grafik (HDMI/DVI), Tastatur, SD-Karte, Ethernet – Stand & Wege](E3-grafik-tastatur-sd.md)
- [E4. Ethernet & TCP/IP: eine ausführliche Einführung (W5500 + Webserver)](E4-ethernet-tcpip.md)
- [E5. Socket-Programmierung und Kommunikation](E5-socket-programmierung.md)
- [WIZL. Netzwerk unter Linux: den W5500 aus der Shell steuern (netup, httpd)](WIZL-w5500-unter-linux.md)
- [E6. SSH und Sicherheit: was dazugehört und der Weg dahin](E6-ssh-sicherheit.md)
- [SSHK. Die erste SSH-Grundlage: SHA-256 und HMAC in Software (host-verifiziert)](SSHK-ssh-krypto-grundlage.md)
- [CR. Die Kryptoeinheit: SHA-256 in Hardware (für SSH)](CR-kryptoeinheit-sha256.md)
- [CRP. Die Kryptoeinheit im Detail: Algorithmus, Hardware und Programmierung](CRP-krypto-programmierung.md)

### Teil VIII – Kommentierte Quelltexte (Code-Durchgänge)
- [K1. Der RV32I-Basiskern Zeile für Zeile](K1-code-rv32i.md)
- [K2. Die SBI-Firmware im Code](K2-code-sbi.md)
- [K3. Der CANopen-Slave im Code](K3-code-canopen.md)
- [K4. Die Sv32-MMU im Code](K4-code-mmu.md)
- [K5. CLINT & PLIC im Code](K5-code-clint-plic.md)
- [K6. Der 32-Bit-SDRAM-Controller im Code](K6-code-sdram32.md)
- [K7. PWM, SPI, I2C & I2S im Code](K7-code-periph.md)
- [K8. SD-Karte & FAT-Mount im Code](K8-code-sd-fat.md)
- [K9. Ethernet & Webserver im Code (W5500)](K9-code-ethernet.md)
- [K10. MicroPython auf dem eigenen RISC-V (Code-Durchgang)](K10-code-micropython.md)
- [K11. Die UART-Schnittstelle im Code (Sender, Empfänger, RX-FIFO)](K11-code-uart.md)
- [K12. Der kooperative Mini-Kernel im Code (Multitasking)](K12-code-minikernel.md)
- [K13. Der SHA-256d-Bitcoin-Miner im Code](K13-code-bitcoin-miner.md)

### Anhänge
- [A. RISC-V-Befehlsreferenz (das Nötigste)](A-befehlsreferenz.md)
- [BR. Vollständige Befehlsliste mit Encoding und genauer Wirkung](BR-befehlsliste-vollstaendig.md)
- [B. Speicherkarte & Register](B-speicherkarte.md)
- [C. Fehlerkatalog (alle Fallen)](C-fehlerkatalog.md)
- [C2. Fehlerkatalog, erweitert: die Fallen aus der Praxis](C2-fehlerkatalog-erweitert.md)
- [D. Glossar](D-glossar.md)
- [D2. Glossar, erweitert](D2-glossar-erweitert.md)

#### Begriffe pro Band (am Bandende)
- [GL1. Begriffe in Band 1](GL1-begriffe-band1.md)
- [GL2. Begriffe in Band 2](GL2-begriffe-band2.md)
- (Band 3: siehe Glossar D / D2 oben)

### Teil IX – Aufgaben
- [U1. Aufgaben mit Lösungsbeispielen](U1-aufgaben-loesungen.md)

### Stichwortverzeichnis
- [Stichwortverzeichnis gesamt (Begriffe → Kapitel)](INDEX-stichwortverzeichnis.md)
- [IX1. Stichwortverzeichnis Band 1](IX1-stichwortverzeichnis-band1.md)
- [IX2. Stichwortverzeichnis Band 2](IX2-stichwortverzeichnis-band2.md)

---

## Das Ergebnis in einem Bild

```
     ┌──────────────────────────────────────────────────────────────┐
     │  Tang Nano 20K  (FPGA Gowin GW2AR-18C)                        │
     │                                                               │
     │   ┌───────────────── unser SoC (alles Eigenbau) ──────────┐  │
     │   │                                                        │  │
     │   │   ┌──────────┐   ┌────────┐   ┌───────┐   ┌────────┐   │  │
     │   │   │ RV32IMA  │   │ CLINT  │   │ PLIC  │   │ UART   │◄──┼──┼─► PC
     │   │   │  +Sv32   │   │ Timer  │   │ IRQ   │   │ Konsole│   │  │  (115200)
     │   │   │  CPU     │   └────────┘   └───────┘   └────────┘   │  │
     │   │   └────┬─────┘                                         │  │
     │   │        │  Bus-Fabric                                   │  │
     │   │   ┌────┴─────┐          ┌──────────────┐               │  │
     │   │   │ Boot-RAM │          │  SDRAM-Ctrl  │◄──────────────┼──┼─► 8 MB
     │   │   │ (BRAM)   │          │  (sdram32)   │               │  │  SDRAM-Die
     │   │   └──────────┘          └──────────────┘               │  │
     │   └────────────────────────────────────────────────────────┘ │
     └──────────────────────────────────────────────────────────────┘

        Software-Schichten darauf:
          U-Mode:  /init, Programme          ← Userspace
          S-Mode:  Linux-Kernel              ← Betriebssystem
          M-Mode:  eigene SBI-Firmware       ← „BIOS"
```

Alles zwischen den Kästchen – jede Logikzelle, jede Zeile Verilog, jede Zeile
Firmware – ist in diesem Projekt **selbst entworfen**. Dieses Buch erklärt es
vollständig.

---

*Stand: Kern, SDRAM und Firmware auf echter Hardware verifiziert; Linux-Kernel
gebaut und ins SDRAM geladen; Boot-Übergabe an den Kernel funktioniert. Siehe
[Kapitel 21](21-debugging-ausblick.md) für den aktuellen Stand des Linux-Boots.*
