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

/* SSH-Nachrichtentypen (RFC 4253 / 5656 / 4252) */
#define SSH_MSG_SERVICE_REQUEST  5
#define SSH_MSG_SERVICE_ACCEPT   6
#define SSH_MSG_KEXINIT         20
#define SSH_MSG_NEWKEYS         21
#define SSH_MSG_KEX_ECDH_INIT   30
#define SSH_MSG_KEX_ECDH_REPLY  31
#define SSH_MSG_USERAUTH_REQUEST 50
#define SSH_MSG_USERAUTH_FAILURE 51
#define SSH_MSG_USERAUTH_SUCCESS 52
#define SSH_MSG_CHANNEL_OPEN              90
#define SSH_MSG_CHANNEL_OPEN_CONFIRMATION 91
#define SSH_MSG_CHANNEL_DATA              94
#define SSH_MSG_CHANNEL_EOF               96
#define SSH_MSG_CHANNEL_CLOSE             97
#define SSH_MSG_CHANNEL_REQUEST           98
#define SSH_MSG_CHANNEL_SUCCESS           99
#define SSH_MSG_CHANNEL_FAILURE          100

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

/* ---- Benutzer-Authentifizierung per Public Key (RFC 4252 7) ----
 * Signiert/geprueft wird ueber:
 *   string(session_id) || byte(50) || string(user) || string("ssh-connection")
 *   || string("publickey") || boolean(TRUE) || string("ssh-ed25519") || string(pk_blob)
 * pk_blob = Hostkey-Blob-Format = string("ssh-ed25519") || string(pub).
 */
static uint32_t ssh_build_userauth_signdata(uint8_t *out, uint32_t cap,
                                            const uint8_t sid[32], uint32_t sidlen,
                                            const char *user, uint32_t userlen,
                                            const uint8_t *pkblob, uint32_t pkblen){
    sp_buf b = { out, 0, cap };
    sp_put_string(&b, sid, sidlen);
    sp_put_u8(&b, SSH_MSG_USERAUTH_REQUEST);
    sp_put_string(&b, user, userlen);
    sp_put_string(&b, "ssh-connection", 14);
    sp_put_string(&b, "publickey", 9);
    sp_put_u8(&b, 1);                                  /* TRUE: mit Signatur */
    sp_put_string(&b, "ssh-ed25519", 11);
    sp_put_string(&b, pkblob, pkblen);
    return b.len;
}
/* Vollstaendige USERAUTH_REQUEST-Nachricht (mit Signatur-Blob am Ende). */
static uint32_t ssh_build_userauth_request(uint8_t *out, uint32_t cap,
                                           const char *user, uint32_t userlen,
                                           const uint8_t *pkblob, uint32_t pkblen,
                                           const uint8_t *sigblob, uint32_t siglen){
    sp_buf b = { out, 0, cap };
    sp_put_u8(&b, SSH_MSG_USERAUTH_REQUEST);
    sp_put_string(&b, user, userlen);
    sp_put_string(&b, "ssh-connection", 14);
    sp_put_string(&b, "publickey", 9);
    sp_put_u8(&b, 1);
    sp_put_string(&b, "ssh-ed25519", 11);
    sp_put_string(&b, pkblob, pkblen);
    sp_put_string(&b, sigblob, siglen);
    return b.len;
}

/* Server-Seite: USERAUTH_REQUEST (publickey) pruefen. sid = Session-ID (= erstes H).
 * Rueckgabe 0 = Signatur gueltig, -1 = ungueltig/Parsefehler. Bei Erfolg wird der
 * (aus dem Blob extrahierte) 32-Byte-Ed25519-Pubkey nach user_pub geschrieben. */
static int ssh_verify_userauth(const uint8_t *msg, uint32_t msglen,
                               const uint8_t sid[32], uint32_t sidlen,
                               uint8_t user_pub[32]){
    ssh_rd r = { msg, msglen, 0 };
    if(rd_u8(&r) != SSH_MSG_USERAUTH_REQUEST) return -1;
    uint32_t ul; const uint8_t *user = rd_string(&r, &ul);
    uint32_t svl; const uint8_t *sv = rd_string(&r, &svl);
    uint32_t ml; const uint8_t *meth = rd_string(&r, &ml);
    uint8_t has_sig = rd_u8(&r);
    uint32_t al; const uint8_t *alg = rd_string(&r, &al);
    uint32_t pkl; const uint8_t *pkblob = rd_string(&r, &pkl);
    uint32_t sgl; const uint8_t *sigblob = rd_string(&r, &sgl);
    if(!user || !sv || !meth || !has_sig || !alg || !pkblob || !sigblob) return -1;
    if(ml!=9  || __builtin_memcmp(meth,"publickey",9)!=0) return -1;
    if(al!=11 || __builtin_memcmp(alg,"ssh-ed25519",11)!=0) return -1;

    /* pk_blob auspacken -> 32-Byte-Pubkey */
    ssh_rd rp = { pkblob, pkl, 0 };
    uint32_t nnl; const uint8_t *nn = rd_string(&rp, &nnl);
    uint32_t pbl; const uint8_t *pb = rd_string(&rp, &pbl);
    if(!nn || nnl!=11 || __builtin_memcmp(nn,"ssh-ed25519",11)!=0 || !pb || pbl!=32) return -1;

    /* sig_blob auspacken -> 64-Byte-Signatur */
    ssh_rd rs = { sigblob, sgl, 0 };
    uint32_t snl; const uint8_t *sn = rd_string(&rs, &snl);
    uint32_t sl;  const uint8_t *sg = rd_string(&rs, &sl);
    if(!sn || snl!=11 || __builtin_memcmp(sn,"ssh-ed25519",11)!=0 || !sg || sl!=64) return -1;

    /* Signaturdaten rekonstruieren und pruefen */
    uint8_t signdata[512];
    uint32_t sdl = ssh_build_userauth_signdata(signdata, sizeof signdata, sid, sidlen,
                                               (const char*)user, ul, pkblob, pkl);
    if(ed25519_verify(sg, signdata, sdl, pb) != 0) return -1;
    for(int i=0;i<32;i++) user_pub[i] = pb[i];
    return 0;
}

/* ---- Kanal-/Shell-Schicht (RFC 4254) ----
 * Reines Framing (keine neue Krypto); reitet auf der verschluesselten Paketschicht.
 */
/* CHANNEL_OPEN "session" = byte(90) || string("session") || u32(sender) || u32(win) || u32(maxpkt) */
static uint32_t ssh_build_channel_open(uint8_t *out, uint32_t cap,
                                       uint32_t sender_ch, uint32_t win, uint32_t maxpkt){
    sp_buf b = { out, 0, cap };
    sp_put_u8(&b, SSH_MSG_CHANNEL_OPEN);
    sp_put_string(&b, "session", 7);
    sp_put_u32(&b, sender_ch);
    sp_put_u32(&b, win);
    sp_put_u32(&b, maxpkt);
    return b.len;
}
/* CHANNEL_OPEN_CONFIRMATION = byte(91) || u32(recip) || u32(sender) || u32(win) || u32(maxpkt) */
static uint32_t ssh_build_channel_open_conf(uint8_t *out, uint32_t cap,
                                            uint32_t recip_ch, uint32_t sender_ch,
                                            uint32_t win, uint32_t maxpkt){
    sp_buf b = { out, 0, cap };
    sp_put_u8(&b, SSH_MSG_CHANNEL_OPEN_CONFIRMATION);
    sp_put_u32(&b, recip_ch);
    sp_put_u32(&b, sender_ch);
    sp_put_u32(&b, win);
    sp_put_u32(&b, maxpkt);
    return b.len;
}
/* CHANNEL_REQUEST "shell" = byte(98) || u32(recip) || string("shell") || boolean(want_reply) */
static uint32_t ssh_build_channel_request_shell(uint8_t *out, uint32_t cap,
                                                uint32_t recip_ch, uint8_t want_reply){
    sp_buf b = { out, 0, cap };
    sp_put_u8(&b, SSH_MSG_CHANNEL_REQUEST);
    sp_put_u32(&b, recip_ch);
    sp_put_string(&b, "shell", 5);
    sp_put_u8(&b, want_reply ? 1 : 0);
    return b.len;
}
/* CHANNEL_SUCCESS = byte(99) || u32(recip) */
static uint32_t ssh_build_channel_success(uint8_t *out, uint32_t cap, uint32_t recip_ch){
    sp_buf b = { out, 0, cap };
    sp_put_u8(&b, SSH_MSG_CHANNEL_SUCCESS);
    sp_put_u32(&b, recip_ch);
    return b.len;
}
/* CHANNEL_DATA = byte(94) || u32(recip) || string(data) */
static uint32_t ssh_build_channel_data(uint8_t *out, uint32_t cap,
                                       uint32_t recip_ch, const uint8_t *data, uint32_t len){
    sp_buf b = { out, 0, cap };
    sp_put_u8(&b, SSH_MSG_CHANNEL_DATA);
    sp_put_u32(&b, recip_ch);
    sp_put_string(&b, data, len);
    return b.len;
}
/* CHANNEL_DATA parsen -> Kanal + Nutzdatenzeiger. Rueckgabe 0 = ok. */
static int ssh_parse_channel_data(const uint8_t *msg, uint32_t msglen,
                                  uint32_t *recip_ch, const uint8_t **data, uint32_t *dlen){
    ssh_rd r = { msg, msglen, 0 };
    if(rd_u8(&r) != SSH_MSG_CHANNEL_DATA) return -1;
    *recip_ch = rd_u32(&r);
    const uint8_t *d = rd_string(&r, dlen);
    if(!d) return -1;
    *data = d;
    return 0;
}

#endif /* SSH_MSG_C */
