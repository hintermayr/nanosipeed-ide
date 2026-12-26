/* ssh_proto.c - SSH-Transport-Kernschicht (RFC 4253 + RFC 8731), Eigencode.
 *
 * Verdrahtet die bereits einzeln gegen offizielle Vektoren bewiesenen Primitive
 * zur SSH-Transportschicht:
 *   - chacha20-poly1305@openssh.com : Paket-AEAD (Laenge separat verschluesselt)
 *   - curve25519-sha256             : Exchange-Hash H
 *   - RFC-4253-KDF                  : Sitzungsschluessel aus K und H
 *   - SSH-Wire-Typen                : string / uint32 / mpint
 *
 * Freistehend (keine libc ausser memcpy-Ersatz hier inline). Nutzt
 * chacha20poly1305.c (ChaCha20/Poly1305) und sha256.c (SHA-256).
 *
 * Host-verifiziert: openssh-Chiffre gegen eine spec-treue Referenz, Exchange-Hash
 * und KDF gegen Referenzwerte, plus ein vollstaendiger In-Process-Handshake
 * (siehe ssh_proto_test.c). Interoperabilitaet mit echtem OpenSSH ueber das Netz
 * ist board-/netzpendent.
 */
#ifndef SSH_PROTO_C
#define SSH_PROTO_C

#include <stdint.h>
#include "chacha20poly1305.c"   /* chacha20_block/_xor, poly1305_mac */
#include "sha256.c"             /* sha256(), u8 */

static void sp_memcpy(void *d, const void *s, unsigned n){
    uint8_t *dd=d; const uint8_t *ss=s; while(n--) *dd++=*ss++;
}
static int sp_memcmp_ct(const void *a, const void *b, unsigned n){
    const uint8_t *x=a,*y=b; uint8_t r=0; while(n--) r|=*x++^*y++; return r;
}

/* ---- Wire-Writer: einfacher wachsender Puffer ---- */
typedef struct { uint8_t *p; unsigned len, cap; } sp_buf;
static void sp_put(sp_buf *b, const void *d, unsigned n){
    if(b->len+n <= b->cap) sp_memcpy(b->p+b->len, d, n);
    b->len += n;
}
static void sp_put_u8(sp_buf *b, uint8_t v){ sp_put(b,&v,1); }
static void sp_put_u32(sp_buf *b, uint32_t v){
    uint8_t t[4]={(uint8_t)(v>>24),(uint8_t)(v>>16),(uint8_t)(v>>8),(uint8_t)v};
    sp_put(b,t,4);
}
/* SSH-string: 4-Byte-Laenge (BE) + Bytes */
static void sp_put_string(sp_buf *b, const void *d, uint32_t n){ sp_put_u32(b,n); sp_put(b,d,n); }
/* SSH-mpint aus big-endian-Zahl (fuehrende Nullen streichen, 0x00 wenn MSB gesetzt) */
static void sp_put_mpint_be(sp_buf *b, const uint8_t *be, uint32_t n){
    uint32_t i=0; while(i<n && be[i]==0) i++;           /* fuehrende Null-Bytes weg */
    uint32_t rem = n-i;
    if(rem==0){ sp_put_u32(b,0); return; }              /* Wert 0 -> leerer mpint   */
    if(be[i] & 0x80){ sp_put_u32(b,rem+1); sp_put_u8(b,0); sp_put(b,be+i,rem); }
    else            { sp_put_u32(b,rem);   sp_put(b,be+i,rem); }
}

/* ---- chacha20-poly1305@openssh.com ----
 * key = 64 Byte: K_main = key[0..31] (Nutzdaten), K_len = key[32..63] (Laenge).
 * nonce (IETF 12 Byte) = 4x0 || 8-Byte-BE-Sequenznummer (= DJB 64-Bit-Nonce).
 */
static void sp_nonce(uint8_t nonce[12], uint64_t seqnr){
    for(int i=0;i<4;i++) nonce[i]=0;
    for(int i=0;i<8;i++) nonce[4+i]=(uint8_t)(seqnr>>(56-8*i));
}

/* Versiegelt ein Klartextpaket (padlen||payload||padding, Laenge plen) mit der
 * Sequenznummer seq. out = enc_len(4) || enc_packet(plen) || tag(16). */
static void ssh_cc_seal(uint8_t *out, uint64_t seq,
                        const uint8_t *packet, uint32_t plen,
                        const uint8_t key[64]){
    const uint8_t *Kmain=key, *Klen=key+32;
    uint8_t nonce[12]; sp_nonce(nonce, seq);
    /* 1) Laengenfeld (4 Byte BE = plen) mit K_len, Zaehler 0 */
    uint8_t lenbuf[4]={(uint8_t)(plen>>24),(uint8_t)(plen>>16),(uint8_t)(plen>>8),(uint8_t)plen};
    chacha20_xor(Klen, 0, nonce, lenbuf, out, 4);
    /* 2) Poly1305-Schluessel aus K_main, Zaehler 0 */
    uint8_t polyblk[64]; chacha20_block(Kmain, 0, nonce, polyblk);
    /* 3) Nutzdaten mit K_main, Zaehler 1 */
    chacha20_xor(Kmain, 1, nonce, packet, out+4, plen);
    /* 4) Tag ueber enc_len || enc_packet */
    uint8_t polykey[32]; sp_memcpy(polykey, polyblk, 32);
    poly1305_mac(out+4+plen, out, 4+plen, polykey);
}

/* Entsiegelt. inlen = 4 + plen + 16 (plen muss der Aufrufer aus Laengenfeld kennen,
 * siehe ssh_cc_open_len). Rueckgabe 0 = ok (Klartext in packet), -1 = Tag falsch. */
static uint32_t ssh_cc_open_len(uint64_t seq, const uint8_t enc_len[4], const uint8_t key[64]){
    const uint8_t *Klen=key+32;
    uint8_t nonce[12]; sp_nonce(nonce, seq);
    uint8_t lb[4]; chacha20_xor(Klen, 0, nonce, enc_len, lb, 4);
    return ((uint32_t)lb[0]<<24)|((uint32_t)lb[1]<<16)|((uint32_t)lb[2]<<8)|lb[3];
}
static int ssh_cc_open(uint8_t *packet, uint64_t seq,
                       const uint8_t *in, uint32_t plen, const uint8_t key[64]){
    const uint8_t *Kmain=key;
    uint8_t nonce[12]; sp_nonce(nonce, seq);
    uint8_t polyblk[64]; chacha20_block(Kmain, 0, nonce, polyblk);
    uint8_t polykey[32]; sp_memcpy(polykey, polyblk, 32);
    uint8_t tag[16]; poly1305_mac(tag, in, 4+plen, polykey);
    if(sp_memcmp_ct(tag, in+4+plen, 16) != 0) return -1;
    chacha20_xor(Kmain, 1, nonce, in+4, packet, plen);
    return 0;
}

/* ---- curve25519-sha256 Exchange-Hash ----
 * H = SHA256( string(Vc) string(Vs) string(Ic) string(Is) string(Ks)
 *             string(Qc) string(Qs) mpint(K) )
 * Qc/Qs = 32-Byte X25519-Oeffentliche; K = 32-Byte X25519-Ergebnis als big-endian-Zahl.
 */
static void ssh_kex_hash(uint8_t H[32],
                         const uint8_t *Vc, uint32_t Vcl, const uint8_t *Vs, uint32_t Vsl,
                         const uint8_t *Ic, uint32_t Icl, const uint8_t *Is, uint32_t Isl,
                         const uint8_t *Ks, uint32_t Ksl,
                         const uint8_t Qc[32], const uint8_t Qs[32], const uint8_t K[32],
                         uint8_t *scratch, uint32_t scap){
    sp_buf b = { scratch, 0, scap };
    sp_put_string(&b, Vc, Vcl); sp_put_string(&b, Vs, Vsl);
    sp_put_string(&b, Ic, Icl); sp_put_string(&b, Is, Isl);
    sp_put_string(&b, Ks, Ksl);
    sp_put_string(&b, Qc, 32);  sp_put_string(&b, Qs, 32);
    sp_put_mpint_be(&b, K, 32);
    sha256(b.p, b.len, H);
}

/* ---- RFC-4253 7.2 KDF ----
 * K wird als mpint in den Hash gegeben. X ist 'A'..'F'. Erststueck:
 *   Km = HASH(mpint(K) || H || X || session_id); dann Kn = HASH(mpint(K) || H || Kall).
 */
static void ssh_kdf(uint8_t *out, uint32_t outlen,
                    const uint8_t K[32], const uint8_t H[32],
                    const uint8_t sid[32], char X,
                    uint8_t *scratch, uint32_t scap){
    uint8_t kmat[256]; uint32_t klen=0;
    sp_buf b = { scratch, 0, scap };
    sp_put_mpint_be(&b, K, 32);
    uint32_t prefix = b.len;                 /* mpint(K) || H bleibt konstant */
    sp_put(&b, H, 32);
    uint32_t base = b.len;
    /* erstes Stueck */
    { sp_buf c=b; sp_put_u8(&c,(uint8_t)X); sp_put(&c, sid, 32);
      sha256(c.p, c.len, kmat); klen=32; }
    while(klen < outlen){
        sp_buf c = { scratch, base, scap };  /* mpint(K)||H */
        sp_put(&c, kmat, klen);              /* + bisher erzeugtes Material   */
        uint8_t blk[32]; sha256(c.p, c.len, blk);
        sp_memcpy(kmat+klen, blk, 32); klen+=32;
    }
    (void)prefix;
    sp_memcpy(out, kmat, outlen);
}

/* ---- Hilfe: Klartextpaket aus payload bauen (RFC 4253 6, Blockgroesse 8) ---- */
/* Rueckgabe = Gesamt-plen (padlen-Byte + payload + padding). */
static uint32_t ssh_pack(uint8_t *packet, const uint8_t *payload, uint32_t paylen){
    /* padlen so, dass (1 + paylen + padlen) Vielfaches von 8 und padlen>=4.
       (Laengenfeld zaehlt beim AEAD-Modus nicht zum Blockausgleich mit.) */
    uint32_t base = 1 + paylen;
    uint32_t pad = 8 - (base % 8);
    if(pad < 4) pad += 8;
    packet[0] = (uint8_t)pad;
    sp_memcpy(packet+1, payload, paylen);
    for(uint32_t i=0;i<pad;i++) packet[1+paylen+i] = 0;   /* Padding (im Test fix 0) */
    return 1 + paylen + pad;
}

#endif /* SSH_PROTO_C */
