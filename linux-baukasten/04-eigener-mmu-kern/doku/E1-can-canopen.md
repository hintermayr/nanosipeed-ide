# E1 – CAN-Bus & CANopen-Stack

Der eigene RISC-V kann nicht nur rechnen – er kann auch **feldbusfähig** werden. In
diesem Kapitel bekommt er eine **CAN-Schnittstelle** (Hardware) und einen
**CANopen-Stack** (Software), wie man sie in Industrie-, Fahrzeug- und
Automatisierungstechnik findet.

## E1.1 Was ist CAN?

**CAN** (Controller Area Network) ist ein robuster, differenzieller Zweidraht-Bus
für kurze Nachrichten. Eigenschaften:
- **nachrichtenbasiert**: jede Nachricht hat eine **ID** (11 Bit bei CAN 2.0A), die
  zugleich die Priorität bestimmt (kleinere ID = höhere Priorität).
- **bis zu 8 Datenbytes** pro Frame, mit CRC gesichert.
- **wired-AND-Bus**: ein „dominantes" Bit (0) setzt sich gegen „rezessive" (1)
  durch → zerstörungsfreie Arbitrierung.

```
   Frame:  SOF | ID (11) | RTR | IDE | r0 | DLC (4) | Daten (0..8 B) | CRC | ACK | EOF
```

## E1.2 Die CAN-Hardware (`can_mac.v`)

Das Projekt hat fertige Cores `can_tx.v` (Sender) und `can_rx.v` (Empfänger) mit
Bit-Stuffing und CRC-15. Wir kapseln sie in einem **memory-mapped Controller**
`can_mac.v`:

| Register | Zweck |
|----------|-------|
| TX_ID, TX_DLC, TX_DATA_LO/HI | Frame zusammenstellen |
| TX_START / TX_STAT | senden / busy |
| RX_STAT | Frame empfangen? CRC ok? |
| RX_ID, RX_DLC, RX_DATA_LO/HI | empfangener Frame |
| RX_ACK | Empfang quittieren |

Für einen echten Bus verbindet man `can_tx_o`/`can_rx_i` mit einem **CAN-
Transceiver** (z. B. SN65HVD230) – der macht aus dem FPGA-Logikpegel die
differenziellen Busleitungen CANH/CANL. In der Simulation koppeln wir mehrere
Knoten per **wired-AND**.

## E1.3 Was ist CANopen?

**CANopen** (CiA 301) ist ein **Anwendungsprotokoll** auf CAN. Es definiert, *wie*
Geräte sich melden, konfigurieren und Daten austauschen. Kernkonzepte:

- **Objektverzeichnis (OD):** eine Tabelle aller Parameter/Daten eines Geräts,
  adressiert über Index (16 Bit) + Subindex (8 Bit). Z. B. `0x1000` = Gerätetyp,
  `0x1017` = Heartbeat-Zeit, `0x6000` = digitaler Eingang.
- **NMT (Network Management):** Zustandsmaschine Init → Pre-Operational →
  Operational / Stopped, gesteuert vom Master.
- **SDO (Service Data Object):** gezieltes Lesen/Schreiben einzelner OD-Einträge
  (COB-ID `0x600+id` Anfrage, `0x580+id` Antwort).
- **PDO (Process Data Object):** schneller, zyklischer Prozessdatenaustausch
  (TPDO `0x180+id` sendet, RPDO `0x200+id` empfängt).
- **Heartbeat:** `0x700+id` meldet periodisch den Zustand (Lebenszeichen).

## E1.4 Die COB-ID-Übersicht

```
   0x000           NMT-Kommandos (Master -> alle)
   0x080           SYNC
   0x180 + NodeID  TPDO1 (Knoten sendet Prozessdaten)
   0x200 + NodeID  RPDO1 (Knoten empfängt Prozessdaten)
   0x580 + NodeID  SDO-Antwort (Knoten -> Master)
   0x600 + NodeID  SDO-Anfrage (Master -> Knoten)
   0x700 + NodeID  Heartbeat / Bootup
```

## E1.5 Unser CANopen-Slave (`canopen.c`)

Die Firmware implementiert einen **CANopen-Slave** (Node-ID 10):
```mermaid
stateDiagram-v2
    [*] --> Init
    Init --> PreOp: Bootup (0x70A, 0x00) senden
    PreOp --> Operational: NMT-Start (0x000, [0x01,10])
    Operational --> Stopped: NMT-Stop
    Stopped --> PreOp: NMT-PreOp
    Operational --> Operational: TPDO + Heartbeat senden
```
Ablauf im Betrieb:
1. **Bootup:** beim Start Heartbeat `0x70A` mit Datenbyte `0x00` → Zustand
   Pre-Operational.
2. **SDO-Server:** auf eine Leseanfrage `0x600+id` (z. B. Index `0x1000`) antwortet
   der Knoten mit `0x580+id` und dem Wert.
3. **NMT:** Kommando `0x000` `[0x01, 10]` → **Operational**.
4. **Operational:** der Knoten sendet zyklisch **TPDO1** (`0x18A`) und
   **Heartbeat** (`0x70A`, Zustand `0x05`).

## E1.6 Verifikation (Simulation)

`tb_canopen.v` stellt den Knoten + einen **TB-Master** an einen gemeinsamen CAN-Bus
(wired-AND). Der Master wartet auf den Bootup, schickt SDO-Read + NMT-Start und
prüft die Antworten:
```bash
./sim_can.sh      # erwartet: CANopen PASS 5/5
```
Geprüft: Bootup, SDO-Response (Command `0x43`, 4-Byte-Upload), Operational-
Heartbeat (`0x05`), TPDO1.

## E1.7 Auf echter Hardware

Für einen physischen Bus: `can_tx_o`/`can_rx_i` an einen **CAN-Transceiver**
(externes Modul), dessen CANH/CANL an den Bus, mit 120-Ω-Abschlusswiderständen an
den Enden. Dann kann der eigene RISC-V mit echten CANopen-Geräten/Mastern reden.

## E1.8 Zusammenfassung

- **CAN** ist ein robuster, prioritätsgesteuerter Nachrichtenbus; `can_mac.v`
  macht ihn memory-mapped verfügbar (externer Transceiver für den Buspegel).
- **CANopen** definiert Objektverzeichnis, NMT, SDO, PDO, Heartbeat.
- `canopen.c` ist ein funktionsfähiger **CANopen-Slave** (Bootup, SDO-Server,
  NMT, TPDO, Heartbeat).
- Verifiziert gegen einen TB-Master: **PASS 5/5**.

---

*Weiter mit [E2 – PWM, SPI, I2C, I2S](E2-pwm-spi-i2c-i2s.md).*
