/* ed_logic_test.c - Host-Unittest der nano-Editor-KERNLOGIK (Pufferbearbeitung
   + Cursor-Arithmetik), identisch zu den Ausdruecken in nsh.c cmd_nano. Prueft
   Einfuegen, Zeilenumbruch, Ruecktaste, Entf und Hoch/Runter-Spaltenerhalt. Der
   interaktive Terminalteil (Rohmodus/ANSI) ist hardware-gebunden und hier NICHT
   Gegenstand - nur die Zeiger-/Index-Arithmetik, wo Off-by-one lauern. */
#include <stdio.h>
#include <string.h>

#define ED_CAP 16384
static char g_ed[ED_CAP];
static int n=0, cur=0;

static int ln_start(const char*b,int pos){ while(pos>0 && b[pos-1]!='\n') pos--; return pos; }
static int ln_end(const char*b,int nn,int pos){ while(pos<nn && b[pos]!='\n') pos++; return pos; }

static int cur_col(void){ return cur-ln_start(g_ed,cur); }

static void ins(char c){ if(n<ED_CAP){ for(int i=n;i>cur;i--) g_ed[i]=g_ed[i-1]; g_ed[cur]=c; n++; cur++; } }
static void bs(void){ if(cur>0){ for(int i=cur-1;i<n-1;i++) g_ed[i]=g_ed[i+1]; cur--; n--; } }
static void del(void){ if(cur<n){ for(int i=cur;i<n-1;i++) g_ed[i]=g_ed[i+1]; n--; } }
static void up(void){ int cc=cur_col(); int ls=ln_start(g_ed,cur); if(ls>0){ int ps=ln_start(g_ed,ls-1), plen=(ls-1)-ps; cur=ps+(cc<plen?cc:plen); } }
static void down(void){ int cc=cur_col(); int le=ln_end(g_ed,n,cur); if(le<n){ int ns=le+1, nlen=ln_end(g_ed,n,ns)-ns; cur=ns+(cc<nlen?cc:nlen); } }
static void home(void){ cur=ln_start(g_ed,cur); }
static void end(void){ cur=ln_end(g_ed,n,cur); }

static int fails=0;
static void expect_buf(const char*want,const char*name){
    int wl=(int)strlen(want);
    if(n!=wl || memcmp(g_ed,want,wl)!=0){
        printf("  FEHLER %s: Puffer '%.*s' != '%s'\n", name, n, g_ed, want); fails++;
    } else printf("  ok %s: Puffer stimmt (n=%d, cur=%d)\n", name, n, cur);
}
static void expect_cur(int want,const char*name){
    if(cur!=want){ printf("  FEHLER %s: cur=%d != %d\n", name, cur, want); fails++; }
    else printf("  ok %s: cur=%d\n", name, cur);
}

int main(void){
    /* 1) tippen "hallo" */
    n=0; cur=0;
    ins('h'); ins('a'); ins('l'); ins('l'); ins('o');
    expect_buf("hallo","tippen"); expect_cur(5,"tippen-cur");

    /* 2) Enter am Ende + 2. Zeile */
    ins('\n'); ins('w'); ins('e'); ins('l'); ins('t');
    expect_buf("hallo\nwelt","zeilenumbruch");

    /* 3) Einfuegen in der Mitte: cur zurueck vor 'w' */
    home();                 /* Start der 2. Zeile (nach '\n') */
    expect_cur(6,"home-z2");
    ins('X');
    expect_buf("hallo\nXwelt","mitte-einfuegen");

    /* 4) Ruecktaste entfernt 'X' */
    bs();
    expect_buf("hallo\nwelt","ruecktaste");

    /* 5) Entf an Zeilenanfang 2 loescht 'w' */
    del();
    expect_buf("hallo\nelt","entf");
    ins('w');               /* zuruecksetzen -> hallo\nwelt */
    expect_buf("hallo\nwelt","wieder");

    /* 6) Hoch von Spalte 1 der 2. Zeile -> Spalte 1 der 1. Zeile */
    /* cur steht nach 'w' (col 1 in Zeile 2). Hoch: */
    up();
    expect_cur(1,"hoch-spaltenerhalt");   /* 'h'=0, nach hoch col1 -> index 1 */

    /* 7) Runter zurueck auf Zeile 2, Spalte 1 */
    down();
    expect_cur(7,"runter-spaltenerhalt"); /* Zeile2 start=6, col1 -> 7 */

    /* 8) Spaltenklammerung: cur ans Ende Zeile2 (col4), hoch -> Zeile1 hat len5,
          col4 bleibt erhalten */
    end();
    expect_cur(10,"ende-z2");
    up();
    expect_cur(4,"hoch-langklammer");     /* Zeile1 col4 -> index4 */

    /* 9) Hoch von oberster Zeile: unveraendert */
    cur=2; up(); expect_cur(2,"hoch-oberste-bleibt");

    /* 10) Runter von unterster Zeile: unveraendert */
    cur=8; down(); expect_cur(8,"runter-unterste-bleibt");

    printf(fails? "\nED-LOGIK: FEHLER (%d)\n" : "\nED-LOGIK: BESTANDEN\n", fails);
    return fails?1:0;
}
