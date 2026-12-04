/* ssh_server_test.c - komplette SSH-Sitzung ueber eine ECHTE Leitung (socketpair).
 *
 * Server laeuft im Kindprozess auf dem einen Socket-Ende, Client im Elternprozess auf dem
 * anderen. Es fliessen echte Bytes durch den Kernel - Begruessung, Klartext-KEX, NEWKEYS,
 * verschluesselte Auth, Kanal/Shell. Beweist die zusammengesetzte Zustandsmaschine
 * (ssh_server.c) Ende-zu-Ende, inklusive der Phasenuebergaenge und Sequenznummern.
 * Bauen:  cc -O2 ssh_server_test.c && ./a.out
 */
#include <stdio.h>
#include <string.h>
#include <unistd.h>
#include <sys/socket.h>
#include <sys/wait.h>
#include <signal.h>
#include "ssh_server.c"

static int pass=0,total=0;
static void check(const char*n,int ok){ total++; if(ok){pass++;printf("  [OK]     %s\n",n);} else printf("  [FEHLER] %s\n",n); }

/* ssh_io-Callbacks ueber einen POSIX-Dateideskriptor */
static int fd_recv(void *ctx, uint8_t *b, uint32_t n){ return (int)read(*(int*)ctx, b, n); }
static int fd_send(void *ctx, const uint8_t *b, uint32_t n){
    uint32_t off=0;
    while(off<n){ ssize_t w=write(*(int*)ctx, b+off, n-off); if(w<=0) return -1; off+=(uint32_t)w; }
    return 0;
}

/* Fuehrt eine Sitzung durch: Server im Kind, Client im Elternteil. Fuellt reply/reply_len
 * mit der Serverantwort und liefert den Server-Exitcode in *srv_rc; Rueckgabe = Client-rc. */
static int run_session(const uint8_t hostseed[32], const uint8_t eph_s[32],
                       const uint8_t authorized_pub[32],
                       const uint8_t expected_hostpub[32], const uint8_t eph_c[32],
                       const uint8_t userseed[32], const char *user, const char *command,
                       uint8_t *reply, uint32_t *reply_len, int *srv_rc){
    int sv[2];
    if(socketpair(AF_UNIX, SOCK_STREAM, 0, sv) != 0) return -99;
    pid_t pid = fork();
    if(pid == 0){
        /* Kind = Server */
        close(sv[1]);
        ssh_io io = { fd_recv, fd_send, &sv[0] };
        int rc = ssh_server_run(&io, hostseed, eph_s, authorized_pub);
        close(sv[0]);
        _exit(rc == 0 ? 0 : 1);
    }
    /* Elternteil = Client */
    close(sv[0]);
    ssh_io io = { fd_recv, fd_send, &sv[1] };
    int crc = ssh_client_run(&io, expected_hostpub, eph_c, userseed, user, command, reply, reply_len);
    close(sv[1]);
    int status = 0;
    waitpid(pid, &status, 0);
    *srv_rc = (WIFEXITED(status) ? WEXITSTATUS(status) : -1);
    return crc;
}

int main(void){
    signal(SIGPIPE, SIG_IGN);   /* Schreiben auf geschlossenen Socket -> Fehler statt Signal */
    printf("== SSH-Server Ende-zu-Ende ueber socketpair ==\n");

    /* deterministische Schluessel */
    uint8_t hostseed[32], eph_s[32], eph_c[32], userseed[32];
    for(int i=0;i<32;i++){ hostseed[i]=(uint8_t)(0xA0+i); eph_s[i]=(uint8_t)(0x80+i);
                           eph_c[i]=(uint8_t)(0x40+i); userseed[i]=(uint8_t)(0xC0+i); }
    uint8_t hostpub[32], userpub[32];
    ed25519_pubkey(hostpub, hostseed);
    ed25519_pubkey(userpub, userseed);
    const char *user = "mammut";

    /* --- 1) Erfolgreiche Sitzung --- */
    {
        uint8_t reply[1024]; uint32_t rl=0; int srv=-1;
        int crc = run_session(hostseed, eph_s, userpub, hostpub, eph_c, userseed, user,
                              "hallo welt\n", reply, &rl, &srv);
        check("Client beendet Sitzung sauber (rc=0)", crc==0);
        check("Server beendet Sitzung sauber (rc=0)", srv==0);
        const char *want = "> hallo welt\n";
        check("Serverantwort stimmt (Shell-Echo)", rl==strlen(want) && memcmp(reply,want,rl)==0);
    }

    /* --- 2) Nicht autorisierter Nutzerschluessel -> Auth abgewiesen --- */
    {
        uint8_t badseed[32]; for(int i=0;i<32;i++) badseed[i]=(uint8_t)(0x11+i);
        uint8_t reply[1024]; uint32_t rl=0; int srv=-1;
        int crc = run_session(hostseed, eph_s, userpub /*autorisiert bleibt userpub*/,
                              hostpub, eph_c, badseed /*Client meldet sich mit fremdem Key*/,
                              user, "hallo\n", reply, &rl, &srv);
        check("Fremder Nutzerschluessel: Client scheitert", crc!=0);
        check("Fremder Nutzerschluessel: Server weist ab", srv!=0);
    }

    /* --- 3) Falscher Hostschluessel erwartet (known_hosts-Mismatch) -> Client bricht ab --- */
    {
        uint8_t wrong_host[32]; memcpy(wrong_host, hostpub, 32); wrong_host[0]^=0x01;
        uint8_t reply[1024]; uint32_t rl=0; int srv=-1;
        int crc = run_session(hostseed, eph_s, userpub, wrong_host, eph_c, userseed, user,
                              "hallo\n", reply, &rl, &srv);
        check("Falscher Hostschluessel: Client bricht ab", crc!=0);
    }

    if(pass==total) printf("ALLE %d/%d Tests bestanden\n", pass, total);
    else            printf("NUR %d/%d Tests bestanden\n", pass, total);
    return pass==total ? 0 : 1;
}
