# E2 – PWM, SPI, I2C, I2S (Hardware + Treiber)

Ein Prozessor wird erst durch **Peripherie** nützlich: Er muss die Außenwelt
steuern (Motoren, LEDs), mit Chips reden (Sensoren, Speicher) und Töne ausgeben.
Dieses Kapitel gibt dem eigenen RISC-V vier klassische Schnittstellen – als
memory-mapped Hardware (`periph_mac.v`) mit passenden Treibern (`periph_demo.c`).

## E2.1 PWM – analoge Wirkung aus digitalen Pins

**PWM** (Pulsweitenmodulation) schaltet einen Pin sehr schnell an/aus; das
Verhältnis (Tastgrad) bestimmt die *mittlere* Spannung – ideal für LED-Helligkeit,
Motor-Drehzahl oder Servo-Ansteuerung.

```
   Tastgrad 25%:  ▔▁▁▁▔▁▁▁▔▁▁▁   (wenig „an")
   Tastgrad 75%:  ▔▔▔▁▔▔▔▁▔▔▔▁   (viel „an")
```
Der Core `pwm.v` vergleicht einen freilaufenden Zähler mit dem **Duty-Register**:
`out = (cnt < duty)`. Treiber: einfach das Register schreiben.
```c
PWM_DUTY = 0x80;   // 128/256 = 50% Tastgrad
```

## E2.2 SPI – schnell mit Chips reden

**SPI** (Serial Peripheral Interface) ist ein schneller, synchroner Bus mit vier
Leitungen: **SCK** (Takt), **MOSI** (Master→Slave), **MISO** (Slave→Master), **CS**
(Chip-Select). Pro Transfer schiebt der Master ein Byte raus und gleichzeitig eines
rein.

```
   SCK   ▁▔▁▔▁▔▁▔▁▔▁▔▁▔▁▔
   MOSI  ⟨b7⟩⟨b6⟩ ... ⟨b0⟩
   MISO  ⟨r7⟩⟨r6⟩ ... ⟨r0⟩
```
Treiber (`spi_master.v`): Byte in TX schreiben (startet), auf !busy warten, RX
lesen.
```c
unsigned r = spi_xfer(0x3C);   // sendet 0x3C, liefert empfangenes Byte
```
🔧 **Verifikation:** Im **Loopback** (MISO ← MOSI) muss das empfangene Byte gleich
dem gesendeten sein (`rx == tx`).

## E2.3 I2C – viele Chips an zwei Leitungen

**I2C** nutzt nur **zwei** Leitungen (SDA, SCL) für viele Geräte, jedes mit einer
**7-Bit-Adresse**. Ablauf: START → Adresse+R/W → ACK → Daten+ACK → STOP. Leitungen
sind **Open-Drain** (Pullup-Widerstände nötig).

```
   START  Adr(7)+RW  ACK  Daten(8)  ACK  ...  STOP
     │                └ Slave zieht SDA low = „verstanden"
```
Treiber (`i2c_master.v`): Adresse + Daten setzen, `start_wr`/`start_rd` auslösen,
auf !busy warten, `ackerr`/`rdata` lesen.
```c
i2c_write(0x50, 0x42);           // schreibt 0x42 an Gerät 0x50
unsigned v = i2c_read(0x50);     // liest ein Byte
```
🔧 **Verifikation:** gegen ein Slave-Modell (`i2c_slave_model.v`, Adresse 0x50,
Lesebyte 0xA5) – Write-ACK ok und Read == 0xA5.

## E2.4 I2S – digitaler Ton

**I2S** (Inter-IC Sound) überträgt Audio-Samples zu einem DAC. Drei Leitungen:
**BCLK** (Bit-Takt), **LRCK** (Links/Rechts-Wahl), **SD** (serielle Daten, MSB
first).

```
   LRCK  ▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔▔│▁▁▁▁▁▁▁▁▁▁▁▁▁▁▁▁   (high=rechts, low=links)
   SD    ⟨L15⟩...⟨L0⟩      ⟨R15⟩...⟨R0⟩
```
Der neue Core `i2s_tx.v` erzeugt BCLK/LRCK selbst und serialisiert ein
Stereo-16-Bit-Sample. Treiber: das Sample-Register schreiben.
```c
I2S_SAMPLE = (0x5678 << 16) | 0x1234;   // L=0x1234, R=0x5678
```
Für echten Ton kommt ein externer **I2S-DAC** (z. B. PCM5102) an BCLK/LRCK/SD.
Einen Ton erzeugt man, indem man das Sample-Register im Takt der Abtastrate mit
den Werten einer Sinustabelle füttert (per Timer-Interrupt).

## E2.5 Alles zusammen: `periph_mac.v`

Alle vier hängen an einem Registerblock (Basis `0x0200_3000`):

| Offset | Register |
|--------|----------|
| 0x00 | PWM_DUTY |
| 0x10 / 0x14 | SPI_TX / SPI_STAT |
| 0x20/0x24/0x28/0x2C | I2C ADDR/WDATA/CTRL/STAT |
| 0x30 | I2S_SAMPLE |

🔧 **Gesamt-Verifikation:**
```bash
./sim_periph.sh      # erwartet: PASS 4/4 (Firmware) + TB-PASS 3/3
```
Geprüft: SPI-Loopback, I2C-Write/Read, und im Testbench PWM-Tastgrad + I2S-Aktivität.

## E2.6 Die „Stacks" / Treiber-Idee

Über den nackten Registern baut man bequeme **Treiber-Funktionen** (das „Stack"-
Prinzip):
- **PWM:** `pwm_set_percent(p)`, `servo_angle(deg)`.
- **SPI:** `spi_cs(n); spi_xfer(b);` → darauf z. B. ein Flash- oder Sensor-Protokoll.
- **I2C:** `i2c_reg_write(dev, reg, val)` / `i2c_reg_read(dev, reg)` → Standard für
  Sensoren (Temperatur, Beschleunigung …).
- **I2S:** eine Sample-Ausgabe-Routine (Sinus/WAV) per Timer.

Diese Treiberschichten kapseln die Hardware und machen Anwendungscode portabel –
genau wie die SBI das für Linux tut.

## E2.7 Zusammenfassung

- **PWM** (analoge Wirkung), **SPI** (schneller Chip-Bus), **I2C** (Zweidraht-Bus,
  viele Geräte), **I2S** (digitaler Ton) – alle memory-mapped in `periph_mac.v`.
- Treiber in `periph_demo.c`; Verifikation `sim_periph.sh` → **4/4 + 3/3**.
- Externe Bausteine nötig: SPI/I2C-Chips, I2C-Pullups, I2S-DAC.
- Über den Registern baut man bequeme **Treiber-/Stack-Funktionen**.

---

*Weiter mit [E3 – Grafik, Tastatur, SD-Karte, Ethernet](E3-grafik-tastatur-sd.md).*
