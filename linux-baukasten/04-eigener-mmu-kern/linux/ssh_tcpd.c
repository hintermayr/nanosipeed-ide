/* ssh_tcpd.c - TCP-Harness fuer OpenSSH-Interop-Test (nur Host, kein Board).
 *
 * Bindet 127.0.0.1:<port>, akzeptiert EINE Verbindung und fuehrt darueber
 * ssh_server_run() aus ssh_server.c aus. Damit laesst sich der eigene, aus
 * Eigencode gebaute SSH-Server gegen den echten OpenSSH-Client pruefen:
 *
 *   ./ssh_tcpd <port> <authorized_key.pub>
 *   ssh -p <port> -i userkey -o StrictHostKeyChecking=no \
 *       -o UserKnownHostsFile=/dev/null user@127.0.0.1 kommando
 *
 * Der zugelassene Ed25519-Nutzerschluessel wird aus der OpenSSH-".pub"-Datei
 * gelesen (Base64 -> string("ssh-ed25519") || string(32-Byte-Key)).
 * Hostschluessel-Seed und Server-Ephemeral sind hier fest (Testwerte); am Board
 * kaemen sie aus TRNG/DRBG.
 */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <arpa/inet.h>
#include <sys/socket.h>
#include <netinet/in.h>
#include <signal.h>
#include "ssh_server.c"

/* ---- Base64-Dekoder (Standard-Alphabet) ---- */
static int b64val(int ch){
    if(ch>='A'&&ch<='Z') return ch-'A';
    if(ch>='a'&&ch<='z') return ch-'a'+26;
    if(ch>='0'&&ch<='9') return ch-'0'+52;
    if(ch=='+') return 62;
    if(ch=='/') return 63;
    return -1;
}
static int b64decode(const char *in, uint8_t *out, int outcap){
    int acc=0, bits=0, n=0;
    for(; *in; in++){
        if(*in=='=' || *in=='\n' || *in=='\r' || *in==' ') continue;
        int v = b64val((unsigned char)*in);
        if(v < 0) break;
        acc = (acc<<6) | v; bits += 6;
        if(bits >= 8){ bits -= 8; if(n<outcap) out[n++] = (uint8_t)(acc >> bits); }
    }
    return n;
}

/* Liest die 32-Byte-Ed25519-Pubkey aus einer OpenSSH-.pub-Datei. 0=ok. */
static int read_authorized_pub(const char *path, uint8_t pub[32]){
    FILE *f = fopen(path, "r");
    if(!f) return -1;
    char line[4096];
    if(!fgets(line, sizeof line, f)){ fclose(f); return -1; }
    fclose(f);
    /* Format: "ssh-ed25519 <base64> comment" -> den Base64-Teil ausschneiden */
    char *sp = strchr(line, ' ');
    if(!sp) return -1;
    char *b64 = sp+1;
    char *sp2 = strchr(b64, ' ');
    if(sp2) *sp2 = 0;
    uint8_t blob[128];
    int bl = b64decode(b64, blob, sizeof blob);
    /* blob = u32 len("ssh-ed25519")=11 || "ssh-ed25519" || u32 32 || key(32) */
    if(bl < 4+11+4+32) return -1;
    uint32_t nl = ((uint32_t)blob[0]<<24)|((uint32_t)blob[1]<<16)|((uint32_t)blob[2]<<8)|blob[3];
    if(nl != 11 || memcmp(blob+4, "ssh-ed25519", 11) != 0) return -1;
    uint32_t off = 4+11;
    uint32_t kl = ((uint32_t)blob[off]<<24)|((uint32_t)blob[off+1]<<16)
                | ((uint32_t)blob[off+2]<<8)|blob[off+3];
    if(kl != 32) return -1;
    memcpy(pub, blob+off+4, 32);
    return 0;
}

/* ssh_io ueber einen verbundenen Socket-fd */
static int fd_recv(void *ctx, uint8_t *b, uint32_t n){ return (int)read(*(int*)ctx, b, n); }
static int fd_send(void *ctx, const uint8_t *b, uint32_t n){
    uint32_t off=0; while(off<n){ ssize_t w=write(*(int*)ctx, b+off, n-off); if(w<=0) return -1; off+=(uint32_t)w; }
    return 0;
}

int main(int argc, char **argv){
    if(argc < 3){ fprintf(stderr, "usage: %s <port> <authorized_key.pub>\n", argv[0]); return 2; }
    signal(SIGPIPE, SIG_IGN);
    int port = atoi(argv[1]);

    uint8_t authorized[32];
    if(read_authorized_pub(argv[2], authorized) != 0){
        fprintf(stderr, "konnte %s nicht als ssh-ed25519-Pubkey lesen\n", argv[2]); return 2;
    }

    uint8_t hostseed[32], eph_s[32];
    for(int i=0;i<32;i++){ hostseed[i]=(uint8_t)(0xA0+i); eph_s[i]=(uint8_t)(0x80+i); }
    uint8_t hostpub[32]; ed25519_pubkey(hostpub, hostseed);

    int ls = socket(AF_INET, SOCK_STREAM, 0);
    int one = 1; setsockopt(ls, SOL_SOCKET, SO_REUSEADDR, &one, sizeof one);
    struct sockaddr_in a; memset(&a,0,sizeof a);
    a.sin_family = AF_INET; a.sin_port = htons((uint16_t)port);
    a.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
    if(bind(ls, (struct sockaddr*)&a, sizeof a) != 0){ perror("bind"); return 2; }
    if(listen(ls, 1) != 0){ perror("listen"); return 2; }
    fprintf(stderr, "ssh_tcpd: lauscht auf 127.0.0.1:%d\n", port);

    int fd = accept(ls, 0, 0);
    if(fd < 0){ perror("accept"); return 2; }
    close(ls);

    ssh_io io = { fd_recv, fd_send, &fd };
    int rc = ssh_server_run(&io, hostseed, eph_s, authorized);
    close(fd);
    fprintf(stderr, "ssh_tcpd: ssh_server_run rc=%d\n", rc);
    return rc == 0 ? 0 : 1;
}
