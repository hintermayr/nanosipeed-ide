# E6 – SSH and Security: What It Involves and What the Path There Looks Like

In the last two chapters our RISC-V learned to talk: E4 showed *how* data travels
through the network, E5 the programming model behind it (sockets). In the end there
was a small web server that you reach from the browser. An obvious wish now is:
"Can I not log in to the board via **SSH** – a real, encrypted remote console, as on
any server?"

The honest answer is: **not yet.** And this chapter explains exactly *why* that is,
*what* really belongs to a working SSH, and *which* realistic paths in this project
lead there. It is deliberately a **concept and classification chapter** – not a code
chapter. In this project (as of today) there is **no** finished SSH server and no
custom cryptography. What there is, is a solid foundation (TCP over the W5500) and a
clear picture of what is still missing on top of it.

> **Guiding thread:** SSH is not a single feature you "switch on", but a tower of
> four building blocks – transport, key exchange, encryption, authentication. We have
> the bottom block (transport). The three above it are the actual, big step. Whoever
> understands *why* they are difficult makes an honest decision instead of wishful
> thinking.

## E6.1 What Is SSH – and What Does It Distinguish Itself From?

**SSH** (Secure Shell) is a protocol for the **secure remote control** of a computer
over an insecure network. "Secure" here means three concrete things that must be kept
cleanly apart:

| Protection goal | Question it answers | Without this protection … |
|---|---|---|
| **Confidentiality** | Can an eavesdropper read along? | … everyone on the network reads the password and commands |
| **Integrity** | Was something altered in transit? | … an attacker can smuggle in/falsify commands |
| **Authenticity** | Am I really talking to the right device/user? | … someone can pose as "the server" or "the user" |

SSH runs over **TCP** and listens by convention on **port 22**. From the transport
side it is thus committed to the same model as our web server: a server listens, a
client connects (cf. [E5](E5-socket-programmierung.md), socket state machine). The
difference lies entirely **above** TCP – in what is spoken over the connection.

### Distinction: Telnet

The historical predecessor **Telnet** (port 23) also offers a remote console – but
**without any protection**. Telnet transmits everything in **plaintext**, password
included. Whoever captures on the same network sees the login data unencrypted:

```mermaid
flowchart LR
    subgraph TEL["Telnet (Port 23) – Klartext"]
        TC["Client"] -- "login: root / pass: geheim (lesbar!)" --> TS["Server"]
        EVE1(("Lauscher")) -. "liest alles mit" .-> TS
    end
    subgraph SSH["SSH (Port 22) – verschlüsselt"]
        SC["Client"] == "8f3a…c1 (unlesbarer Chiffretext)" ==> SS["Server"]
        EVE2(("Lauscher")) -. "sieht nur Rauschen" .-> SS
    end
```

Exactly because of this difference, SSH has displaced Telnet almost completely. Note
this distinction well – it becomes important in E6.5, when we evaluate the realistic
bare-metal path.

## E6.2 The Four Building Blocks of SSH

Conceptually, SSH consists of four layers that build on one another. Each solves
exactly *one* of the above protection goals (or lays the foundation for it). The
following figure shows the tower – and honestly marks what we already have in this
project and what we do not:

```mermaid
flowchart TB
    subgraph TURM["Der SSH-Turm (von unten nach oben)"]
        L5["5 · Sitzung: Shell, Kommandos, Datei-Transfer (scp/sftp)"]
        L4["4 · Authentifizierung: Passwort ODER Public-Key"]
        L3["3 · Sicherer Kanal: AES/ChaCha20 (Vertraulichkeit) + HMAC (Integrität)"]
        L2["2 · Schlüsselaustausch (KEX): Diffie-Hellman + Host-Key-Prüfung"]
        L1["1 · TCP-Transport (Port 22) — HABEN WIR (W5500, siehe E4/E5)"]
    end
    L1 --> L2 --> L3 --> L4 --> L5
    style L1 fill:#2d5a2d,color:#fff
    style L2 fill:#5a2d2d,color:#fff
    style L3 fill:#5a2d2d,color:#fff
    style L4 fill:#5a2d2d,color:#fff
    style L5 fill:#5a2d2d,color:#fff
```

- **1 · TCP transport.** A reliable byte stream between two endpoints. This is exactly
  what the W5500 delivers (TCP in hardware, E4.9), or later the Linux kernel. ✅ **The
  foundation stands** – and it is, as we will see, the only building block that we
  truly own.
- **2 · Key exchange (KEX).** Two parties that have never "seen" each other before and
  talk over an eavesdroppable network must agree on a **shared secret key** – *without*
  the eavesdropper learning it. This sounds paradoxical and is one of the most
  beautiful ideas in cryptography: the **Diffie-Hellman key exchange** (see E6.3). Here
  the **host key** of the server is also verified.
- **3 · Secure channel.** With the shared key, everything from now on is **symmetrically
  encrypted** (fast methods like **AES** or **ChaCha20**), and each message gets a
  **MAC/HMAC** (a cryptographic check value) that makes tampering detectable. This is
  the layer that establishes confidentiality *and* integrity.
- **4 · Authentication.** Only now does the **user** log in – by **password** or, more
  securely, by **public key** (the counterpart to the `id_ed25519` or `id_rsa` key pair
  on the client). The server identity was already verified in step 2 via the host key.
- **5 · Session.** Only at the very top runs what the user sees: a **shell**, individual
  commands, file transfer (`scp`/`sftp`), port forwarding. All of this flows
  multiplexed through the one encrypted channel.

📐 **Important takeaway:** Only the bottom layer corresponds to what our web server can
already do. Layers 2–4 are **pure cryptography and protocol logic** – and that is
exactly where all the effort lies.

## E6.3 The Handshake in Detail

The SSH connection setup is a multi-stage handshake that takes place after the TCP
handshake (SYN/SYN-ACK/ACK, see E4.7). The following sequence diagram shows the flow
simplified, but in the right order:

```mermaid
sequenceDiagram
    participant C as Client (PC)
    participant S as Server (unser RISC-V)
    Note over C,S: TCP steht bereits (Port 22) – Handschlag aus E4.7
    C->>S: Versionskennung "SSH-2.0-..."
    S->>C: Versionskennung "SSH-2.0-..."
    Note over C,S: 1) Algorithmen aushandeln (welches KEX, AES/ChaCha, MAC?)
    C->>S: KEXINIT (Liste unterstützter Verfahren)
    S->>C: KEXINIT (Liste unterstützter Verfahren)
    Note over C,S: 2) Diffie-Hellman: gemeinsames Geheimnis bilden
    C->>S: DH-Anteil des Clients
    S->>C: DH-Anteil des Servers + Host-Key + Signatur
    Note over C,S: Client prüft Host-Key (known_hosts!) und leitet Sitzungsschlüssel ab
    C->>S: NEWKEYS  (ab jetzt verschlüsselt)
    S->>C: NEWKEYS
    Note over C,S: 3) ===== ab hier ist der Kanal verschlüsselt + integritätsgesichert =====
    C->>S: Auth-Anfrage (Passwort oder Public-Key)
    S->>C: Auth OK
    Note over C,S: 4) Sitzung: "shell"-Kanal öffnen
    C->>S: Kommandos / Tastatureingaben (verschlüsselt)
    S->>C: Ausgabe der Shell (verschlüsselt)
```

Two details are worth a close look, because they make up the core of the security:

💡 **Diffie-Hellman – a shared secret over an open network.** Both sides each choose a
secret random number, send each other *public* parts computed from it, and combine the
received part with their *own* secret number. Through the mathematical properties of
the operation used (modular exponentiation or points on an elliptic curve), **both
obtain the same result** – an eavesdropper who sees only the public parts **practically
cannot** compute it back. This shared secret becomes the session key for layer 3.

⚠️ **The host key and "trust on first use".** The famous question `The authenticity of
host '…' can't be established. Are you sure you want to continue (yes/no)?` is exactly
this moment: the server identifies itself with its **host key**, the client remembers
it in `known_hosts`. Without this check the whole encryption would be worthless – you
could talk encrypted, but with the **wrong** counterpart (a **man-in-the-middle**).
Authenticity is not an add-on, but the prerequisite for confidentiality to be of any
use at all.

## E6.4 Why This Is Costly – Honestly Considered

It is tempting to think: "We have TCP, the rest is just a bit more code." That is not
true. Layers 2–4 are, for good reasons, the most difficult part of the whole
networking topic. Four problem areas:

| Problem area | What it is about | Why it is tricky |
|---|---|---|
| **Big-number arithmetic** | DH/RSA compute with numbers of 2048+ bits | 32-bit CPU without such registers → multiple-precision arithmetic in software, slow |
| **Secure random numbers** | Keys must be *unpredictable* | A weak "randomness" makes the strongest mathematics worthless |
| **Correct protocol logic** | Packet formats, states, error cases exactly per RFC | One error = either incompatible or insecure |
| **Attack surfaces** | Timing leaks, padding errors, buffer overflows | Cryptography can be *mathematically* correct and *in implementation* still crackable |

💡 **Randomness is its own problem on bare hardware.** A PC has noise sources and an
entropy pool in the kernel for this. Our bare-metal RISC-V has *no* good randomness at
power-on – and predictable keys are **not** keys. This one ingredient alone would be its
own small sub-project (a real noise generator in the FPGA logic, collecting timing
jitter, or similar).

⚠️ **Do-it-yourself cryptography is tricky.** There is an iron rule of thumb in the
security world: **"Don't roll your own crypto."** Not because the mathematics is secret
– the algorithms are public – but because the **implementation** has countless subtle
traps (side channels such as measurable runtime differences, mishandled padding, reused
random values). Mature libraries have been examined over years by many eyes. For a
**learning project** it is entirely legitimate and very instructive to rebuild parts
yourself – but one must say honestly: the result is meant for **learning**, **not** for
securing anything real.

This honesty is the same as in [Chapter 21](21-debugging-ausblick.md): limits are
named, not concealed.

## E6.5 Realistic Paths in This Project

There are two fundamentally different directions for getting SSH (or at least a remote
console) onto this board. Both are honestly evaluated here – with their prerequisites
and their catches.

```mermaid
flowchart TB
    START["Wunsch: Fernkonsole auf dem eigenen RISC-V"] --> Q{"Läuft schon<br/>Linux auf dem Board?"}
    Q -->|"ja (siehe Teil IV)"| WEGA["Weg A: fertigen SSH-Server<br/>unter Linux nutzen (Dropbear)"]
    Q -->|"nein, bare-metal"| WEGB["Weg B: eigener kleiner Dienst<br/>auf dem W5500-TCP"]
    WEGA --> A1["braucht: Netzwerk-Treiber im Kernel (W5500, S7)"]
    WEGA --> A2["braucht: genug RAM + Rechenleistung"]
    WEGB --> B1["realistisch zuerst: Telnet-artig, unverschlüsselt"]
    WEGB --> B2["echtes SSH bare-metal = sehr großes Krypto-Projekt"]
```

### Path A – Under Linux: Use a Lean SSH Server

As soon as our own RISC-V **boots Linux** (that is the goal of Part IV; the current
status is the "last mile", see [Chapter 21](21-debugging-ausblick.md)), the situation
changes fundamentally: then you do **not have to write** SSH yourself. Under Linux there
are proven, lean servers – above all **Dropbear**, which is made exactly for small
embedded systems and is a fraction of the size of OpenSSH. It brings its own compact
crypto routines and uses the standard socket API (`socket/bind/listen/accept`, see
[E5](E5-socket-programmierung.md)).

This shifts the problem from "build cryptography yourself" to **two other
prerequisites**:

- 🔧 **A network driver in the kernel.** Dropbear talks over the BSD socket API; the
  kernel in turn needs a real **driver for our hardware** underneath. Our bare-metal code
  addresses the W5500 directly over SPI (`eth_mac.v` + `web_demo.c`, E4.10/E4.11) – in the
  Linux case a **W5500 kernel driver** would instead have to serve the device (outlined
  as a topic in Chapter S7). Linux actually brings a driver for the WIZnet family; but it
  would have to be correctly bound to our SPI controller in the device tree, and our SPI
  master would have to match it.
- ⚠️ **Enough RAM and computing power.** Here it gets marginal. The board runs at a few
  tens of MHz (the core manages, according to Chapter 21, ~38 MHz), and the free RAM is
  extremely scarce at **a few MB** (Chapter 21.6 names ~2.9 MB free). An SSH handshake with
  Diffie-Hellman and a key generation is a **noticeable computing load** for such a CPU –
  the connection setup would take seconds rather than milliseconds, and whether Dropbear
  plus shell plus kernel fit into memory together is an open question. It would be a
  success "at the limit", not comfortable convenience.

💡 **Classification of path A:** Technically this is the **cleanest** path to *real* SSH
– and it avoids do-it-yourself crypto entirely. But it depends completely on Part IV:
**no booting Linux, no Dropbear.** So it is not a short-term step, but the natural
continuation *after* the "last mile" from Chapter 21 has been achieved.

### Path B – Bare-metal: a Tiny, Restricted Service

If you want a remote control **without Linux**, you build your own small service
directly on the W5500 TCP – the way `web_demo.c` is a small web server of its own. Here
you have to clearly distinguish two expansion stages:

1. **Telnet-like / unencrypted (realistic, obvious).** A tiny service that listens on a
   TCP port, interprets received bytes as commands, and sends back responses, is **quite
   doable** with the existing tools – it is basically `web_demo.c` with a different
   "protocol" on top (only TCP, see [E5](E5-socket-programmierung.md)). With that you
   would have a real **remote console** into the board. But: it would be **unencrypted**,
   exactly like Telnet from E6.1 – everything would go over the wire in plaintext.

2. **Real SSH bare-metal (very large, its own project).** To implement SSH yourself
   without an operating system would mean building the complete layers 2–4 from E6.2 **by
   hand**: big-number arithmetic, Diffie-Hellman, AES/ChaCha20, HMAC, the protocol state
   machine, and a randomness source (E6.4). This is **not a chapter sidebar**, but a **very
   large, standalone crypto project** – more demanding than the entire networking part so
   far combined. Fascinating as a learning undertaking, unrealistic as "quickly built in".

📐 **Classification of path B:** The obvious, honest bare-metal stage is **not** SSH, but
an **unencrypted** console – and for security reasons that belongs only in the lab network
(next section). Real bare-metal SSH remains a large, separate challenge.

## E6.6 Security: Unencrypted Only in the Lab Network

Both "quick" variants – the learning web server from E4 and a Telnet-like service from
path B – have the same important limitation, and it was already stated in E4.13:

⚠️ **Unencrypted services belong exclusively in the isolated lab network – never on the
open internet.** Whoever makes a plaintext service (web server without TLS, Telnet-like
console) reachable to the outside through a router exposes, in case of doubt, control and
data: everyone along the way can read along and – worse – with a console even **smuggle in
commands**. Rules of thumb:

- Board and control PC in the **same, sealed-off LAN**; no port forwarding to the
  outside.
- No input validation and no encryption → **trust the network, not the service**. The
  security comes from the **isolation**, not from the program.
- As soon as real protection is needed (access over an untrusted network), there is no
  way around real cryptography – that is, around path A (Dropbear under Linux).

This is the same stance as in the whole project: better a small, honestly bounded service
in the lab than the *illusion* of security.

## E6.7 Classification: Where Do We Stand, What Is Missing?

Let us once more summarize the SSH tower from E6.2 against the actual project status –
honestly, building block by building block:

| Building block | What it accomplishes | Status in the project |
|---|---|---|
| **1 · TCP transport** | reliable byte stream, port 22 | ✅ **present** (W5500, E4/E5; verified in simulation) |
| **2 · Key exchange** | DH + host key | ❌ not present (no DH, no randomness source) |
| **3 · Secure channel** | AES/ChaCha + HMAC | ❌ not present (no custom crypto) |
| **4 · Authentication** | password/public key | ❌ not present |
| **5 · Session** | shell over the channel | 🔧 requires 1–4 *and* an OS |

💡 **The core message of this chapter in one sentence:** *The transport stands – the
crypto and protocol layer is the open, big step.* There is no SSH code in this project;
there is a foundation and two clearly named paths upward.

And this is not a shortcoming but part of the method: just as Chapter 21 clearly outlines
the "last mile" to the Linux prompt instead of glossing over it, this chapter honestly
names what really lies between "TCP works" and "I log in via SSH". Whoever has understood
the four building blocks now knows, with **every** SSH login on **every** server, what
actually happens in the fractions of a second of the connection setup – and that is the
real gain.

## E6.8 Summary

- **SSH** is secure remote control running over TCP (port 22); it guarantees
  **confidentiality, integrity, and authenticity**. The unprotected predecessor
  **Telnet** transmits everything in plaintext.
- SSH is a **tower of four building blocks**: TCP transport → Diffie-Hellman key exchange
  (+ host key) → symmetric channel (AES/ChaCha20 + HMAC) → authentication, then only the
  session (shell).
- Only the **bottom** building block (TCP) is present in this project – over the **W5500**
  (see [E4](E4-ethernet-tcpip.md)/[E5](E5-socket-programmierung.md)). The layers above it
  are **pure cryptography** and so far **not** implemented.
- SSH is **costly** because of big-number arithmetic, secure random numbers, exact
  protocol logic, and many attack surfaces – do-it-yourself crypto is tricky ("don't roll
  your own crypto").
- **Path A** (under Linux, Part IV): use a lean server like **Dropbear** – needs a W5500
  kernel driver (Chapter S7) and is marginal at ~38 MHz / a few MB of RAM, but the cleanest
  path to *real* SSH.
- **Path B** (bare-metal): realistically at first only an **unencrypted**, Telnet-like
  service on the W5500 TCP; real bare-metal SSH would be a very large crypto project of its
  own.
- ⚠️ Unencrypted services belong **only in the isolated lab network** (cf. E4.13).
- **Conclusion:** The transport stands; the crypto/protocol layer is the open, big step.

---

*Cross-references: [E4 – Ethernet & TCP/IP](E4-ethernet-tcpip.md) (the foundation under
port 22) · [E5 – Socket programming](E5-socket-programmierung.md) (the server/client
model that SSH also uses) · [Chapter 21 – Debugging, limits, and outlook](21-debugging-ausblick.md)
(the honest project status and the 8 MB RAM limit on which path A depends).*
