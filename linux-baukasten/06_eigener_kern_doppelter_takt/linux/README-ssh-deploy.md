# SSH am NanoSipeed-Board — Deploy-Anleitung

Diese Anleitung beschreibt, wie der **Eigencode-SSH-Server** (originaler C-Code,
komplette curve25519/Ed25519/ChaCha20-Poly1305-Krypto, host-verifiziert gegen
echtes OpenSSH in **beide** Richtungen) am Tang Nano 20K betrieben wird.

Der Server ist transport-agnostisch: er redet über einen **reinen Byte-Strom**
(`ssh_io` mit `recv`/`send`). Dadurch gibt es zwei Deploy-Wege zum Board:

1. **Serielle Leitung** über die **2. UART** (`uart2_mmio`, neu) — ohne Zusatz-
   hardware außer einem 3,3-V-USB-Seriell-Adapter. Empfohlen für den Einstieg.
2. **Ethernet/TCP** über das **W5500**-Modul (`eth_mac`) — wie der vorhandene
   `telnetd`/`httpd` in `nsh.c`, aber verschlüsselt.

> **Stand (host-verifiziert):** Die komplette SSH-Sitzung (KEX, Host-Signatur,
> Public-Key-Auth, Kanal, exec/shell) läuft fehlerfrei gegen echtes OpenSSH —
> siehe `test-ssh-interop.sh` (Server-Richtung, 8/8) und
> `test-ssh-client-openssh.sh` (Client-Richtung). Alles über `test-ssh-crypto.sh`
> gebündelt. Die **2. UART ist in Hardware vorhanden und sim-verifiziert**
> (`sim_uart2.sh`, 11/11) und bricht den Linux-Boot-Bitstream nicht (Fmax 62 MHz).
> Die **finale End-to-End-Prüfung am Board ist hardwaregebunden** (Board +
> 2. USB-Seriell-Adapter bzw. W5500-Modul) und steht noch aus.

---

## 1. Hardware: die 2. UART

| Signal      | FPGA-Pin | MMIO-Register        | Bedeutung                       |
|-------------|----------|----------------------|---------------------------------|
| `uart2_txd` | 71       | `0x0200_1008` (W)    | Byte senden (`wdata[7:0]`)      |
| `uart2_rxd` | 72       | `0x0200_100C` (R)    | STATUS: bit0=tx_busy, bit1=rx_has |
|             |          | `0x0200_1014` (R)    | nächstes empfangenes Byte       |

- **Baudrate:** 115200 8N1 (gleicher `UART_DIV=352` wie die Konsolen-UART).
- **Pegel:** 3,3 V LVCMOS. **Niemals** direkt an RS-232 (±12 V) — zerstört das FPGA.
- **Verdrahtung** zum USB-Seriell-Adapter (gekreuzt):
  - Board-Pin **71 (TX)** → Adapter **RXD**
  - Board-Pin **72 (RX)** ← Adapter **TXD**
  - **GND** ↔ **GND** (gemeinsame Masse zwingend)
- 69/70 bleiben die **Konsolen-UART** (Boot/Login), 73/74 sind **PS/2**.

So hat man **zwei getrennte serielle Leitungen**: eine für die normale Konsole,
eine exklusiv für SSH.

---

## 2. Bitstream bauen & flashen

```bash
cd linux-baukasten/04-eigener-mmu-kern
./build_sd_linux.sh                 # erzeugt sd_linux.fs (enthält jetzt uart2_mmio)
# ttyUSB1 (Konsole) vorher in picocom/screen SCHLIESSEN!
~/oss-cad-suite/bin/openFPGALoader -b tangnano20k sd_linux.fs
```

Konsole wie gehabt: `picocom -b 115200 /dev/ttyUSB1`. Der 2. Adapter erscheint als
weiteres `/dev/ttyUSBx` — das ist die SSH-Leitung.

---

## 3. Server-Programme (Host-Referenz, zum Nachstellen)

Diese drei Programme sind die geprüften Bausteine. Sie bauen mit jedem `cc`:

```bash
cc -O2 -o ssh_tcpd        ssh_tcpd.c          # Server über TCP-Socket
cc -O2 -o sshd_nano       sshd_nano.c         # Server über Byte-Strom (stdin/stdout ODER serielles Gerät)
cc -O2 -o ssh_nano_client ssh_nano_client.c   # Eigencode-Client
```

**Autorisierten Schlüssel erzeugen** (Ed25519):

```bash
ssh-keygen -t ed25519 -f userkey -N ""        # userkey.pub ist der autorisierte Schlüssel
```

### 3a. Server über TCP (Host-Demo / W5500-Vorbild)

```bash
./ssh_tcpd 2222 userkey.pub      # "lauscht auf 127.0.0.1:2222"
ssh -p 2222 -i userkey -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null \
    testuser@127.0.0.1 'hallo'
```

### 3b. Server über reinen Byte-Strom (das Board-Vorbild)

`sshd_nano` liest/schreibt wahlweise **stdin/stdout** (Pipe/ProxyCommand) oder ein
**serielles Gerät**. Genau diese Byte-Strom-Form entspricht dem Board über UART2:

```bash
# via ProxyCommand (Pipe) — beweist denselben Code end-to-end:
ssh -o ProxyCommand="./sshd_nano userkey.pub" -i userkey \
    -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null testuser@nano 'hallo'

# via serielles Gerät (so läuft es später am Board-Gegenstück):
./sshd_nano userkey.pub /dev/ttyUSB2
```

---

## 4. Serieller Deploy ans Board (UART2)

Auf der **Host-Seite** verbindet sich OpenSSH über den 2. USB-Seriell-Adapter.
`ssh` spricht kein Serial direkt, deshalb eine schlanke Brücke als `ProxyCommand`,
die den seriellen Port roh durchreicht:

```bash
# Port roh stellen (einmalig) und als Byte-Brücke an ssh geben:
stty -F /dev/ttyUSB2 115200 raw -echo
ssh -o ProxyCommand='sh -c "stty -F /dev/ttyUSB2 115200 raw -echo; cat /dev/ttyUSB2 & cat > /dev/ttyUSB2"' \
    -i userkey -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null testuser@nano
```

Auf der **Board-Seite** ist der Server als **`sshd`-Builtin in `nsh.c`** (dem `/init`)
umgesetzt — es gibt auf dem eigenen OS keinen `fork`/`exec`, also läuft der Server
in-process in der Shell. Er bindet `ssh_server_run()` (unveränderter, host-verifizierter
Code) über die **2. UART** an: der Byte-Kanal pollt die UART2-Register
(`0x0200_1008/100C/1014`) via `/dev/mem` (`u2_recv`/`u2_send`). Der zugelassene
Schlüssel kommt als OpenSSH-`.pub` von der microSD.

**Am Board:**

```text
# 1) Public-Key auf die Karte legen (einmalig, am Host erzeugt):
ssh-keygen -t ed25519 -f userkey
cp userkey.pub  <microSD>/authorized_key.pub     # -> am Board /mnt/authorized_key.pub

# 2) In der nsh-Shell starten:
nsh> sshd
sshd: SSH-Server laeuft auf der 2. UART (Pins 71=TX / 72=RX, 115200 8N1).
```

Danach host-seitig wie oben (Abschnitt 4, `ProxyCommand` über `/dev/ttyUSBx`) verbinden.
Die SSH-Bytes laufen über die **2. serielle Leitung**, die normale Konsole (hvc0)
bleibt frei.

Umsetzungs-Details: Host-Identität = fester Seed (stabiler Fingerprint über Reboots),
Ephemeral (X25519) aus der CLINT-`mtime` gestreut (TODO: später echter DRBG/TRNG).
Die Krypto ist freistehend; der `/init`-Build braucht jetzt `-lgcc` für die
64-bit-Arithmetik-Helfer (sha512/poly1305/curve25519) — siehe `build-kernel.sh`.

→ Code + Build sind fertig (host-verifiziert, baut für rv32ima). Die **physische
  End-to-End-Prüfung** braucht Board + 2. USB-Seriell-Adapter und steht noch aus.

---

## 5. Ethernet-Deploy (W5500, Alternative)

Mit gestecktem W5500-Modul (SPI an `eth_mac`, Pins laut `.cst`) ist der TCP-Weg
(Abschnitt 3a) das Vorbild: der Server läuft am Board über den W5500-Socket —
spiegelbildlich zu `telnetd`/`httpd` in `nsh.c`, nur mit `ssh_server_run` statt
Klartext-Shell. Netz am Board hochfahren wie gehabt: `netup 192.168.1.50`.

---

## 6. Alles host-seitig nachprüfen

```bash
cd linux
./test-ssh-crypto.sh        # bündelt alle Suiten (SHA/AEAD/X25519/DRBG/Ed25519/
                            # Transport/Handschlag/Server/Interop)
./sim_uart2.sh 2>/dev/null || (cd .. && ./sim_uart2.sh)   # 2. UART, 11/11
```

---

## Zusammenfassung

| Baustein                         | Status                                  |
|----------------------------------|-----------------------------------------|
| SSH-Krypto + Protokoll           | host-verifiziert gegen OpenSSH (beidseitig) |
| Server über TCP / Byte-Strom     | host-verifiziert (`ssh_tcpd`, `sshd_nano`) |
| 2. UART (Hardware + MMIO)        | sim-verifiziert (11/11), im Bitstream   |
| Board-Port (`sshd`-Builtin in nsh.c an UART2) | **fertig** — baut für rv32ima (`init` +30 KB), Krypto host-verifiziert |
| End-to-End am Board              | **offen — braucht Board + 2. USB-Seriell-Adapter** |
