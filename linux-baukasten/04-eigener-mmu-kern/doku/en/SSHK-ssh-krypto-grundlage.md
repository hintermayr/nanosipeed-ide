# SSHK – The First SSH Foundation: SHA-256 and HMAC in Software

[Chapter E6](#chap-E6-ssh-sicherheit) gave an honest account of everything a real
SSH access needs – and of the fact that this is a large project. This chapter takes
the **first concrete, verified step** into it: the cryptographic primitives that
*every* SSH session needs, built as small, testable C building blocks. The approach
matters: we are not blindly building half an SSH server, but **first the foundation
that can be proven immediately against official test vectors** – and only later, once
the network runs on the board, the protocol on top of it.

## SSHK.1 Why start with SHA-256 and HMAC?

An SSH transport (RFC 4253) consists roughly of three crypto layers:

```mermaid
flowchart TD
  A["Key exchange (e.g. Curve25519 / Diffie-Hellman)"] --> B["derived session keys"]
  B --> C["Cipher (AES-CTR / ChaCha20): confidentiality"]
  B --> D["MAC (HMAC-SHA256): integrity of each packet"]
  A -.->|uses| H["Hash SHA-256"]
  D -.->|uses| H
```

**SHA-256** runs through all three: the key exchange uses it to hash the exchange
protocol into the session key, and packet integrity is secured by **HMAC-SHA256**.
Without a *correct* SHA-256 every further step is worthless – so it is the right
starting point. It has two more advantages: it is **testable without a network**
(pure computation, input → hash, against known target values), and the board already
has it **in hardware** (Bitcoin miner / [Chapter CR](#chap-CR-kryptoeinheit-sha256)).
Our software version is the portable reference path that the SSH code uses later and
can swap for the hardware core when needed.

## SSHK.2 SHA-256 in 90 lines

The file [`sha256.c`](../linux/sha256.c) is freestanding (no libc) and thus usable
both under Linux (in `nsh`) and bare-metal. The heart of it is the compression
function per FIPS 180-4: from a 64-byte block, 64 *message schedule* words
`w[0..63]` are computed and mixed over 64 rounds with eight working variables `a..h`
and the constants `K[]`.

```c
for(i=0;i<64;i++){
    u32 S1 = ror(e,6) ^ ror(e,11) ^ ror(e,25);
    u32 ch = (e&f) ^ ((~e)&g);
    u32 t1 = h + S1 + ch + K[i] + w[i];
    u32 S0 = ror(a,2) ^ ror(a,13) ^ ror(a,22);
    u32 maj= (a&b) ^ (a&cc) ^ (b&cc);
    u32 t2 = S0 + maj;
    h=g; g=f; f=e; e=d+t1; d=cc; cc=b; b=a; a=t1+t2;
}
```

Around it lies the usual streaming interface `sha256_init / _update / _final`:
`update` collects bytes block by block, `final` appends the `0x80` padding and the
64-bit length field and flushes the last block through. The multi-part design is no
luxury – SSH hashes chunks of data that arrive one after another, not a finished
buffer.

## SSHK.3 HMAC: a hash becomes a key-bound check value

A bare hash secures *integrity* but not *authenticity* – anyone can recompute a hash.
HMAC (RFC 2104) binds the hash to a secret key by hashing twice, combing it with the
key (`ipad`/`opad`):

```c
HMAC(K,m) = SHA256( (K⊕opad) ∥ SHA256( (K⊕ipad) ∥ m ) )
```

If the key is longer than the block length (64 bytes), it is hashed first. In C this
is barely 15 lines – but it is exactly what SSH later uses to check every received
packet for integrity.

## SSHK.4 The proof: test vectors instead of trust

Crypto that has not been checked against official vectors is mere decoration. So
alongside the module there is a host self-test [`sha256_test.c`](../linux/sha256_test.c)
that checks against the standard vectors – SHA-256 from FIPS 180-4, HMAC from RFC 4231:

```
$ cc -O2 -o sha256_test sha256_test.c && ./sha256_test
  [OK] SHA256("")
  [OK] SHA256("abc")
  [OK] SHA256(56-Byte-Meldung)
  [OK] HMAC Testfall 1
  [OK] HMAC Testfall 2
ALLE 5/5 Tests bestanden
```

For example, `SHA256("abc")` must produce exactly
`ba7816bf…f20015ad`, and `HMAC(key=0x0b×20, "Hi There")` exactly
`b0344c61…2e32cff7`. If a single bit is wrong, the test fails. With that the
foundation is **proven correct** – independent of the board, independent of the
network. The same source also builds as an `rv32ima` freestanding object (≈ 800 bytes),
so it later runs unchanged on our own core.

## SSHK.5 The record cipher: ChaCha20-Poly1305 (AEAD)

SHA-256 and HMAC secure *integrity*; actual *confidentiality* needs a cipher. Modern
SSH servers (OpenSSH) prefer `chacha20-poly1305@openssh.com`, and the underlying
building block is RFC 8439: **ChaCha20** as a stream cipher plus **Poly1305** as a
one-time authenticator, combined into an **AEAD** (Authenticated Encryption with
Associated Data). Exactly this combination is now built and verified as a freestanding
C building block [`chacha20poly1305.c`](../linux/chacha20poly1305.c).

**Why ChaCha20 and not AES?** An AES core is available in hardware
([AESU](#chap-AESU-aes-einheit)), but ChaCha20 is pure **ARX arithmetic** – only
addition, rotation and XOR on 32-bit words. That runs without tables, without special
instructions and **with low side-channel exposure** directly on the RV32 core. The
state is a 4×4 matrix of a constant ("expand 32-byte k"), 256-bit key, block counter
and 96-bit nonce; 20 rounds of `quarter_round` produce 64 bytes of key stream per call,
which is XORed with the plaintext.

```c
#define QR(a,b,c,d) \
  a+=b; d^=a; d=rotl(d,16); c+=d; b^=c; b=rotl(b,12); \
  a+=b; d^=a; d=rotl(d, 8); c+=d; b^=c; b=rotl(b, 7);
```

**Poly1305** is the authenticator: a polynomial evaluation modulo the prime field
2¹³⁰−5. Because 130-bit numbers are otherwise not representable on a 32-bit core, the
implementation uses the proven **5×26-bit limb representation** (donna32 style); the
multiplication `h·r mod p` requires 64-bit products (i.e. `__muldi3` from libgcc). The
one-time key comes from ChaCha20 block 0 with counter 0; the payload stream is
encrypted starting from counter 1. The **AEAD tag** covers `AAD ∥ pad ∥ Ciphertext ∥
pad ∥ len(AAD) ∥ len(CT)` – so the unencrypted associated data is secured as well.

The proof runs as with SHA-256 against **official vectors** – RFC 8439 §2.5.2
(Poly1305) and §2.8.2 (the complete AEAD example message "Ladies and Gentlemen…").
The host self-test [`chacha20poly1305_test.c`](../linux/chacha20poly1305_test.c)
checks five things: the Poly1305 tag, ciphertext and tag of the AEAD encryption,
lossless decryption with a valid tag and – especially important – that a single
flipped ciphertext byte **rejects** the check (constant-time comparison):

```
$ cc -O2 -o ccp chacha20poly1305_test.c && ./ccp
  [OK]     Poly1305 (RFC 8439 2.5.2)
  [OK]     AEAD verschluesseln: Ciphertext (2.8.2)
  [OK]     AEAD verschluesseln: Tag (2.8.2)
  [OK]     AEAD entschluesseln akzeptiert gueltigen Tag
  [OK]     AEAD entschluesseln weist manipulierten Ciphertext ab
ALLE 5/5 Tests bestanden
```

Both crypto building blocks run bundled via the script
[`test-ssh-crypto.sh`](../linux/test-ssh-crypto.sh), which at the end reports
"SSH-KRYPTO: alle Selbsttests bestanden." With that, **two** of the three SSH crypto
layers are now available with proof: integrity (HMAC) *and* confidentiality
(ChaCha20-Poly1305). All that is still missing is the key exchange (Curve25519) to
feed them securely with fresh session keys.

## SSHK.6 The key exchange: X25519 (Curve25519)

Cipher and MAC need a **shared secret session key** – but over a wiretapped line. A
**Diffie-Hellman key exchange** solves this: both sides roll a private scalar, send
each other the public point computed from it, and from *own private × foreign public*
the same value falls out on both sides – which an eavesdropper cannot compute from the
two public points. Modern SSH uses **X25519** (RFC 7748) for this, the scalar
multiplication on the Montgomery curve *Curve25519* over the prime field GF(2²⁵⁵−19).
This is now built as [`curve25519.c`](../linux/curve25519.c) and proven against the RFC
vectors.

**The mathematics in one sentence:** a point is given by its *u* coordinate; the scalar
multiplication `k·P` is computed via the **Montgomery ladder** – one combined
doubling/addition step per scalar bit, whose branches are swapped by a **constant-time
swap** (`fe_cswap`) so that the secret bit leaves no timing side-channel. The actual
work lies in the field arithmetic modulo 2²⁵⁵−19.

**The deliberate design decision:** field elements here are simply **8×32-bit numbers**
(256 bits, little-endian), and the reduction modulo p uses the pretty identity
**2²⁵⁶ ≡ 38 (mod p)**: after a schoolbook multiplication to 512 bits, the upper half is
simply multiplied by 38 and added to the lower half (`cc_reduce_carry`), analogous to
2²⁵⁵ ≡ 19 in the final normalization (`fe_freeze`). This is slower than the usual
10-limb radix-2²⁵·⁵ representation, but much easier to follow – and fast enough for
*one* key exchange per session. The 64-bit products run on the RV32 core via the same
libgcc routine (`__muldi3`) as already with Poly1305. The inverse (for the division
`x2/z2` at the end) comes from Fermat's little theorem as `z^(p−2)` via a fixed addition
chain (254 squarings + 11 multiplications).

The proof runs directly against **RFC 7748**: the two individual vectors from §5.2
*and* the complete Diffie-Hellman from §6.1 – that is, Alice's and Bob's public keys
from the base point *u=9* and the shared secret identical on both sides. The host
self-test [`curve25519_test.c`](../linux/curve25519_test.c):

```
$ cc -O2 -o x25519 curve25519_test.c && ./x25519
  [OK]     5.2 Vektor 1
  [OK]     5.2 Vektor 2
  [OK]     6.1 oeffentl. Schluessel A
  [OK]     6.1 oeffentl. Schluessel B
  [OK]     6.1 gemeinsames Geheimnis A==B
  [OK]     6.1 gemeinsames Geheimnis == Soll
ALLE 6/6 Tests bestanden
```

As a freestanding rv32ima object this is only **≈ 2.9 KB** of code, completely without
`.data`/`.bss` (all intermediate values on the stack). With that, **all three**
cryptographic core primitives of SSH are now available with proof: key exchange
(X25519), confidentiality (ChaCha20-Poly1305) and integrity (HMAC-SHA256). What is
still missing is no longer a crypto building block, but the **protocol** that wires
them together – and a source of real random numbers for the private scalars.

## SSHK.7 Random numbers: the generator (HMAC-DRBG) and entropy

The private X25519 scalar, the SSH cookies, the nonces – all of this must be
**unpredictable**. An attacker who can guess the randomness breaks the whole session,
no matter how good the mathematics. Randomness has **two ingredients** that must be
cleanly separated:

1. **Entropy** – real, physical unpredictability. Software *cannot* produce this; it
   must come from the hardware (clock jitter, ring oscillator, noise). This is the
   still-open hardware part.
2. **The generator (DRBG)** – a cryptographic function that turns a *one-time* entropy
   seed (the "seed") into a practically unlimited stream of unpredictable bytes. This is
   pure, verifiable software – and built from now on.

Built is **HMAC-DRBG** per NIST SP 800-90A with SHA-256
([`hmac_drbg.c`](../linux/hmac_drbg.c)). The state is two 32-byte registers `K`
(the HMAC key) and `V` (the "running value"). Each output is produced as
`V = HMAC(K, V)`, and the `update` function re-mixes key and value at each step –
optionally with fresh input material. Three operations:

- **instantiate**(entropy ∥ nonce ∥ personalization) – sets `K=0…0`, `V=1…1` and mixes
  in the seed.
- **generate**(n) – delivers *n* bytes (block by block, 32 each), then an `update` so
  that a later attacker **cannot work backwards** from known outputs to earlier ones
  (forward secrecy).
- **reseed**(new_entropy) – mixes in fresh entropy without re-setting up the generator.

The decisive thing is again the **proof against an authoritative vector**: OpenSSL's
`HMAC-DRBG-KDF` test value for SHA-256 (derived from RFC-6979 intermediate values,
cross-checked by OpenSSL's test suite). If our own code reproduces this value bit-exact,
then instantiation, `update` and `generate` are correct. The further cases (multi-block,
personalization + additional input, reseed) come from a spec-faithful reference that
previously produced exactly the same authoritative vector:

```
$ cc -O2 -o drbg hmac_drbg_test.c && ./drbg
  [OK]     OpenSSL/RFC-6979-Vektor (SHA-256, 1 Block)
  [OK]     Mehrblock 128 Byte (1. generate)
  [OK]     Mehrblock 128 Byte (2. generate, Zustand fortgefuehrt)
  [OK]     Personalization + AdditionalInput (1. generate)
  [OK]     Personalization + AdditionalInput (2. generate)
  [OK]     Reseed + generate 64 Byte
ALLE 6/6 Tests bestanden
```

Freestanding this is only ≈ 2.5 KB on **pure RV32I** – entirely without libgcc,
because SHA-256/HMAC only need addition, XOR and shifting. What remains is the
**entropy source**: on the board the seed is obtained from physical jitter
(e.g. a free-running ring oscillator, sampled against the stable 27 MHz crystal,
von-Neumann de-biased). This hardware building block – unlike the primitives above –
**cannot be checked in the simulator against a target value** (true randomness has no
target value); it can only be evaluated statistically on real silicon and is therefore
the next, still-open step.

## SSHK.8 Signatures: Ed25519 (host and user keys)

Key exchange, cipher, MAC and randomness secure the *line* – but how does the client
know that it is talking to the **right** server and not to an attacker in the middle?
For this the server has a **host key** with which it *signs* the handshake; the client
checks the signature against the known public host key (this is the famous line "The
authenticity of host … can't be established" on first connecting). Modern OpenSSH uses
**Ed25519** (RFC 8032) for this – and exactly that is now built as
[`ed25519.c`](../linux/ed25519.c).

Ed25519 is a **signature scheme** on the same curve as X25519, only in the *twisted
Edwards form*. It therefore reuses our complete GF(2²⁵⁵−19) field arithmetic from
[SSHK.6](#chap-SSHK-ssh-krypto-grundlage) and additionally needs only two building
blocks: **SHA-512** (the big sister of SHA-256, with 64-bit words and 80 rounds) and
the **point arithmetic** of the Edwards group. The points lie in *extended coordinates*
(X,Y,Z,T); the addition formula is **complete** (with Ed25519, a=−1 is a square and d a
non-square, so there are no special cases) – a single formula computes doubling *and*
addition.

Three operations form the scheme:

- **Key**: from the 32-byte seed, a scalar `a` is derived via SHA-512; the public key is
  the curve point `A = a·B` (B = fixed base point), compressed to 32 bytes (y coordinate
  + sign bit of x).
- **Signing**: `r = H(prefix ∥ m) mod L`, `R = r·B`, then
  `S = (r + H(R ∥ A ∥ m)·a) mod L`. Signature = `(R, S)`, 64 bytes. `L` is the group
  order; the computation modulo `L` is done by a small bignum division.
- **Verifying**: accept exactly when `S·B = R + H(R ∥ A ∥ m)·A`. For this the compressed
  points `A` and `R` must be *decompressed* – including a square root in the field
  (computing `x` back from `y`).

The proof against **RFC 8032** is strict: for three vectors (cases 2 and 3 are the
original RFC keys), the public key is reconstructed, the signature reproduced
**bit-exact**, the valid signature accepted and one falsified by a single bit rejected –
plus SHA-512 against the FIPS vector:

```
$ cc -O2 -o ed25519 ed25519_test.c && ./ed25519
  [OK]     SHA512("abc")
  [OK]     Fall 1: oeffentlicher Schluessel
  [OK]     Fall 1: Signatur == Soll
  [OK]     Fall 1: Verifikation akzeptiert
  [OK]     Fall 1: verfaelschte Signatur abgewiesen
  …
ALLE 13/13 Tests bestanden
```

Freestanding this is ≈ 11.6 KB on rv32ima (the 64-bit multiplications of the field and
scalar arithmetic run via the same libgcc routine as with X25519/Poly1305). With that
the **authentication side** of SSH is covered: host-key signature and public-key user
login (`ssh-ed25519`) are cryptographically available.

## SSHK.9 The transport layer: packets, key exchange, session keys

Now the individual parts are wired into the **SSH transport layer** (RFC 4253 + RFC
8731) – the layer that turns the primitives into a real, encrypted session. This is
[`ssh_proto.c`](../linux/ssh_proto.c) and consists of four parts:

**1. The wire types.** SSH encodes everything in a few basic forms: `uint32`
(4 bytes big-endian), `string` (4-byte length + bytes) and `mpint` (a large number,
leading zeros stripped, a `0x00` prepended if the top bit is set – otherwise the
positive number would look negative). Everything else builds on this.

**2. The packet cipher `chacha20-poly1305@openssh.com`.** It has one peculiarity:
the **packet length is encrypted separately** (with a dedicated ChaCha20 key `K_len`),
so that an attacker cannot even read the lengths of the packets before the MAC is
checked. The payload is encrypted by the main key `K_main`, and the Poly1305 tag (key
from ChaCha20 block 0) covers *both* encrypted parts. The sequence number of the packet
serves as the nonce – so every packet is encrypted differently, even with identical
content, and reordering/replay is exposed. (Technically this is the classic ChaCha20
variant with a 64-bit nonce; our RFC-8439 routine produces it with the nonce
`0…0 ∥ sequence number`.)

**3. The key exchange `curve25519-sha256`.** Client and server exchange their X25519
points `Q_C`, `Q_S` and compute the shared secret `K`. The **exchange hash**
`H = SHA256(V_C ∥ V_S ∥ I_C ∥ I_S ∥ K_S ∥ Q_C ∥ Q_S ∥ K)` binds *the entire handshake* –
version identifiers, algorithm lists, host key, both points and the secret – into a
single checksum. The server signs this with its Ed25519 host key; if the signature is
correct, the client knows that no one sat in between.

**4. The key derivation (KDF, RFC 4253 §7.2).** From `K` and `H`, six independent values
are derived by repeated hashing: two IVs, two encryption keys and two MAC keys (letters
`A`–`F`), each direction its own. `H` of the first round is simultaneously the lasting
**session ID**.

The proof runs threefold: the packet cipher, the exchange hash and the KDF are checked
against a spec-faithful reference (bit-exact), and beyond that a **complete handshake
runs in a single program** – client and server generate ephemeral X25519 keys, agree on
`K`, both form the same `H`, the server signs it with Ed25519, the client verifies, both
derive the same session key, and finally one side seals a packet that the other opens
flawlessly:

```
$ cc -O2 -o sshproto ssh_proto_test.c && ./sshproto
  [OK]     chacha20-poly1305@openssh.com Versiegeln == Referenz
  [OK]     openssh-Chiffre Round-Trip (open == Klartext)
  [OK]     openssh-Chiffre weist manipuliertes Paket ab
  [OK]     curve25519-sha256 Exchange-Hash == Referenz
  [OK]     RFC-4253-KDF (A/C/E, 64 Byte) == Referenz
  [OK]     Handshake: gemeinsames X25519-Geheimnis identisch
  [OK]     Handshake: Exchange-Hash beidseitig identisch
  [OK]     Handshake: Client verifiziert Server-Signatur ueber H
  [OK]     Handshake: abgeleiteter Sitzungsschluessel beidseitig gleich
  [OK]     Handshake: Paket-Round-Trip ueber abgeleiteten Schluessel
ALLE 10/10 Tests bestanden
```

With that the **cryptographic transport layer is complete and proven in itself**.
The actual message exchange (`SSH_MSG_KEXINIT`, `NEWKEYS`, `SERVICE_REQUEST`,
auth and channel messages), the user authentication and attaching a shell follow in the
next sections – up to **proven interoperability with real OpenSSH** (SSHK.13). What
remains after that for the board login is no longer crypto, but solely the **wiring to
the outside world** (UART/W5500).

## SSHK.10 The entropy source: a hardware TRNG (and an honest finding)

The HMAC-DRBG from [SSHK.7](#chap-SSHK-ssh-krypto-grundlage) turns a seed into a
stream – but the **seed itself** must be truly random. And here one hits a hard limit:
the entire chip is clocked by *one* 27 MHz crystal, and all rPLL clocks are
phase-locked to it. Between two derived clocks there is therefore **no** entropy – their
difference is deterministic. The only true on-chip source is a **free-running ring
oscillator**: an odd inverter chain that oscillates as a closed loop, with a frequency
that drifts with temperature and noise. Its *jitter* against the system clock is
physically unpredictable.

The design [`trng.v`](../trng.v) implements this classically: several ring oscillators
are sampled with the system clock and XORed (raw random bit), a **von-Neumann
de-biaser** removes the bias (from the pairs `01→0`, `10→1`, while `00` and `11` are
discarded – so slightly unfair bits become fair ones), and 32 de-biased bits each form
one entropy word. This word feeds the HMAC-DRBG as a seed, which takes over the
cryptographic smearing.

**The honest finding.** This building block – unlike all the previous ones – *cannot* be
cleanly finished and accepted, for two reasons:

1. **The oscillator does not survive open synthesis.** A ring oscillator is a
   *combinational loop*. `yosys synth_gowin` reports "Couldn't topologically sort
   cells", cuts the loop open and optimizes away all the downstream logic – all that
   remains are I/O buffers. A `(* keep *)` on the wire is not enough; for real silicon
   the ring would have to be instantiated from **hard LUT1 primitives**, and
   nextpnr-himbaechel would have to route the loop at all. That is vendor-flow work that
   can only be completed on the board.
2. **Entropy has no target value.** Even if the oscillator oscillates: *whether* its
   jitter is usable as randomness can only be measured **statistically** on real silicon
   (bias, autocorrelation, min-entropy), not checked in the simulator against an expected
   value.

What is therefore *verified*: the entire **surrounding structure** – de-biaser and
collection FSM. With an LFSR substitute (`` `define SIM ``) instead of the oscillator,
[`sim_trng.sh`](../sim_trng.sh) runs green (8/8: words are completed, differ from each
other, the `take` fetch works), and `synth_gowin` builds real logic from it
(≈ 83 flip-flops). So the logic around the entropy is proven; the jitter physics and the
entropy quality remain the only points reserved for the board. That is the honest limit
of the simulator path – and exactly why it is clearly named here, rather than glossed
over.

## SSHK.11 The message layer: a complete handshake

The transport *crypto* from [SSHK.9](#chap-SSHK-ssh-krypto-grundlage) is now assembled
into real **SSH messages** – the protocol flow that OpenSSH speaks too. This is
[`ssh_msg.c`](../linux/ssh_msg.c) and consists of the **packet layer** (framed
send/receive with sequence numbers over the openssh cipher) and the **KEX messages**:

- `SSH_MSG_KEXINIT` (20): both sides send their supported algorithms as *name-lists*
  (here: `curve25519-sha256`, `ssh-ed25519`, `chacha20-poly1305@openssh.com`). The
  complete KEXINIT payloads go as `I_C`/`I_S` into the exchange hash – so the algorithm
  negotiation is also signature-protected.
- `SSH_MSG_KEX_ECDH_INIT` (30): the client sends its X25519 point `Q_C`.
- `SSH_MSG_KEX_ECDH_REPLY` (31): the server responds with the host-key blob
  (`string("ssh-ed25519") ∥ string(pub)`), its point `Q_S` and the Ed25519 signature
  over the exchange hash `H`.

The proof is a **complete handshake in a single program** – client and server exchange
real byte messages (just without sockets): the client builds KEXINIT and KEX_ECDH_INIT,
the server parses `Q_C`, forms `K`, `H` and the signature and builds KEX_ECDH_REPLY; the
client parses host key, `Q_S` and signature *from the byte buffers*, computes the same
`K` and `H`, **verifies the host-key signature**, and after that both derive the same
directional keys and send each other **encrypted packets**:

```
$ cc -O2 -o sshmsg ssh_msg_test.c && ./sshmsg
  [OK]     KEXINIT gebaut (Client+Server)
  [OK]     Server parst KEX_ECDH_INIT (Q_C korrekt)
  [OK]     Client parst KEX_ECDH_REPLY (Hostkey/Q_S/Signatur)
  [OK]     Client: K stimmt beidseitig
  [OK]     Client: Exchange-Hash stimmt beidseitig
  [OK]     Client verifiziert Hostschluessel-Signatur ueber H
  [OK]     Sitzungsschluessel c->s beidseitig gleich
  [OK]     Sitzungsschluessel s->c beidseitig gleich
  [OK]     verschluesseltes Paket Client->Server
  [OK]     verschluesseltes Paket Server->Client
  [OK]     manipuliertes Paket wird abgewiesen
  [OK]     Server akzeptiert gueltige Public-Key-Authentifizierung
  [OK]     Server weist verfaelschte Authentifizierung ab
  [OK]     Server weist Authentifizierung mit falscher Session-ID ab
  [OK]     Kanal: Server empfaengt CHANNEL_OPEN session
  [OK]     Kanal: Client empfaengt OPEN_CONFIRMATION
  [OK]     Kanal: Shell angefordert + CHANNEL_SUCCESS
  [OK]     Kanal: CHANNEL_DATA Eingabe Client->Server
  [OK]     Kanal: CHANNEL_DATA Shell-Ausgabe Server->Client
ALLE 19/19 Tests bestanden
```

With that the **entire SSH key exchange runs as a real message flow** – exactly the
bytes that went over the line, except that the line here is a buffer.

**The login is included too.** Public-key authentication (RFC 4252 §7) is built in: the
client signs with its Ed25519 user key a block that contains the **session ID** (the
first exchange hash `H`), the username and the public key, and sends it as
`SSH_MSG_USERAUTH_REQUEST`. The server reconstructs the same block and checks the
signature. Because the session ID is bound in, an intercepted login **cannot be reused in
another session** – the test rejects exactly that (falsified signature *and* wrong
session ID).

**And the interactive session already runs too.** On top of the encrypted packet layer
sits the **channel/shell multiplexing** (RFC 4254): the client opens a `session` channel
with `SSH_MSG_CHANNEL_OPEN`, the server confirms with `CHANNEL_OPEN_CONFIRMATION`, the
client requests a shell via `CHANNEL_REQUEST "shell"`, the server answers
`CHANNEL_SUCCESS`, and then input and output flow as `CHANNEL_DATA` in both directions –
in the test a real command line (`uname -a\n`) out and the shell response back, all
encrypted and integrity-secured through `ssh_packet_send`/`ssh_packet_recv`. This is
**pure framing protocol with no new crypto** and rides entirely on the already-proven
layers.

## SSHK.12 The composed server: a session over a real line

Calling the individual layers one after another for test purposes is one thing –
assembling them into *one continuous server state machine* that speaks over **one byte
channel** from the first to the last line is another. Exactly that is
[`ssh_server.c`](../linux/ssh_server.c): `ssh_server_run()` and the counterpart client
`ssh_client_run()` drive a complete session over an **abstract byte interface**
(`ssh_io` with two callbacks `recv`/`send`):

1. **Version-line greeting** (RFC 4253 §4.2): both sides send `SSH-2.0-…\r\n` and read
   the counterpart line – these identifiers go (without CRLF) as `V_C`/`V_S` into the
   exchange hash.
2. **KEX phase in plaintext packets**: exchange KEXINIT, `KEX_ECDH_INIT`/`REPLY`,
   host-key signature – still *unencrypted*, because the session keys are not fixed until
   afterwards.
3. **`NEWKEYS`** switches both sides to the **encrypted packet layer**. The running
   sequence numbers per direction continue counting across the phase transition – exactly
   as the protocol requires.
4. **`ssh-userauth`** service + public-key authentication; the server checks the user key
   against its allow-list.
5. **Open channel, request shell**, then `CHANNEL_DATA` back and forth until `exit`.

The only *new* building block compared to SSHK.11 is the **flow control** itself
(greeting, plaintext packet framing, sequence-number bookkeeping, the switchover point at
`NEWKEYS`) – no new crypto. This is proven with real bytes through the kernel: the test
[`ssh_server_test.c`](../linux/ssh_server_test.c) sets up a `socketpair`, starts the
**server in a child process** and the **client in the parent process**, and lets a whole
session run through:

```
$ cc -O2 ssh_server_test.c && ./a.out
== SSH-Server Ende-zu-Ende ueber socketpair ==
  [OK]     Client beendet Sitzung sauber (rc=0)
  [OK]     Server beendet Sitzung sauber (rc=0)
  [OK]     Serverantwort stimmt (Shell-Echo)
  [OK]     Fremder Nutzerschluessel: Client scheitert
  [OK]     Server weist Authentifizierung ab
  [OK]     Falscher Hostschluessel: Client bricht ab
ALLE 6/6 Tests bestanden
```

With that the **entire SSH session runs as one program over a real byte stream** – and
that is exactly the form that later migrates to the board: there `ssh_io` gets the
**UART** or **W5500 bytes** instead of the socket `read`/`write`, while the state machine
stays line for line the same. The negative cases show that security holds: a foreign user
key is rejected, and an unexpected host key (known-hosts mismatch) makes the client abort
immediately.

That our own counterpart understands itself is one thing – whether a **real, foreign SSH
client** talks to the server is another. That is exactly the next section.

## SSHK.13 The stress test: interoperability with real OpenSSH

Up to here it was always *two pieces of the same code* talking to each other. The actual
proof that real **SSH** was built here, and not just a self-consistent protocol double,
is the dialogue with a foreign, mature counterpart: the installed **OpenSSH client**. For
this `ssh_server_run()` gets a real **TCP socket** instead of the `socketpair`
([`ssh_tcpd.c`](../linux/ssh_tcpd.c): binds `127.0.0.1:<port>`, accepts a connection,
runs the server over it), and then the real `ssh` connects against it:

```
$ ssh-keygen -t ed25519 -f userkey -N ""
$ ./ssh_tcpd 2222 userkey.pub &
$ ssh -p 2222 -i userkey -o StrictHostKeyChecking=no \
      -o UserKnownHostsFile=/dev/null testuser@127.0.0.1 'hallo'
nanosipeed ssh bereit
```

For the real client to be satisfied, three things had to match **to the bit** that our
own client had handled more loosely:

- **Plaintext padding of the KEX packets** (RFC 4253 §6): before `NEWKEYS` – i.e. still
  unencrypted – OpenSSH requires that `(4 + 1 + payload + padding)` be a multiple of 8,
  with the **length field counted**. (Only the AEAD cipher
  `chacha20-poly1305@openssh.com` leaves the length field out, because it encrypts it
  separately.) This difference was the one real bug that the interop test uncovered.
- **The userauth flow**: OpenSSH first tries `none` (→ `USERAUTH_FAILURE` with the method
  list `publickey`), then sends a **key probe** without a signature (→ `USERAUTH_PK_OK`)
  and only after that the **signed** request (→ `USERAUTH_SUCCESS`). The server must play
  along with this three-step.
- **The channel phase**: answer `pty-req`/`env` politely, accept `shell` **and** `exec`,
  at the end send `exit-status`, `CHANNEL_EOF` and `CHANNEL_CLOSE`; a `GLOBAL_REQUEST`
  arriving in between is skipped.

That cipher, exchange hash, KDF and the Ed25519 signatures were correct was confirmed in
the process *implicitly and strictly*: if even one bit of them differed, authentication
would never come about. The interop test [`test-ssh-interop.sh`](../linux/test-ssh-interop.sh)
checks against the real client and passes all eight checks:

```
== SSH-Interop mit echtem OpenSSH (OpenSSH_10.2p1 …) ==
  [OK]     autorisiert: ssh-Client Exit 0
  [OK]     autorisiert: Server rc 0
  [OK]     autorisiert: Server-Begruessung empfangen
  [OK]     fremder Schluessel: ssh-Client scheitert
  [OK]     fremder Schluessel: Server weist ab
  [OK]     interaktive Shell: Server-Echo empfangen
  [OK]     sshd_nano ueber Byte-Strom (ProxyCommand)
  [OK]     Eigencode-Client gegen eigenen Server (TCP)
```

**And the reverse direction.** Symmetrically, there is an own-code *client*
[`ssh_nano_client.c`](../linux/ssh_nano_client.c) that behaves like `ssh`: connect,
handshake, check host key, authenticate via Ed25519, run a command via `exec`, print its
output. It passes both against our own server over real TCP (check in
`test-ssh-interop.sh`) and – this is the actual proof – against a **real OpenSSH
`sshd`**. The latter entirely without system changes and without root: the `sshd` is only
*downloaded* (no install) and runs in an unprivileged user namespace; this is encapsulated
by [`test-ssh-client-openssh.sh`](../linux/test-ssh-client-openssh.sh) (which skips itself
cleanly if the prerequisites are missing):

```
$ ./test-ssh-client-openssh.sh
== Eigencode-SSH-Client gegen ECHTEN OpenSSH-sshd ==
  [OK]     Eigencode-Client fuehrt Kommando auf echtem sshd aus (exit 0, Ausgabe stimmt)
           Ausgabe: nano-interop-ok Linux
```

In the server log of the real `sshd` one reads back one's own handwriting: *"kex:
algorithm: curve25519-sha256 … host key algorithm: ssh-ed25519 … cipher:
chacha20-poly1305@openssh.com … KEX done … userauth-request … method publickey"* – and
in the end the command runs and delivers `exit 0`.

With that the circle is closed **in both directions**: the SSH stack built entirely from
own code – from SHA-256 to the channel shell – **talks to real OpenSSH, as server and as
client**, each a complete, encrypted, authenticated session. What now remains for the
board login is no longer crypto and no longer protocol, but solely the connection to the
physical line – and that already has a very concrete form, see next section.

## SSHK.14 The deployable server: a byte stream is enough

The server needs no operating-system socket and no TCP stack – it needs only a
**bidirectional byte stream**. [`sshd_nano.c`](../linux/sshd_nano.c) makes this visible:
a small program that drives `ssh_server_run()` over **stdin/stdout** (or over a serial
device, if you give it one as a second argument). Exactly this form migrates to the board –
there the byte stream is the **UART** (and later the W5500 TCP socket).

That this is not theory is shown by the test on the host side: the real `ssh` client is
coupled directly to `sshd_nano` via **`ProxyCommand`**, so that its connection *is the
pipe to our server* – without any network:

```
$ ssh -o ProxyCommand="./sshd_nano userkey.pub" \
      -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null \
      -i userkey testuser@nano 'hallo'
nanosipeed ssh bereit
```

This is **bit-exact the same server code** that goes to the board; only the origin of the
bytes differs (pipe in the test ↔ serial line on the board). On the board, instead of
this, `sshd_nano authorized_key.pub /dev/ttyS1` would run, and the host client would
connect via a `ProxyCommand` that opens this serial line. (OpenSSH 10, by the way, warns
with `curve25519-sha256` that the exchange is not *post-quantum* – for an FPGA learning
system a deliberately accepted, honestly documented limitation; the session comes about
normally.)

What remains open is thus solely the **UART validation on the real board** (a real serial
line, unlike a host pseudo-terminal, is 8-bit clean) – no more a crypto or protocol step.

## SSHK.15 The honest roadmap to the SSH login

What now stands is the foundation; what is still missing is a lot – and will only be built
once the network on the board (W5500, [Chapter WIZL](#chap-WIZL-w5500-unter-linux)) really
runs, so that each step is verifiable:

| Building block | Status | Note |
|----------|-------|-----------|
| SHA-256 | ✅ done, tested | Software + hardware core available |
| HMAC-SHA256 | ✅ done, tested | Packet integrity |
| ChaCha20 + Poly1305 (AEAD) | ✅ done, tested | Record-layer cipher, RFC 8439 (see SSHK.5) |
| X25519 (Curve25519) / DH | ✅ done, tested | Key exchange, RFC 7748 (see SSHK.6) |
| Random generator (HMAC-DRBG) | ✅ done, tested | CSPRNG, NIST SP 800-90A (see SSHK.7) |
| Ed25519 signature (SHA-512) | ✅ done, tested | Host/user keys, RFC 8032 (see SSHK.8) |
| SSH transport crypto | ✅ done, tested | openssh cipher + KEX hash + KDF + handshake (see SSHK.9) |
| Entropy source (hardware TRNG) | partial | De-biaser+FSM done/sim (SSHK.10); ring oscillator board-/vendor-flow-pending |
| AES-CTR (alternative) | partial | AES core available ([AESU](#chap-AESU-aes-einheit)) |
| SSH message layer (KEX) | ✅ done, tested | KEXINIT/ECDH, full in-memory handshake (see SSHK.11) |
| Public-key authentication | ✅ done, tested | USERAUTH publickey, ssh-ed25519, session-bound (SSHK.11) |
| Channel + shell (framing) | ✅ done, tested | `SSH_MSG_CHANNEL_*`: open/confirm/shell/data, in-memory end-to-end (SSHK.11) |
| Composed server + client | ✅ done, tested | whole session over `ssh_io` byte channel, end-to-end over `socketpair` (SSHK.12) |
| **OpenSSH interop (server direction)** | ✅ **done, host-verified** | real `ssh` client (OpenSSH 10.2) runs full session against the own-code server over TCP (SSHK.13) |
| **OpenSSH interop (client direction)** | ✅ **done, host-verified** | own-code client (`ssh_nano_client`) runs full session against real OpenSSH `sshd` (SSHK.13) |
| Deployable server (`sshd_nano`) | ✅ done, host-verified | server over pure byte stream (stdin/stdout or serial device), verified via `ProxyCommand` against real `ssh` (SSHK.14) |
| SSH over real line (UART/W5500) | open (board only) | hang `sshd_nano` on the board onto the real UART; W5500 path as soon as the module is there |

The intermediate step toward it is already there: [`telnetd`](#chap-WIZL-w5500-unter-linux)
offers the remote shell **unencrypted** over TCP. SSH is at its heart "the same, but with
an encrypted and integrity-secured transport layer underneath" – and its cryptographic
layers are from now on all built and proven – the individual primitives against official
vectors, the transport layer (packets, key exchange, session keys) against a reference and
as a complete in-process handshake. Open now is no longer a crypto building block and no
longer a protocol step: the complete session – from the greeting through auth to the
channel shell – runs as a state machine over a real byte stream (SSHK.12) and **understands
a real OpenSSH client** (SSHK.13). All that remains is the wiring to the outside world: a
hardware entropy source for the private scalars and the filling of the two `ssh_io`
callbacks with real UART or W5500 bytes on the board.
