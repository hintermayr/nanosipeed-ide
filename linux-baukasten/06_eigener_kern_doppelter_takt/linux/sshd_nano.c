/* sshd_nano.c - deployabler SSH-Server ueber einen reinen Byte-Strom.
 *
 * Fuehrt ssh_server_run() aus ssh_server.c ueber einen bidirektionalen Byte-Kanal:
 *   - Standard: stdin (lesen) / stdout (schreiben)  -> z.B. als ssh-ProxyCommand
 *   - optional: ein serielles Geraet (gleicher fd zum Lesen und Schreiben)
 *
 * Das ist GENAU die Form, die aufs Board wandert: dort ist der Byte-Kanal die UART
 * (bzw. spaeter der W5500-TCP-Socket). Hier laesst sich derselbe Code host-seitig
 * gegen den echten OpenSSH-Client pruefen, ohne Netzwerk:
 *
 *   ssh -o ProxyCommand="./sshd_nano authorized_key.pub" \
 *       -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null \
 *       testuser@nano 'hallo'
 *
 * Der ssh-Client spricht dann direkt ueber die ProxyCommand-Pipe mit sshd_nano.
 * Am Board statt dessen:  sshd_nano authorized_key.pub /dev/ttyS1   (serielle Leitung).
 *
 * Hostschluessel-Seed und Server-Ephemeral sind hier fest (Testwerte); am Board
 * kaemen sie aus TRNG/DRBG. Der zugelassene Nutzerschluessel wird aus einer
 * OpenSSH-".pub"-Datei gelesen.
 */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <fcntl.h>
#include <termios.h>
#include <signal.h>
#include "ssh_server.c"

/* ---- Base64 -> rohe 32-Byte-Ed25519-Pubkey aus OpenSSH-.pub ---- */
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
        if(*in=='='||*in=='\n'||*in=='\r'||*in==' ') continue;
        int v=b64val((unsigned char)*in); if(v<0) break;
        acc=(acc<<6)|v; bits+=6;
        if(bits>=8){ bits-=8; if(n<outcap) out[n++]=(uint8_t)(acc>>bits); }
    }
    return n;
}
static int read_authorized_pub(const char *path, uint8_t pub[32]){
    FILE *f=fopen(path,"r"); if(!f) return -1;
    char line[4096]; if(!fgets(line,sizeof line,f)){ fclose(f); return -1; } fclose(f);
    char *sp=strchr(line,' '); if(!sp) return -1;
    char *b64=sp+1; char *sp2=strchr(b64,' '); if(sp2) *sp2=0;
    uint8_t blob[128]; int bl=b64decode(b64,blob,sizeof blob);
    if(bl<4+11+4+32) return -1;
    uint32_t nl=((uint32_t)blob[0]<<24)|((uint32_t)blob[1]<<16)|((uint32_t)blob[2]<<8)|blob[3];
    if(nl!=11||memcmp(blob+4,"ssh-ed25519",11)!=0) return -1;
    uint32_t off=4+11;
    uint32_t kl=((uint32_t)blob[off]<<24)|((uint32_t)blob[off+1]<<16)|((uint32_t)blob[off+2]<<8)|blob[off+3];
    if(kl!=32) return -1;
    memcpy(pub,blob+off+4,32); return 0;
}

/* ssh_io ueber zwei (evtl. gleiche) Deskriptoren */
typedef struct { int rfd, wfd; } fdpair;
static int fp_recv(void *ctx, uint8_t *b, uint32_t n){ return (int)read(((fdpair*)ctx)->rfd, b, n); }
static int fp_send(void *ctx, const uint8_t *b, uint32_t n){
    int wfd=((fdpair*)ctx)->wfd; uint32_t off=0;
    while(off<n){ ssize_t w=write(wfd, b+off, n-off); if(w<=0) return -1; off+=(uint32_t)w; }
    return 0;
}

int main(int argc, char **argv){
    if(argc < 2){ fprintf(stderr,"usage: %s <authorized_key.pub> [serielles-geraet]\n",argv[0]); return 2; }
    signal(SIGPIPE, SIG_IGN);

    uint8_t authorized[32];
    if(read_authorized_pub(argv[1], authorized)!=0){
        fprintf(stderr,"konnte %s nicht als ssh-ed25519-Pubkey lesen\n",argv[1]); return 2;
    }

    fdpair fp;
    if(argc >= 3){
        int fd=open(argv[2], O_RDWR | O_NOCTTY);
        if(fd<0){ perror("open"); return 2; }
        /* serielle Leitung roh schalten (kein Echo, keine Zeilenaufbereitung) */
        struct termios t;
        if(tcgetattr(fd,&t)==0){ cfmakeraw(&t); tcsetattr(fd,TCSANOW,&t); }
        fp.rfd=fp.wfd=fd;
    } else {
        fp.rfd=0; fp.wfd=1;    /* stdin/stdout (ProxyCommand / Pipe) */
    }

    uint8_t hostseed[32], eph_s[32];
    for(int i=0;i<32;i++){ hostseed[i]=(uint8_t)(0xA0+i); eph_s[i]=(uint8_t)(0x80+i); }

    ssh_io io = { fp_recv, fp_send, &fp };
    int rc = ssh_server_run(&io, hostseed, eph_s, authorized);
    if(fp.rfd>2) close(fp.rfd);
    return rc==0 ? 0 : 1;
}
