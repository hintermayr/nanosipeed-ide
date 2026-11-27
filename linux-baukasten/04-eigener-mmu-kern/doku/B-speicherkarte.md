# Anhang B – Speicherkarte & Register

Alle Adressen und wichtigen Registerlagen des SoC an einem Ort.

## B.1 Physische Speicherkarte

| Bereich | Adresse | Zugriff | Beschreibung |
|---------|---------|---------|--------------|
| Boot-BRAM | `0x0000_0000` … | R/W/X | On-Chip-RAM, hier läuft die Firmware |
| GPIO/LEDs | `0x0200_0000` | R/W | untere 6 Bit → LEDs (aktiv-low) |
| UART senden | `0x0200_0008` | W | ein Byte senden |
| UART-Status | `0x0200_000C` | R | Bit0 = TX busy, Bit1 = RX-Byte da |
| UART empfangen | `0x0200_0014` | R | empfangenes Byte |
| CLINT | `0x0201_0000` … | R/W | Timer + Software-IRQ |
| PLIC | `0x0C00_0000` … | R/W | externe Interrupts |
| SDRAM | `0x8000_0000` … | R/W/X | 8 MB Hauptspeicher (Linux) |

## B.2 CLINT-Register (Basis 0x0201_0000)

| Offset | Register | Bedeutung |
|--------|----------|-----------|
| `+0x0000` | `msip` | Software-Interrupt (Bit0) |
| `+0x4000` | `mtimecmp` (low) | Timer-Vergleichswert, unteres Wort |
| `+0x4004` | `mtimecmp` (high) | oberes Wort (nach Reset nullen!) |
| `+0xBFF8` | `mtime` (low) | laufende Zeit, unteres Wort |
| `+0xBFFC` | `mtime` (high) | oberes Wort |

## B.3 Linux-Lade-Layout im SDRAM

| Adresse | Inhalt |
|---------|--------|
| `0x8020_0000` | Linux-Kernel-Image (`text_offset` = 2 MB!) |
| ~`0x8071_6000` | Kernel-Ende, danach freier Arbeits-RAM |
| `0x807F_0000` | Device-Tree (DTB) |
| `0x8080_0000` | Ende des 8-MB-SDRAM |

## B.4 Wichtige CSRs

**Machine-Mode:**

| CSR | Adr | Bedeutung |
|-----|-----|-----------|
| `mstatus` | 0x300 | Status (MIE, MPP …) |
| `misa` | 0x301 | ISA-Fähigkeiten (= RV32IMASU) |
| `medeleg` | 0x302 | Ausnahmen an S delegieren |
| `mideleg` | 0x303 | Interrupts an S delegieren |
| `mie` / `mip` | 0x304 / 0x344 | Interrupt-Freigabe / -Status |
| `mtvec` | 0x305 | Trap-Handler-Adresse |
| `mscratch` | 0x340 | freies Rettungsregister |
| `mepc` | 0x341 | Trap-Rücksprung-PC |
| `mcause` | 0x342 | Trap-Ursache |
| `mtval` | 0x343 | Trap-Zusatzinfo |

**Supervisor-Mode:**

| CSR | Adr | Bedeutung |
|-----|-----|-----------|
| `sstatus` | 0x100 | maskierte Sicht auf mstatus |
| `sie` / `sip` | 0x104 / 0x144 | S-Interrupt-Freigabe / -Status |
| `stvec` | 0x105 | S-Trap-Handler |
| `sscratch` | 0x140 | freies Rettungsregister (S) |
| `sepc` | 0x141 | S-Trap-Rücksprung |
| `scause` | 0x142 | S-Trap-Ursache |
| `stval` | 0x143 | S-Trap-Zusatzinfo |
| `satp` | 0x180 | MMU: Modus + Wurzel-Seitentabelle |

**Zähler (lesbar):**

| CSR | Adr | Bedeutung |
|-----|-----|-----------|
| `cycle` | 0xC00 | Taktzähler |
| `time` | 0xC01 | Zeit (für `rdtime`) |
| `instret` | 0xC02 | Befehlszähler |

## B.5 `mcause`-Codes

**Ausnahmen (oberstes Bit = 0):**

| Code | Bedeutung |
|------|-----------|
| 2 | illegaler Befehl |
| 3 | Breakpoint (EBREAK) |
| 8 / 9 / 11 | ECALL aus U / S / M |
| 12 | Instruction Page Fault (Fetch) |
| 13 | Load Page Fault |
| 15 | Store Page Fault |

**Interrupts (oberstes Bit = 1, also 0x8000_000X):**

| Code | Bedeutung |
|------|-----------|
| 1 / 5 / 9 | Supervisor Software / Timer / Extern |
| 3 / 7 / 11 | Machine Software / Timer / Extern |

## B.6 PTE-Flags (Sv32-Seitentabelleneintrag)

| Bit | Name | Bedeutung |
|-----|------|-----------|
| 0 | V | gültig |
| 1 | R | lesbar |
| 2 | W | schreibbar |
| 3 | X | ausführbar |
| 4 | U | für User-Mode |
| 6 | A | zugegriffen |
| 7 | D | verändert (dirty) |

Zeiger auf die nächste Tabelle: R=W=X=0. Blatt (Leaf): mindestens eines von R/W/X.

---

*Zurück zum [Inhaltsverzeichnis](00-index.md).*
