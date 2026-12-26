# KP1 — Kernel-Programmierung: Grundlagen und Denkweise

Dieses Kapitel ist der erste Teil einer vierteiligen **Kernel-Programmier-Anleitung**
(KP1–KP4). Bevor wir in KP2 das erste eigene Modul bauen, in KP3 ein Zeichengerät
schreiben und in KP4 echte Hardware ansteuern, klären wir hier die **Spielregeln**:
Wie ist ein Betriebssystemkern aufgebaut, worin unterscheidet sich Programmieren *im*
Kern von normalem C-Programmieren, und welche Bausteine (Listen, Fehlercodes,
`container_of`) begegnen einem in jeder Kernelquelle.

> **Bezug zum Projekt:** Alles hier gilt für unseren selbst gebauten
> **RV32IMA+Sv32**-Prozessor auf dem Tang Nano 20K unter **Linux 6.6.52**. Wo ein
> Beispiel am echten Board bzw. gegen den Host-Kernel verifiziert wurde, steht es
> dabei; wo etwas konzeptionell gemeint ist, ebenfalls. Die Kapitel 10
> (Privilegien/CSR/Traps), 11 (MMU/Sv32) und S7 (Kernel-Modul) sind die Grundlage —
> KP1 verknüpft sie zur Programmierer-Sicht.

## KP1.1 Was ist „der Kernel" überhaupt

Der Kernel ist das eine Programm, das **immer läuft**, **allem anderen vertraut wird**
und als einziges **direkt auf die Hardware** zugreifen darf. Alle anderen Programme —
die Shell, `cat`, ein Webserver — sind *Nutzerprozesse*. Sie sehen die Hardware nie
direkt; sie bitten den Kernel darum. Der Kernel hat drei Daueraufgaben:

| Aufgabe | Was der Kern tut | Bei uns konkret |
|---|---|---|
| **Betriebsmittel verteilen** | CPU-Zeit, Speicher, Geräte auf Prozesse aufteilen | 8 MB SDRAM ab `0x80000000`, eine RV32-CPU |
| **Abstrahieren** | aus roher Hardware einheitliche Schnittstellen machen | aus unserem UART wird `/dev/console`, aus der SD-Karte ein Dateisystem |
| **Schützen** | Prozesse voneinander und den Kern vor Prozessen trennen | Sv32-Paging trennt Nutzer- von Kernadressraum |

Ein Kern ist kein „großes Programm mit `main()`". Er ist eine Sammlung von
**Reaktionen auf Ereignisse**: ein Systemaufruf trifft ein, ein Interrupt feuert, ein
Timer läuft ab. Zwischen den Ereignissen schläft die CPU oder rechnet im Nutzerraum.
Dieses *ereignisgetriebene* Denken ist der wichtigste Perspektivwechsel gegenüber
normalem Anwendungscode.

## KP1.2 Monolith, Mikrokern, Module — wo Linux steht

```mermaid
flowchart TB
    APP["Nutzerprozesse · Shell · cat · Webserver"] --> SYS["Systemaufruf-Grenze · ecall"]
    SYS --> CORE["Linux-Kern · monolithisch im S-Mode"]
    CORE --> SCHED["Scheduler"]
    CORE --> MM["Speicherverwaltung · Sv32"]
    CORE --> VFS["VFS · Dateisysteme"]
    CORE --> DRV["Treiber · fest eingebaut oder Modul"]
    DRV --> HW["Hardware · UART · SD · CLINT"]
```

- **Monolithisch** heißt: Scheduler, Speicherverwaltung, Dateisysteme und Treiber
  laufen alle im selben privilegierten Adressraum (bei uns im **S-Mode**). Das ist
  schnell, aber ein Treiberfehler kann den ganzen Kern reißen.
- **Mikrokern** (zum Vergleich) würde Treiber als eigene Nutzerprozesse laufen lassen
  — robuster, aber langsamer durch viele Kontextwechsel.
- Linux ist **monolithisch mit ladbaren Modulen** (`.ko`): der beste Kompromiss. Ein
  Modul wird zur Laufzeit in den Kernadressraum geladen und läuft dann mit vollen
  Kernrechten — es ist *kein* abgeschotteter Prozess. Deshalb ist Sorgfalt im
  Modulcode kein Stilfrage, sondern Systemstabilität.

## KP1.3 Kernel-Raum vs. Nutzer-Raum

Jeder Adressraum ist in zwei Welten geteilt. Der Unterschied ist **hardwaregestützt**
— unsere CPU kennt dafür die Privilegstufen aus Kapitel 10:

| | Nutzer-Raum (U-Mode) | Kernel-Raum (S-Mode) |
|---|---|---|
| Wer läuft hier | normale Programme | der Kern und alle Module |
| Privilegstufe (RISC-V) | **U** | **S** (unser SBI läuft in **M**) |
| Darf privilegierte CSR? | nein | ja (`satp`, `stvec`, `sstatus` …) |
| Speicherzugriff | nur eigene gemappte Seiten | der ganze gemappte Kernraum |
| Absturz betrifft | nur diesen Prozess | potenziell das ganze System |
| Standardbibliothek | volle libc | **keine** — nur Kernel-API |

Der Übergang von U nach S geschieht **nie beiläufig**, sondern nur durch zwei Tore:
einen **Systemaufruf** (freiwillig, per `ecall`) oder einen **Trap/Interrupt**
(erzwungen). In beiden Fällen springt die CPU an die Adresse in `stvec`, wechselt nach
S-Mode und der Kern übernimmt. Das ist genau der Mechanismus, den wir in Kapitel 10
und V5 (Trap/IRQ) hardwareseitig gebaut haben — hier nutzen wir ihn von der
Software-Seite.

## KP1.4 Privilegstufen konkret auf unserem RISC-V

Unser SoC implementiert die drei klassischen RISC-V-Modi. Das ist keine Theorie,
sondern genau das, was unser Verilog-Kern kann:

| Modus | Abk. | Wer | Bei uns |
|---|---|---|---|
| Machine | M | tiefste Firmware | **SBI** (`boot_sd`, CLINT-Timer, `ecall`-Handler) |
| Supervisor | S | Betriebssystemkern | **Linux-Kernel** (Sv32-Paging aktiv) |
| User | U | Anwendungen | `/init` und spätere Prozesse |

Warum drei Stufen? Weil jede Stufe der darunterliegenden **misstraut**. Der Kern (S)
darf nicht alles — z. B. physische Timer scharf schalten geht über einen `ecall` an
die SBI (M). Ein Nutzerprozess (U) darf noch weniger — jeder Zugriff auf Kernspeicher
löst einen **Page Fault** aus. Diese Abstufung ist die Hardware-Grundlage dafür, dass
ein abgestürztes Nutzerprogramm den Kern nicht mitreißt.

> **Merksatz:** Privileg ist kein Komfort, sondern eine *Mauer*. Jeder Übergang nach
> oben kostet einen definierten, kontrollierten Trap — und genau diese Kontrolle ist
> der Sicherheitsgewinn.

## KP1.5 Systemaufrufe — die einzige legale Tür

Ein Nutzerprogramm, das eine Datei lesen will, kann die SD-Karte nicht selbst
ansprechen. Es stellt einen **Systemaufruf** (Syscall): legt eine Nummer und Argumente
in Register und führt `ecall` aus. Die CPU trappt nach S-Mode, der Kern liest die
Nummer, erledigt die Arbeit und kehrt zurück. Das haben wir im Mini-`init` (Kapitel
S8) schon von Hand gemacht:

```c
/* So setzt ein libc-freies Nutzerprogramm einen write()-Syscall ab.
   RISC-V-Konvention: a7 = Syscall-Nummer, a0..a5 = Argumente, a0 = Rückgabe. */
static long sys_write(int fd, const void *buf, long n)
{
    register long a0 asm("a0") = fd;
    register long a1 asm("a1") = (long)buf;
    register long a2 asm("a2") = n;
    register long a7 asm("a7") = 64;      /* __NR_write auf RISC-V */
    asm volatile("ecall" : "+r"(a0) : "r"(a1), "r"(a2), "r"(a7) : "memory");
    return a0;                            /* >=0: geschriebene Bytes, <0: -errno */
}
```

Auf der **Kernseite** landet dieser `ecall` schließlich in einer Funktion mit dem
Namensschema `SYSCALL_DEFINEn`. Stark vereinfacht sieht die Kern-Seite von `write` so
aus:

```c
/* Prinzip (nicht wörtlich aus dem Baum) — zeigt den Kontrollfluss im Kern. */
SYSCALL_DEFINE3(write, unsigned int, fd, const char __user *, buf, size_t, count)
{
    struct fd f = fdget_pos(fd);         /* fd -> struct file nachschlagen */
    ssize_t ret = -EBADF;
    if (f.file) {
        ret = vfs_write(f.file, buf, count, &f.file->f_pos);
        fdput_pos(f);
    }
    return ret;                          /* landet wieder in a0 des Nutzerraums */
}
```

Zwei Dinge sind hier zentral und tauchen in **jedem** Treiber wieder auf:

1. Der Zeiger `buf` ist mit `__user` markiert — er zeigt in den **Nutzeradressraum**
   und darf im Kern *nie* direkt dereferenziert werden (mehr in KP1.9 und KP3).
2. Der Rückgabewert ist eine Zahl: `>= 0` bedeutet Erfolg, ein **negativer**
   Fehlercode (`-EBADF`, `-EFAULT` …) bedeutet Misserfolg. Diese Konvention zieht
   sich durch den gesamten Kern.

## KP1.6 Physischer vs. virtueller Speicher aus Kern-Sicht

In Kapitel 11 und 12 (K4/K5-Code) haben wir die Sv32-MMU in Hardware gebaut. Als
Kernel-Programmierer begegnen uns daraus **drei** Adressarten, die man strikt
auseinanderhalten muss:

| Adressart | Bedeutung | Darf man dereferenzieren? |
|---|---|---|
| **virtuelle Kernadresse** | das, was Zeiger im Kern normal sind | ja, direkt |
| **physische Adresse** | reale SDRAM-/Registeradresse (z. B. `0x80000000`, `0x02000008`) | **nein** — erst mappen |
| **Nutzer-virtuelle Adresse** (`__user`) | gültig nur im Adressraum *des aufrufenden Prozesses* | **nein** — nur per `copy_*_user` |

Daraus folgen die wichtigsten Übersetzungswerkzeuge des Kerns:

| Von → Nach | Funktion | Zweck |
|---|---|---|
| physisch RAM → virtuell | `phys_to_virt()` / `__va()` | auf normales RAM zugreifen |
| virtuell → physisch RAM | `virt_to_phys()` / `__pa()` | Adresse an DMA/Hardware geben |
| physisch MMIO → virtuell | `ioremap()` | **Geräteregister** ansprechen (KP4) |
| Nutzerpuffer ↔ Kernpuffer | `copy_to_user` / `copy_from_user` | sicherer Datenaustausch (KP3) |

Der häufigste Anfängerfehler lautet: „Ich habe doch die physische Adresse
`0x02000008` des UART — ich schreibe einfach `*(volatile unsigned*)0x02000008`." Das
geht **bare-metal** (so macht es unser `board_boot.c`), aber **nicht im Linux-Kern**:
dort ist Paging aktiv, `0x02000008` ist keine gültige virtuelle Adresse mehr, und der
Zugriff endet im Oops. Richtig ist `ioremap()` — genau das zeigt KP4.

## KP1.7 Warum es im Kern keine libc gibt

Normales C lebt von `printf`, `malloc`, `strcpy`, `fopen`. Im Kern ist **nichts davon**
vorhanden. Das ist keine Schikane, sondern folgt zwingend aus der Lage:

- **`printf` bräuchte einen `write`-Syscall** — aber *wir sind* die Stelle, die
  Syscalls bedient. Es gibt niemanden mehr zu fragen. Ersatz: `printk`/`pr_info`,
  die direkt in den Kernel-Ringpuffer schreiben (sichtbar per `dmesg`).
- **`malloc` bräuchte einen Heap vom Betriebssystem** — den gibt es für den Kern nicht.
  Der Kern *ist* die Speicherverwaltung. Ersatz: `kmalloc`/`kfree`, `vmalloc`,
  `kzalloc`.
- **`fopen`/`FILE*`** sind Nutzerraum-Konzepte. Im Kern arbeitet man mit
  `struct file`, `struct inode` und den VFS-Funktionen.
- **Fließkomma** ist im Kern tabu (die FPU-Register werden beim Trap nicht automatisch
  gesichert). Unser Kern ist ohnehin ein **RV32IMA ohne F/D** — Fließkomma gibt es
  hardwareseitig gar nicht.

| Nutzerraum (libc) | Im Kern | Kopfdatei |
|---|---|---|
| `printf` | `printk`, `pr_info`, `pr_err`, `dev_info` | `linux/printk.h` |
| `malloc`/`free` | `kmalloc`/`kfree`, `kzalloc` | `linux/slab.h` |
| `memcpy`/`memset` | `memcpy`/`memset` (eigene Kern-Varianten) | `linux/string.h` |
| direkter Pointer in Nutzerpuffer | `copy_to_user`/`copy_from_user` | `linux/uaccess.h` |
| `errno` als globale Variable | **negativer Rückgabewert** `-EINVAL` … | `linux/errno.h` |
| `assert` | `WARN_ON`, `BUG_ON` (sehr sparsam!) | `linux/bug.h` |

> **Konsequenz fürs Bauen:** Genau deshalb wird ein Modul **nicht** mit nacktem `gcc`
> gegen die libc gelinkt, sondern über **Kbuild** gegen den Kern gebaut (siehe S7 und
> KP2). Es gibt keine Standardbibliothek zum Linken — nur die Kern-Symbole.

## KP1.8 Kern-Datenstrukturen, die man täglich sieht

Der Kernel hat ein kleines Repertoire an Idiomen, das in praktisch jeder Quelldatei
auftaucht. Wer diese drei kennt, liest Kernelcode viel flüssiger.

### a) Verkettete Listen (`struct list_head`)

Der Kern benutzt **doppelt verkettete Ringlisten** überall (Prozesse, offene Dateien,
Treiberlisten). Der Trick: Die Liste wird **in** die eigene Struktur eingebettet,
statt die Nutzdaten in Listenknoten zu legen.

```c
#include <linux/list.h>

struct messung {
    int wert;
    struct list_head liste;      /* Einbettung: der Knoten liegt IN der Struktur */
};

static LIST_HEAD(alle_messungen);    /* leerer Listenkopf */

void hinzufuegen(int w)
{
    struct messung *m = kmalloc(sizeof(*m), GFP_KERNEL);
    if (!m) return;                  /* kmalloc kann scheitern -> immer prüfen! */
    m->wert = w;
    INIT_LIST_HEAD(&m->liste);
    list_add_tail(&m->liste, &alle_messungen);   /* ans Ende hängen */
}

void alle_ausgeben(void)
{
    struct messung *m;
    list_for_each_entry(m, &alle_messungen, liste)   /* bequem iterieren */
        pr_info("messung = %d\n", m->wert);
}
```

Die Iterationsmakros (`list_for_each_entry`) nehmen einem die Zeigerarithmetik ab —
und sie funktionieren nur, weil es `container_of` gibt (siehe c).

### b) Fehlercodes — die negative Konvention

Der Kern wirft keine Exceptions. Erfolg und Misserfolg reist über **int/long**:

- `0` (oder ein positiver Wert wie „gelesene Bytes") = Erfolg.
- **negativer** Wert = Fehler, und zwar `-E...` aus `linux/errno.h`.

| Code | Bedeutung | Typischer Anlass |
|---|---|---|
| `-ENOMEM` | out of memory | `kmalloc` schlug fehl |
| `-EINVAL` | invalid argument | unsinniger Parameter |
| `-EFAULT` | bad address | `copy_*_user` scheiterte |
| `-ENODEV` | no such device | Hardware nicht gefunden |
| `-EBUSY` | device busy | Ressource schon belegt |
| `-EAGAIN` | try again | gerade nichts da (nicht-blockierend) |

Für Zeiger-Rückgaben gibt es die `ERR_PTR`-Familie, damit ein einziger Rückgabewert
sowohl „gültiger Zeiger" als auch „Fehlercode" transportieren kann:

```c
void *p = irgendwas_anlegen();
if (IS_ERR(p))                       /* kodierter Fehler im Zeiger? */
    return PTR_ERR(p);               /* -> negativen errno-Wert zurückgeben */
/* ab hier ist p ein gültiger Zeiger */
```

### c) `container_of` — vom Member zur Struktur

Das meistgenutzte Makro des Kerns. Es rechnet von einem Zeiger auf ein **Feld** zurück
auf die **umschließende Struktur** — die Grundlage für eingebettete Listen,
`file->private_data`-Muster und `platform_get_drvdata`.

```c
#include <linux/kernel.h>   /* container_of */

struct geraet {
    int reg_a;
    struct list_head knoten;    /* irgendwo IN der Struktur */
    int reg_b;
};

/* Wir haben nur einen Zeiger auf das Feld 'knoten' (z. B. aus einer Liste)
   und wollen das ganze 'struct geraet' zurück: */
struct list_head *n = ...;
struct geraet *g = container_of(n, struct geraet, knoten);
/* g zeigt jetzt auf den Anfang der Struktur — unabhängig davon,
   an welcher Stelle 'knoten' eingebettet ist. */
```

Unter der Haube ist es nur: „nimm die Adresse des Feldes, ziehe den bekannten Offset
des Feldes innerhalb der Struktur ab". Aber dieses eine Makro erklärt, **warum** im
Kern Listen *in* Strukturen eingebettet werden (statt umgekehrt): Man kommt von jedem
eingebetteten Feld jederzeit zur Gesamtstruktur zurück.

## KP1.9 Die vier eisernen Regeln im Kernraum

Diese Regeln sind nicht „guter Stil", sondern die Trennlinie zwischen stabilem System
und Oops. Sie begleiten uns durch KP2–KP4:

1. **Nutzerzeiger (`__user`) nie direkt anfassen.** Immer `copy_to_user` /
   `copy_from_user`. Sie prüfen Gültigkeit und fangen Page Faults ab. Direkter Zugriff
   ist eine Sicherheitslücke und kann den Kern abstürzen lassen (siehe S7 und KP3).
2. **Jede Zuteilung kann scheitern, und jeder Fehlerpfad muss aufräumen.** `kmalloc`
   kann `NULL` liefern; `request_irq` kann `-EBUSY` liefern. Was in `init` belegt
   wurde, muss in `exit` (oder im Fehlerpfad) exakt in umgekehrter Reihenfolge wieder
   freigegeben werden — sonst leakt der Kern Ressourcen bis zum Neustart.
3. **Wissen, wo man läuft.** In **Interrupt-Kontext** (eine ISR) darf man *nicht
   schlafen*: kein `kmalloc(GFP_KERNEL)`, keine blockierenden Funktionen, kein
   `copy_*_user`. Nur in **Prozesskontext** (z. B. im `read`/`write` eines Treibers)
   ist Schlafen erlaubt. KP4 vertieft das an `request_irq`.
4. **Nebenläufigkeit ist der Normalfall.** Zwei CPUs — oder ein Interrupt mitten im
   Code — können dieselbe Datenstruktur anfassen. Deshalb `atomic_t`, Spinlocks und
   Mutexe. Unser `hello_nanosipeed` nutzt genau deshalb `atomic_t` für den Zähler.

## KP1.10 Zusammenfassung und Ausblick

- Der Kern ist **ereignisgetrieben**, läuft **privilegiert** (bei uns im **S-Mode**)
  und ist die **einzige** Instanz mit direktem Hardwarezugriff.
- Nutzer- und Kernraum sind **hardwaregetrennt**; der einzige legale Übergang ist der
  **Systemaufruf** (`ecall`) oder ein **Trap/Interrupt** — genau die Mechanik aus
  Kapitel 10 und V5.
- Es gibt **drei Adressarten** (virtuell-Kern, physisch, `__user`); jede hat eigene
  Übersetzungswerkzeuge. Physische Geräteadressen wie `0x02000008` brauchen im Kern
  **`ioremap`**, nicht einen nackten Zeiger.
- **Keine libc:** `printk` statt `printf`, `kmalloc` statt `malloc`, negative
  **Fehlercodes** statt `errno`.
- Die Idiome **`list_head`**, **Fehlercode-Konvention** und **`container_of`** tauchen
  in jedem Treiber auf.

Mit diesem Fundament bauen wir in **KP2** das erste eigene Modul (Hello- und
Zähler-Beispiel, Modulparameter, Host- und Cross-Build), in **KP3** ein echtes
Zeichengerät `/dev` und in **KP4** einen hardwarenahen Treiber für unsere
memory-mapped Peripherie.
