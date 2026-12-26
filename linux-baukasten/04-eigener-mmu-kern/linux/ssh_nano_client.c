/* ssh_nano_client.c - Eigencode-SSH-Client (Gegenstueck zu sshd_nano/ssh_tcpd).
 *
 * Verbindet sich per TCP mit einem SSH-Server, fuehrt den vollen Handschlag
 * (curve25519-sha256 + ssh-ed25519 + chacha20-poly1305@openssh.com), meldet sich mit
 * einem Ed25519-Schluessel an (publickey), oeffnet einen session-Kanal, fuehrt EIN
 * Kommando per "exec" aus und gibt dessen Ausgabe aus. Nutzt die bereits bewiesenen
 * Bausteine aus ssh_server.c (ssh_conn, pt_/enc_-Pfade, Builder/Parser, Primitive).
 *
 * Damit laesst sich die CLIENT-Richtung host-verifizieren - gegen den eigenen Server
 * (ssh_tcpd/sshd_nano) UND gegen einen echten OpenSSH-sshd.
 *
 *   ssh_nano_client --pubkey <seedhex>            # authorized_keys-Zeile drucken
 *   ssh_nano_client <host> <port> <user> <seedhex> <kommando>
 *
 * Der Nutzerschluessel ist hier ein 32-Byte-Seed (hex) - der Ed25519-Privatschluessel IST
 * dieser Seed. (Ein echter Client laese eine OpenSSH-Schluesseldatei; fuer den Interop-Test
 * genuegt der Seed, dessen oeffentlichen Teil --pubkey als authorized_keys-Zeile ausgibt.)
 */
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include <arpa/inet.h>
#include <sys/socket.h>
#include <netinet/in.h>
#include <netdb.h>
#include <signal.h>
#include "ssh_server.c"

#define SSH_MSG_USERAUTH_BANNER       53
#define SSH_MSG_CHANNEL_EXTENDED_DATA 95

/* ---- hex <-> bytes, base64-Encoder (fuer --pubkey) ---- */
static int hex2bin(const char *h, uint8_t *out, int n){
    for(int i=0;i<n;i++){
        int hi, lo;
        char c1=h[2*i], c2=h[2*i+1];
        if(!c1||!c2) return -1;
        hi = (c1>='0'&&c1<='9')?c1-'0':(c1>='a'&&c1<='f')?c1-'a'+10:(c1>='A'&&c1<='F')?c1-'A'+10:-1;
        lo = (c2>='0'&&c2<='9')?c2-'0':(c2>='a'&&c2<='f')?c2-'a'+10:(c2>='A'&&c2<='F')?c2-'A'+10:-1;
        if(hi<0||lo<0) return -1;
        out[i]=(uint8_t)((hi<<4)|lo);
    }
    return 0;
}
static void b64encode(const uint8_t *in, int n, char *out){
    static const char T[]="ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/";
    int o=0;
    for(int i=0;i<n;i+=3){
        int r=n-i; uint32_t v=in[i]<<16;
        if(r>1) v|=in[i+1]<<8;
        if(r>2) v|=in[i+2];
        out[o++]=T[(v>>18)&63]; out[o++]=T[(v>>12)&63];
        out[o++]= r>1 ? T[(v>>6)&63] : '=';
        out[o++]= r>2 ? T[v&63]     : '=';
    }
    out[o]=0;
}

/* ssh_io ueber verbundenen Socket */
static int fd_recv(void *ctx, uint8_t *b, uint32_t n){ return (int)read(*(int*)ctx, b, n); }
static int fd_send(void *ctx, const uint8_t *b, uint32_t n){
    uint32_t off=0; while(off<n){ ssize_t w=write(*(int*)ctx,b+off,n-off); if(w<=0) return -1; off+=(uint32_t)w; }
    return 0;
}

/* Vollstaendiger Client. Rueckgabe = exit-status des Kommandos, oder -1 bei Fehler. */
static int run_client(int fd, const char *user, const uint8_t userseed[32], const char *command){
    uint8_t scratch[4096], pay[SSH_PKT_MAX], msg[SSH_PKT_MAX];
    uint32_t paylen, ml;
    int sockfd = fd;
    ssh_io io = { fd_recv, fd_send, &sockfd };
    ssh_conn c = { &io, 0, 0, 0, 0, 0 };

    uint8_t Vs[256];
    int vsl = ssh_banner_exchange(&io, SSH_CLI_ID, Vs, sizeof Vs);
    if(vsl < 0){ fprintf(stderr,"Begruessung fehlgeschlagen\n"); return -1; }
    const char *Vc = SSH_CLI_ID; uint32_t Vcl=(uint32_t)strlen(Vc);

    uint8_t eph_c[32]; for(int i=0;i<32;i++) eph_c[i]=(uint8_t)(0x40+i);
    uint8_t Qc[32]; x25519_base(Qc, eph_c);

    uint8_t Ic[256], Is[4096];
    uint8_t cookie[16]; for(int i=0;i<16;i++) cookie[i]=(uint8_t)(0x10+i);
    uint32_t Icl = ssh_build_kexinit(Ic, sizeof Ic, cookie);
    if(pt_send(&c, Ic, Icl)!=0) return -1;
    if(pt_recv(&c, Is, &ml)!=0 || Is[0]!=SSH_MSG_KEXINIT){ fprintf(stderr,"kein KEXINIT\n"); return -1; }
    uint32_t Isl = ml;

    uint8_t init[64]; uint32_t il=ssh_build_ecdh_init(init,sizeof init,Qc);
    if(pt_send(&c, init, il)!=0) return -1;

    if(pt_recv(&c, pay, &paylen)!=0){ fprintf(stderr,"kein ECDH_REPLY\n"); return -1; }
    uint8_t hostpub[32], Qs[32], hsig[64];
    { ssh_rd r={pay,paylen,0};
      if(rd_u8(&r)!=SSH_MSG_KEX_ECDH_REPLY){ fprintf(stderr,"falscher ECDH_REPLY-Typ\n"); return -1; }
      uint32_t hkl; const uint8_t*hk=rd_string(&r,&hkl);
      uint32_t qsl; const uint8_t*qs=rd_string(&r,&qsl);
      uint32_t sbl; const uint8_t*sb=rd_string(&r,&sbl);
      if(!hk||!qs||qsl!=32||!sb) return -1;
      ssh_rd rh={hk,hkl,0}; uint32_t nnl; const uint8_t*nn=rd_string(&rh,&nnl);
      uint32_t pkl; const uint8_t*pk=rd_string(&rh,&pkl);
      ssh_rd rs={sb,sbl,0}; uint32_t snl; const uint8_t*sn=rd_string(&rs,&snl);
      uint32_t sgl; const uint8_t*sg=rd_string(&rs,&sgl);
      if(!nn||nnl!=11||memcmp(nn,"ssh-ed25519",11)!=0||!pk||pkl!=32){ fprintf(stderr,"Hostkey nicht ssh-ed25519\n"); return -1; }
      if(!sn||snl!=11||memcmp(sn,"ssh-ed25519",11)!=0||!sg||sgl!=64) return -1;
      for(int i=0;i<32;i++){ hostpub[i]=pk[i]; Qs[i]=qs[i]; } for(int i=0;i<64;i++) hsig[i]=sg[i]; }

    uint8_t K[32], H[32], Ksb[64];
    uint32_t Ksbl=ssh_build_hostkey(Ksb,sizeof Ksb,hostpub);
    x25519(K, eph_c, Qs);
    ssh_kex_hash(H,(const uint8_t*)Vc,Vcl, Vs,(uint32_t)vsl, Ic,Icl, Is,Isl, Ksb,Ksbl, Qc,Qs,K, scratch,sizeof scratch);
    if(ed25519_verify(hsig, H, 32, hostpub)!=0){ fprintf(stderr,"Hostsignatur UNGUELTIG\n"); return -1; }
    { char hex[65]; for(int i=0;i<32;i++) sprintf(hex+2*i,"%02x",hostpub[i]);
      fprintf(stderr,"Hostschluessel (ed25519) akzeptiert: %s\n", hex); }

    uint8_t nk=SSH_MSG_NEWKEYS;
    if(pt_send(&c,&nk,1)!=0) return -1;
    if(pt_recv(&c,pay,&paylen)!=0 || pay[0]!=SSH_MSG_NEWKEYS){ fprintf(stderr,"kein NEWKEYS\n"); return -1; }

    uint8_t cs[64], sc[64];
    ssh_kdf(cs,64,K,H,H,'C',scratch,sizeof scratch);
    ssh_kdf(sc,64,K,H,H,'D',scratch,sizeof scratch);
    c.send_key=cs; c.recv_key=sc; c.encrypted=1;
    const uint8_t *sid=H;

    { sp_buf b={msg,0,sizeof msg}; sp_put_u8(&b,SSH_MSG_SERVICE_REQUEST); sp_put_string(&b,"ssh-userauth",12);
      if(enc_send(&c,msg,b.len)!=0) return -1; }
    if(enc_recv(&c,pay,&paylen)!=0 || pay[0]!=SSH_MSG_SERVICE_ACCEPT){ fprintf(stderr,"kein SERVICE_ACCEPT\n"); return -1; }

    uint8_t upub[32]; ed25519_pubkey(upub,userseed);
    uint8_t pkblob[64]; uint32_t pkbl=ssh_build_hostkey(pkblob,sizeof pkblob,upub);
    uint8_t signdata[512];
    uint32_t sdl=ssh_build_userauth_signdata(signdata,sizeof signdata,sid,32,user,(uint32_t)strlen(user),pkblob,pkbl);
    uint8_t usig[64]; ed25519_sign(usig,signdata,sdl,userseed,upub);
    uint8_t ausb[128]; uint32_t ausbl=ssh_build_sigblob(ausb,sizeof ausb,usig);
    uint8_t areq[768];
    uint32_t arl=ssh_build_userauth_request(areq,sizeof areq,user,(uint32_t)strlen(user),pkblob,pkbl,ausb,ausbl);
    if(enc_send(&c,areq,arl)!=0) return -1;
    for(;;){
        if(enc_recv(&c,pay,&paylen)!=0){ fprintf(stderr,"Auth: Verbindung weg\n"); return -1; }
        if(pay[0]==SSH_MSG_USERAUTH_BANNER) continue;
        if(pay[0]==SSH_MSG_USERAUTH_SUCCESS) break;
        if(pay[0]==SSH_MSG_USERAUTH_FAILURE){ fprintf(stderr,"Authentifizierung abgewiesen\n"); return -1; }
        /* anderes ignorieren */
    }

    /* Kanal oeffnen */
    uint32_t col=ssh_build_channel_open(msg,sizeof msg,0,0x200000,32768);
    if(enc_send(&c,msg,col)!=0) return -1;
    uint32_t my_remote=0;
    for(;;){
        if(enc_recv(&c,pay,&paylen)!=0) return -1;
        if(pay[0]==SSH_MSG_CHANNEL_OPEN_CONFIRMATION){
            ssh_rd r={pay,paylen,1}; rd_u32(&r); my_remote=rd_u32(&r); break;
        }
        if(pay[0]==SSH_MSG_GLOBAL_REQUEST){ continue; }
        if(pay[0]==SSH_MSG_CHANNEL_OPEN) { continue; }
    }

    /* exec <command>, want_reply */
    { sp_buf b={msg,0,sizeof msg};
      sp_put_u8(&b,SSH_MSG_CHANNEL_REQUEST); sp_put_u32(&b,my_remote);
      sp_put_string(&b,"exec",4); sp_put_u8(&b,1);
      sp_put_string(&b,command,(uint32_t)strlen(command));
      if(enc_send(&c,msg,b.len)!=0) return -1; }

    /* kein stdin -> sofort EOF signalisieren */
    { sp_buf b={msg,0,sizeof msg}; sp_put_u8(&b,SSH_MSG_CHANNEL_EOF); sp_put_u32(&b,my_remote);
      if(enc_send(&c,msg,b.len)!=0) return -1; }

    int exit_status=0, got_status=0, closed=0;
    while(!closed){
        if(enc_recv(&c,pay,&paylen)!=0) break;   /* Serverseite zu */
        switch(pay[0]){
            case SSH_MSG_CHANNEL_DATA: {
                uint32_t ch; const uint8_t *d; uint32_t dl;
                if(ssh_parse_channel_data(pay,paylen,&ch,&d,&dl)==0 && dl) { (void)!write(1,d,dl); }
                break; }
            case SSH_MSG_CHANNEL_EXTENDED_DATA: {
                ssh_rd r={pay,paylen,1}; rd_u32(&r); rd_u32(&r);
                uint32_t dl; const uint8_t *d=rd_string(&r,&dl);
                if(d&&dl) { (void)!write(2,d,dl); }
                break; }
            case SSH_MSG_CHANNEL_REQUEST: {
                ssh_rd r={pay,paylen,1}; rd_u32(&r);
                uint32_t tl; const uint8_t *t=rd_string(&r,&tl); rd_u8(&r);
                if(t && tl==11 && memcmp(t,"exit-status",11)==0){ exit_status=(int)rd_u32(&r); got_status=1; }
                break; }
            case SSH_MSG_CHANNEL_CLOSE: {
                sp_buf b={msg,0,sizeof msg}; sp_put_u8(&b,SSH_MSG_CHANNEL_CLOSE); sp_put_u32(&b,my_remote);
                enc_send(&c,msg,b.len); closed=1; break; }
            /* CHANNEL_EOF, WINDOW_ADJUST, CHANNEL_SUCCESS/FAILURE -> ignorieren */
        }
    }
    return got_status ? exit_status : 0;
}

int main(int argc, char **argv){
    signal(SIGPIPE, SIG_IGN);
    if(argc==3 && strcmp(argv[1],"--pubkey")==0){
        uint8_t seed[32]; if(hex2bin(argv[2],seed,32)!=0){ fprintf(stderr,"seedhex ungueltig (64 Hexziffern)\n"); return 2; }
        uint8_t pub[32]; ed25519_pubkey(pub,seed);
        uint8_t blob[64]; sp_buf b={blob,0,sizeof blob};
        sp_put_string(&b,"ssh-ed25519",11); sp_put_string(&b,pub,32);
        char out[128]; b64encode(blob,(int)b.len,out);
        printf("ssh-ed25519 %s nano\n", out);
        return 0;
    }
    if(argc<6){ fprintf(stderr,"usage: %s <host> <port> <user> <seedhex> <kommando>\n", argv[0]);
                fprintf(stderr,"       %s --pubkey <seedhex>\n", argv[0]); return 2; }
    const char *host=argv[1]; int port=atoi(argv[2]); const char *user=argv[3];
    uint8_t seed[32]; if(hex2bin(argv[4],seed,32)!=0){ fprintf(stderr,"seedhex ungueltig\n"); return 2; }
    const char *command=argv[5];

    struct addrinfo hints, *res=0; memset(&hints,0,sizeof hints);
    hints.ai_family=AF_INET; hints.ai_socktype=SOCK_STREAM;
    char ps[16]; snprintf(ps,sizeof ps,"%d",port);
    if(getaddrinfo(host,ps,&hints,&res)!=0 || !res){ fprintf(stderr,"Aufloesung %s fehlgeschlagen\n",host); return 2; }
    int fd=socket(res->ai_family,res->ai_socktype,0);
    if(fd<0||connect(fd,res->ai_addr,res->ai_addrlen)!=0){ perror("connect"); return 2; }
    freeaddrinfo(res);

    int st=run_client(fd,user,seed,command);
    close(fd);
    if(st<0){ fprintf(stderr,"Sitzung fehlgeschlagen\n"); return 1; }
    return st;
}
