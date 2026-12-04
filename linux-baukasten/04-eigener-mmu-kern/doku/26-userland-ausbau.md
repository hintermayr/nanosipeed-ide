# 26 – Das Userland ausbauen: eine Shell, die man benutzen kann

Mit [Kapitel 23](#chap-23-interaktive-shell) hatten wir eine interaktive Shell
(`nsh`) als `/init`, mit [Kapitel 25](#chap-25-sd-dateisystem) ein echtes
beschreibbares Dateisystem auf der microSD. Was fehlte, war das Werkzeug dazwischen:
Befehle, mit denen man das Dateisystem auch **bearbeitet** – Verzeichnisse anlegen,
Dateien kopieren, durchsuchen, ansehen. Dieses Kapitel rüstet die `nsh` von einer
Vorführ-Shell zu einer **benutzbaren** Shell auf.

## 26.1 Das Problem: eine Shell ohne Hände

Die `nsh` aus Kapitel 23 konnte zeigen (`ls`, `cat`, `ps`, `free`) und ein wenig
umleiten (`echo text > datei`). Aber sie konnte nichts **anlegen**, **löschen**,
**verschieben** oder **durchsuchen**. Wer auf der Karte aufräumen oder eine Datei
kopieren wollte, hatte kein Kommando dafür. Das ist, als hätte man einen Schreibtisch
mit Papieren, aber keine Hände.

Der Normalweg wäre **BusyBox**: ein einziges Programm, das als `mkdir`, `cp`, `grep`
usw. auftritt. Aber BusyBox braucht eine C-Bibliothek, und für RISC-V 32-Bit bietet
Buildroot nur glibc (mehrere MB) – das sprengt die 8 MB (siehe die ehrliche Einordnung
in [Kapitel 19](#chap-19-kernel-bauen)). Unser Weg bleibt derselbe wie bei der ganzen
`nsh`: **freistehend, ohne libc, rohe Linux-Syscalls per `ecall`**. Jeder neue Befehl
ist eine kleine C-Funktion, die genau die Syscalls aufruft, die sie braucht.

## 26.2 Wie ein Builtin entsteht

Ein Shell-Kommando ist bei uns kein eigenes Programm, sondern ein **Builtin**: ein
Zweig in der Befehls-Auswertung der `nsh`. Das Muster ist immer gleich – Syscall
aufrufen, Fehler melden. Beispiel `mkdir`:

```c
#define SYS_mkdirat   34
#define AT_FDCWD      (-100)

static void cmd_mkdir(const char *p){
    long r = SC3(SYS_mkdirat, AT_FDCWD, p, 0x1FFu);   /* Rechte 0777 */
    if(r < 0) perr("mkdir", p, r);                    /* z.B. -EEXIST */
}
```

`SC3` ist unser Makro für „Syscall mit drei Argumenten" (es legt die Nummer in `a7`,
die Argumente in `a0..a2` und führt `ecall` aus). `AT_FDCWD` sagt „Pfad relativ zum
aktuellen Verzeichnis". Der Rückgabewert ist negativ bei Fehler – dann druckt `perr`
eine lesbare Meldung mit der Fehlernummer.

Die neuen Befehle gruppieren sich in drei Familien.

### Dateiverwaltung

| Befehl | Syscall | Bemerkung |
|--------|---------|-----------|
| `mkdir VERZ` | `mkdirat(34)` | Verzeichnis anlegen |
| `rmdir VERZ` | `unlinkat(35)` + `AT_REMOVEDIR` | leeres Verzeichnis löschen |
| `rm DATEI` | `unlinkat(35)` | Datei löschen |
| `mv ALT NEU` | `renameat(38)` | umbenennen/verschieben |
| `cp QUELLE ZIEL` | `openat`+`read`/`write` | Byte-für-Byte kopieren |
| `touch DATEI` | `openat(..O_CREAT)` | anlegen/anfassen |

`rmdir` und `rm` sind derselbe Syscall `unlinkat` – der Unterschied ist nur das Flag
`AT_REMOVEDIR` (0x200), das sagt „es ist ein Verzeichnis". Das ist typisch für die
moderne, `*at`-basierte Linux-Schnittstelle: wenige Syscalls mit Flags statt vieler
Spezial-Syscalls. `cp` ist das einzige, das keinen eigenen Syscall hat – Kopieren
*ist* eine Schleife aus `read` und `write`:

```c
while((r = SC3(SYS_read, in, buf, sizeof buf)) > 0){
    long off = 0;
    while(off < r){ long w2 = SC3(SYS_write, out, buf+off, r-off);
                    if(w2 <= 0) break; off += w2; }
}
```

Die innere Schleife ist kein Zierrat: `write` darf **weniger** schreiben als verlangt
(ein „short write"), deshalb schreibt man im Kreis weiter, bis der Puffer leer ist.
Wer das vergisst, verliert bei großen Dateien stillschweigend Bytes.

### Dateiinspektion

| Befehl | macht | Kniff |
|--------|-------|-------|
| `head [-n N] DATEI` | erste N Zeilen (Default 10) | zählt `\n`, bricht bei N ab |
| `wc DATEI` | Zeilen/Wörter/Bytes | ein Durchlauf, Wortzustand merken |
| `grep MUSTER DATEI` | Zeilen mit MUSTER | Zeilenpuffer + Teilstring-Suche |
| `hexdump DATEI` | Hex + ASCII, 16 je Zeile | klassische Debugging-Ansicht |

`wc` zeigt schön, wie man ohne Bibliothek zählt: ein Flag `inword` merkt sich, ob man
gerade in einem Wort steckt; jeder Übergang von „Zwischenraum" zu „Zeichen" erhöht den
Wortzähler. `grep` liest blockweise, setzt die Bytes zu Zeilen zusammen und sucht in
jeder Zeile das Muster als Teilstring – eine von Hand ausgeschriebene Suche, kein
regulärer Ausdruck, aber für „finde die Zeile mit …" genau richtig.

`hexdump` ist das Werkzeug, mit dem man einer Datei auf den Grund sieht:

```
nsh> hexdump /mnt/beweis.txt
0x00000000: 50 45 52 53 49 53 54 45 4e 5a 2d 54 45 53 54 0a  |PERSISTENZ-TEST.|
```

### System

| Befehl | Syscall | zeigt |
|--------|---------|-------|
| `df [PFAD]` | `statfs(43)` | belegt/frei auf der Karte |
| `date [EPOCH]` | `gettimeofday(169)` / `settimeofday(170)` | Datum, oder Uhr stellen |
| `hostname` | `uname(160)` | Rechnername |

`df` liest die `struct statfs`. Auf einem 32-Bit-System sind deren Felder
`__kernel_long_t` = 32 Bit breit, also lesen wir sie als Array von `unsigned` und
greifen per Wortindex zu (`f_bsize` an Index 1, `f_blocks` an Index 2, `f_bavail` an
Index 4). Wichtig gegen Überlauf: eine 8-GB-Karte hat so viele Blöcke, dass
`blocks × bsize` keine 32 Bit mehr sind – deshalb rechnen wir gleich in KiB:
`blocks × (bsize/1024)`.

`date` ist ein hübsches kleines Problem: `gettimeofday` liefert **Sekunden seit dem
1. Januar 1970**. Um daraus ein `JJJJ-MM-TT` zu machen, braucht es den Gregorianischen
Kalender mit Schaltjahren. Wir nutzen den bekannten *civil-from-days*-Algorithmus
(Howard Hinnant), der ganz ohne Tabellen aus der Tageszahl Jahr, Monat und Tag
berechnet:

```c
static void civil(long days, int *Y, int *M, int *D){
    days += 719468;                                  /* 1970-01-01 -> interne Epoche */
    long era = (days >= 0 ? days : days-146096) / 146097;
    long doe = days - era*146097;                    /* Tag in der 400-Jahre-Ära */
    long yoe = (doe - doe/1460 + doe/36524 - doe/146096) / 365;
    long y = yoe + era*400;
    long doy = doe - (365*yoe + yoe/4 - yoe/100);
    long mp  = (5*doy + 2)/153;
    long d   = doy - (153*mp+2)/5 + 1;
    long m   = mp < 10 ? mp+3 : mp-9;
    *Y = (int)(y + (m <= 2)); *M = (int)m; *D = (int)d;
}
```

> **Ehrlich:** Das Board hat keine batteriegepufferte Echtzeituhr. Nach dem Einschalten
> steht die Uhr auf 1970, bis jemand sie per `date <sekunden>` stellt (das ruft
> `settimeofday` auf). Der Algorithmus stimmt trotzdem – man sieht es sofort, wenn man
> z. B. `date 1765843200` eingibt.

## 26.3 Das Deployment: wo das Userland wirklich lebt

Ein feiner Punkt, der leicht überrascht: Die neuen Befehle landen **nicht** auf der
SD-Karte, sondern **im Kernel-Image**. Denn `nsh` ist unser `/init`, und `/init` steckt
als **initramfs** fest im `Image` (siehe [Kapitel 17](#chap-17-boot-chain)). Der
Bauweg ist deshalb:

```mermaid
flowchart LR
  A[nsh.c bearbeiten] --> B[riscv-none-elf-gcc -nostdlib -static]
  B --> C[init ca. 21 KB]
  C --> D[gen_init_cpio initramfs einbetten]
  D --> E[make Image 5167 KiB]
  E --> F[IMAGE auf die SD kopieren]
```

Nach jeder Änderung an `nsh.c` wird also das ganze `Image` neu gebaut und als `IMAGE`
auf die Karte gelegt – die Boot-Firmware ([`boot_sd.c`](../boot_sd.c)) lädt es von dort
ins SDRAM. Das `/init` ist mit ~21 KB winzig; die 5167 KiB sind fast ausschließlich der
Kernel selbst.

## 26.4 Ergebnis

Aus einer Vorführ-Shell ist eine Arbeits-Shell geworden. Eine typische Sitzung auf der
echten Karte sieht jetzt so aus:

```
nsh> mkdir /mnt/projekt
nsh> echo "Hallo RISC-V" > /mnt/projekt/notiz.txt
nsh> cp /mnt/projekt/notiz.txt /mnt/projekt/kopie.txt
nsh> ls /mnt/projekt
notiz.txt  kopie.txt
nsh> wc /mnt/projekt/notiz.txt
  1  2  13  /mnt/projekt/notiz.txt
nsh> grep RISC /mnt/projekt/notiz.txt
Hallo RISC-V
nsh> df
Dateisystem  /mnt
  gesamt: 7638016 KiB   frei: 7637984 KiB
```

Alles davon schreibt echt auf die microSD und übersteht einen Neustart – dieselbe
Persistenz, die wir in Kapitel 25 bewiesen haben, jetzt mit Werkzeugen, die sie nutzen.
Und jeder dieser Befehle ist ein paar Zeilen C über einem rohen `ecall` – kein
Fremdcode, nachvollziehbar bis auf die Syscall-Nummer.
