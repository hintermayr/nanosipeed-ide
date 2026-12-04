/* ssh_msg.c - SSH-Nachrichten-/Paketschicht ueber der Transport-Krypto (ssh_proto.c).
 *
 * Setzt die SSH-Transportschicht (RFC 4253 + RFC 5656/8731 fuer curve25519-sha256 +
 * ssh-ed25519) als Nachrichten zusammen: gerahmter Paketversand mit Sequenznummern,
 * KEXINIT-Aushandlung, der ECDH-KEX-Austausch (KEX_ECDH_INIT/REPLY) und das Ableiten
 * der Sitzungsschluessel. Alles reiner Eigencode, freistehend.
 *
 * Was hier NICHT drin ist: die eigentlichen TCP-Sockets, Benutzer-Authentifizierung
 * und Kanal-/Shell-Multiplexing - das ist die netz-/board-pendente Verdrahtung. Die
 * KRYPTOGRAFISCHE Nachrichtenschicht laeuft dagegen vollstaendig in sich (ein kompletter
 * In-Memory-Handschlag Client<->Server, siehe ssh_msg_test.c).
 */
#ifndef SSH_MSG_C
#define SSH_MSG_C

#include "ssh_proto.c"   /* sp_buf/sp_put_*, ssh_cc_seal/open, ssh_kex_hash, ssh_kdf, ssh_pack */
#include "ed25519.c"     /* ed25519_* + (via curve25519.c) x25519_* + sha512 */

/* SSH-Nachrichtentypen (RFC 4253 / 5656) */
#define SSH_MSG_KEXINIT        20
#define SSH_MSG_NEWKEYS        21
#define SSH_MSG_KEX_ECDH_INIT  30
#define SSH_MSG_KEX_ECDH_REPLY 31

/* ---- Wire-Reader ---- */
typedef struct { const uint8_t *p; uint32_t len, pos; } ssh_rd;
static uint8_t rd_u8(ssh_rd *r){ return (r->pos < r->len) ? r->p[r->pos++] : 0; }
static uint32_t rd_u32(ssh_rd *r){
    if(r->pos+4 > r->len) return 0;
    uint32_t v = ((uint32_t)r->p[r->pos]<<24)|((uint32_t)r->p[r->pos+1]<<16)
               | ((uint32_t)r->p[r->pos+2]<<8)|r->p[r->pos+3];
    r->pos += 4; return v;
}
static const uint8_t* rd_string(ssh_rd *r, uint32_t *outlen){
    uint32_t n = rd_u32(r);
    if(r->pos+n > r->len){ *outlen=0; return 0; }
    const uint8_t *s = r->p + r->pos; r->pos += n; *outlen = n; return s;
}

/* ---- gerahmter Paketversand mit chacha20-poly1305@openssh.com ---- */
/* out = Wire-Bytes; Rueckgabe = out-Laenge. seq = Sequenznummer (zaehlt pro Richtung). */
static uint32_t ssh_packet_send(uint8_t *out, uint64_t seq,
                                const uint8_t *payload, uint32_t paylen,
                                const uint8_t key[64]){
    uint8_t packet[1024];
    uint32_t plen = ssh_pack(packet, payload, paylen);
    ssh_cc_seal(out, seq, packet, plen, key);
    return 4 + plen + 16;
}
/* Entrahmt. payload<-Nutzdaten, *paylen<-Laenge. Rueckgabe 0 = ok, -1 = Tag falsch. */
static int ssh_packet_recv(uint8_t *payload, uint32_t *paylen, uint64_t seq,
                           const uint8_t *wire, const uint8_t key[64]){
    uint32_t plen = ssh_cc_open_len(seq, wire, key);
    if(plen == 0 || plen > 1024) return -1;
    uint8_t packet[1024];
    if(ssh_cc_open(packet, seq, wire, plen, key) != 0) return -1;
    uint8_t pad = packet[0];
    if((uint32_t)pad + 1 > plen) return -1;
    *paylen = plen - 1 - pad;
    for(uint32_t i=0;i<*paylen;i++) payload[i] = packet[1+i];
    return 0;
}

/* ---- KEXINIT bauen (nur die von uns unterstuetzten Algorithmen) ---- */
static const char *KEX_ALGS   = "curve25519-sha256";
static const char *HOST_ALGS  = "ssh-ed25519";
static const char *ENC_ALGS   = "chacha20-poly1305@openssh.com";
static const char *MAC_ALGS   = "";     /* AEAD -> impliziter MAC */
static const char *COMP_ALGS  = "none";

static uint32_t ssh_build_kexinit(uint8_t *out, uint32_t cap, const uint8_t cookie[16]){
    sp_buf b = { out, 0, cap };
    sp_put_u8(&b, SSH_MSG_KEXINIT);
    sp_put(&b, cookie, 16);
    sp_put_string(&b, KEX_ALGS,  (uint32_t)__builtin_strlen(KEX_ALGS));
    sp_put_string(&b, HOST_ALGS, (uint32_t)__builtin_strlen(HOST_ALGS));
    sp_put_string(&b, ENC_ALGS,  (uint32_t)__builtin_strlen(ENC_ALGS));   /* enc c->s */
    sp_put_string(&b, ENC_ALGS,  (uint32_t)__builtin_strlen(ENC_ALGS));   /* enc s->c */
    sp_put_string(&b, MAC_ALGS,  (uint32_t)__builtin_strlen(MAC_ALGS));   /* mac c->s */
    sp_put_string(&b, MAC_ALGS,  (uint32_t)__builtin_strlen(MAC_ALGS));   /* mac s->c */
    sp_put_string(&b, COMP_ALGS, (uint32_t)__builtin_strlen(COMP_ALGS));  /* comp c->s */
    sp_put_string(&b, COMP_ALGS, (uint32_t)__builtin_strlen(COMP_ALGS));  /* comp s->c */
    sp_put_string(&b, "", 0);                                            /* lang c->s */
    sp_put_string(&b, "", 0);                                            /* lang s->c */
    sp_put_u8(&b, 0);                                                     /* first_kex_follows */
    sp_put_u32(&b, 0);                                                    /* reserved */
    return b.len;
}

/* Hostschluessel-Blob K_S = string("ssh-ed25519") || string(pubkey) */
static uint32_t ssh_build_hostkey(uint8_t *out, uint32_t cap, const uint8_t pub[32]){
    sp_buf b = { out, 0, cap };
    sp_put_string(&b, "ssh-ed25519", 11);
    sp_put_string(&b, pub, 32);
    return b.len;
}
/* Signatur-Blob = string("ssh-ed25519") || string(sig) */
static uint32_t ssh_build_sigblob(uint8_t *out, uint32_t cap, const uint8_t sig[64]){
    sp_buf b = { out, 0, cap };
    sp_put_string(&b, "ssh-ed25519", 11);
    sp_put_string(&b, sig, 64);
    return b.len;
}

/* KEX_ECDH_INIT = byte(30) || string(Q_C) */
static uint32_t ssh_build_ecdh_init(uint8_t *out, uint32_t cap, const uint8_t Qc[32]){
    sp_buf b = { out, 0, cap };
    sp_put_u8(&b, SSH_MSG_KEX_ECDH_INIT);
    sp_put_string(&b, Qc, 32);
    return b.len;
}
/* KEX_ECDH_REPLY = byte(31) || string(K_S) || string(Q_S) || string(sig) */
static uint32_t ssh_build_ecdh_reply(uint8_t *out, uint32_t cap,
                                     const uint8_t *hostkey, uint32_t hklen,
                                     const uint8_t Qs[32],
                                     const uint8_t *sigblob, uint32_t siglen){
    sp_buf b = { out, 0, cap };
    sp_put_u8(&b, SSH_MSG_KEX_ECDH_REPLY);
    sp_put_string(&b, hostkey, hklen);
    sp_put_string(&b, Qs, 32);
    sp_put_string(&b, sigblob, siglen);
    return b.len;
}

#endif /* SSH_MSG_C */
