# Kapitel 25 – Ein echtes Dateisystem von der SD-Karte: der erste eigene Linux-Treiber

[Kapitel 24](24-tempo-tlb-takt.md) machte das System schnell: Boot in rund
30 Sekunden, eine Shell, die in den Speicher schauen kann. Aber eines fehlte
noch – **Persistenz**. Alles, was die Shell bisher kannte, lebte im RAM: das
`initramfs`, das der Kernel beim Boot auspackt, ist eine reine Speicherkopie.
Schreibt man dort eine Datei, ist sie beim nächsten Power-Cycle weg. Es gab noch
kein echtes Dateisystem auf einem echten Datenträger.

Dieses Kapitel ändert das. Am Ende mountet Linux die **microSD-Karte als echtes
VFAT-Dateisystem unter `/mnt`**, liest und schreibt sie – und eine dort
geschriebene Datei taucht, wenn man die Karte in den PC steckt, physisch wieder
auf. Das klingt nach einem kleinen Schritt, war aber der bisher lehrreichste:
Es brauchte den **ersten echten MMIO-Gerätetreiber** auf unserem Kern (Konsole
und Timer liefen bisher nur über SBI), und auf dem Weg dorthin standen **fünf**
unabhängige Fallen, von denen keine der eigentlich verdächtige Treiber war.

Wir arbeiten wie immer nach dem Schema **Problem → Analyse → Lösung → Ergebnis**,
mit den echten Logs vom Board und den Fixes Schritt für Schritt.

> **Roter Faden dieses Kapitels:** Der Treiber war in einer Stunde geschrieben.
> Die restlichen Tage gingen für fünf Nebenwirkungen drauf, die nichts mit dem
> Treiber zu tun hatten: eine Kernel-Konfigurationslawine, ein Speicherengpass,
> ein nicht gemountetes `/dev`, eine defekte SD-Karte und ein überfülltes
> `devtmpfs`. Das ist Systemprogrammierung: der Code ist selten das Problem.

---

## 25.1 Das Ziel und die Ausgangslage

Was wir erreichen wollen, zeigt diese Kette: der Weg eines `cat /mnt/datei.txt`
von der Shell bis zu den Flash-Zellen der SD-Karte.

```mermaid
flowchart LR
    SH["nsh (Userland)"] --> VFS["VFS · Linux"]
    VFS --> FAT["VFAT-Treiber"]
    FAT --> BLK["Block-Layer · blk-mq"]
    BLK --> DRV["nanosd_blk.c · unser Treiber"]
    DRV --> MAC["sd_mac.v · MMIO 0x02004000"]
    MAC --> CARD["microSD · SPI"]
```

Die beiden rechten Kästen – `sd_mac.v` und die Karte – gab es schon aus
[Kapitel 17](17-boot-chain.md): Der **Bootloader `boot_sd.c`** liest den Kernel
ja bereits von genau dieser Karte in den SDRAM. Was fehlte, war alles links
davon: ein **Linux-Treiber**, der denselben Controller aus dem laufenden Kernel
heraus anspricht, damit der Block-Layer und der VFAT-Treiber darauf aufsetzen
können.

Wichtig für den Arbeitsablauf: **Der Bitstream ändert sich nicht.** Der
Controller `sd_mac` ist längst im FPGA. Jede Iteration bedeutet also nur: neues
`IMAGE` (Kernel) und ggf. `BOARD.DTB` auf die Karte kopieren, Karte ins Board,
Power-Cycle. Kein langwieriger Synthese-Lauf.

### Die Registerkarte des Controllers

`sd_mac.v` ist ab Basisadresse `0x02004000` eingeblendet. Der Treiber muss
genau diese Register bedienen:

| Offset | Schreiben (CTRL)              | Lesen (STAT)                        |
|-------:|-------------------------------|-------------------------------------|
| `0x00` | Bit0 init · Bit1 read · Bit2 write | Bit0 busy · Bit1 ready · Bit2 error |
| `0x04` | BLK – Sektornummer (LBA)       |                                     |
| `0x08` | BUFPTR – Pufferzeiger (write setzt ihn auf 0) |                      |
| `0x0C` | BUFDATA – ein Byte in den/aus dem 512-Byte-Puffer |                  |

Ein Lese- oder Schreibkommando setzt den Pufferzeiger automatisch zurück; danach
schiebt man die 512 Bytes nacheinander über `BUFDATA` hinein oder heraus. Es gibt
**keinen Interrupt** – der Controller meldet Fertigkeit nur über das `busy`-Bit.
Diese eine Eigenschaft bestimmt das ganze Treiberdesign.

---

## 25.2 Problem 1 – Der erste eigene MMIO-Treiber

### Analyse: Warum PIO und warum blockierend

Bis hierher kannte unser Linux nur **ein** Gerät: die Konsole, und die läuft über
SBI-Calls, nicht über einen Treiber. Der SD-Controller ist das erste echte
**memory-mapped** Peripheriegerät, das ein Kernel-Treiber direkt anfasst.

Zwei Entwurfsentscheidungen ergeben sich zwangsläufig aus der Hardware:

1. **PIO statt DMA.** Der Controller hat keinen Busmaster-Zugang zum SDRAM; die
   512 Bytes wandern Byte für Byte durch das `BUFDATA`-Register. Das ist
   *Programmed I/O* – die CPU kopiert selbst.
2. **Blockierende Warteschlange.** Weil kein Interrupt kommt, muss der Treiber
   das `busy`-Bit **pollen**. Pollen in einem Atomkontext würde die einzige CPU
   blockieren. Lösung: Der Block-Layer wird mit `BLK_MQ_F_BLOCKING` konfiguriert,
   dann darf die Abarbeitung schlafen (`usleep_range`) zwischen zwei Pollings.

### Lösung: `nanosd_blk.c` als blk-mq-Treiber

Der Kern des Treibers ist eine Funktion, die genau einen 512-Byte-Block liest
oder schreibt – exakt die Registerfolge aus der Tabelle oben:

```c
/* Einen 512-Byte-Block lesen (write=false) oder schreiben (write=true). */
static int nsd_rw_block(struct nsd_dev *d, sector_t lba, void *buf, bool write)
{
    u8 *p = buf;
    int i, ret;

    writel((u32)lba, d->base + R_BLK);
    if (write) {
        writel(0, d->base + R_BUFPTR);
        for (i = 0; i < NSD_SECTOR; i++)
            writel(p[i], d->base + R_BUFDATA);
        writel(CTRL_WRITE, d->base + R_CTRL);
    } else {
        writel(CTRL_READ, d->base + R_CTRL);
    }

    ret = nsd_wait_idle(d, 1500);   /* busy-Bit pollen, darf schlafen */
    if (ret)
        return ret;

    if (!write) {
        for (i = 0; i < NSD_SECTOR; i++)
            p[i] = readl(d->base + R_BUFDATA) & 0xff;
    }
    return 0;
}
```

Darüber sitzt die blk-mq-Anbindung. Der moderne Linux-Block-Layer ist
**Multi-Queue** (`blk-mq`); ein Treiber liefert eine `queue_rq`-Funktion, die
eine `request` in ihre Segmente zerlegt und Sektor für Sektor abarbeitet:

```c
rq_for_each_segment(bv, req, iter) {
    void *kaddr = bvec_kmap_local(&bv);
    for (off = 0; off < bv.bv_len; off += NSD_SECTOR) {
        if (nsd_rw_block(d, pos, kaddr + off, write)) {
            status = BLK_STS_IOERR;
            break;
        }
        pos++;
    }
}
```

Die Registrierung beim Kernel – hier lauert eine **Versionsfalle**: In Linux 6.6
hat `blk_mq_alloc_disk()` **zwei** Argumente (TagSet und QueueData), in neueren
Kerneln drei. Für 6.6.52 gilt:

```c
d->tag_set.flags = BLK_MQ_F_BLOCKING;
d->disk = blk_mq_alloc_disk(&d->tag_set, d);   /* 6.6: GENAU zwei Argumente */
...
ret = add_disk(d->disk);
```

Die Kapazität liefert kein CSD-Register; der Treiber leitet sie stattdessen aus
der **MBR-Partitionstabelle** ab (größtes Partitionsende), indem er Sektor 0
liest und bei `0x55AA` die vier Einträge ab Offset 446 auswertet.

Damit der Kernel den Treiber überhaupt mit dem Controller verheiratet, braucht es
einen **Device-Tree-Knoten**. In `eigenkern.dts` kam ein `soc`-Bus mit dem
mmc-Knoten dazu:

```dts
soc {
    compatible = "simple-bus";
    #address-cells = <1>;
    #size-cells = <1>;
    ranges;
    sdc: mmc@2004000 {
        compatible = "nanosipeed,sdspi";
        reg = <0x02004000 0x100>;
    };
};
```

Der Treiber bindet per `of_device_id` an `"nanosipeed,sdspi"`. Damit das Modul
fest in den Kernel eingebaut wird, kopiert `build-kernel.sh` die Quelle nach
`drivers/block/` und hängt idempotent `obj-y += nanosd_blk.o` an.

### Ergebnis 1

Beim Boot meldet sich der Treiber, der Kernel scannt die Partitionstabelle:

```
[    6.411587]  nsd: nsd1
[    6.486809] nanosd 2004000.mmc: NanoSipeed-SD bereit: /dev/nsd, 15278080 Sektoren (7460 MiB)
```

`nsd` ist die ganze Platte, `nsd1` die erste Partition. Der Treiber funktioniert.
Damit sind die kniffligen Probleme aber erst noch gekommen.

---

## 25.3 Problem 2 – Die Konfigurationslawine: `CONFIG_BLOCK=y`

### Symptom: Das Image wächst von 5,2 MB auf 7,6 MB

Um einen Block-Treiber und VFAT zu bekommen, mussten in
`kernel-fragment.config` eine Reihe von Schaltern an:

```
CONFIG_BLOCK=y
CONFIG_BLK_DEV=y
CONFIG_PARTITION_ADVANCED=y
CONFIG_MSDOS_PARTITION=y
CONFIG_FAT_FS=y
CONFIG_VFAT_FS=y
CONFIG_NLS_CODEPAGE_437=y
CONFIG_NLS_ISO8859_1=y
```

Nach dem nächsten Build war das `Image` plötzlich **7836 KiB** groß – 2,5 MB mehr,
und das bei nur 8 MB RAM.

### Analyse: `olddefconfig` holt das halbe `rv32_defconfig` zurück

Unsere Konfiguration entsteht aus `rv32_defconfig` plus unserem Fragment. Solange
`CONFIG_BLOCK` **aus** war, waren Dutzende Dateisysteme und Block-Treiber *still*
mit deaktiviert – sie hängen alle an `BLOCK`. In dem Moment, in dem `BLOCK=y`
wird, zieht `olddefconfig` sein ganzes Standard-Erbe wieder herein:

```mermaid
flowchart TD
    B["CONFIG_BLOCK=y"] --> BTRFS["BTRFS · über 1,5 MB"]
    B --> SCSI["SCSI · BLK_DEV_SD"]
    B --> ATA["ATA · libata"]
    B --> MD["MD · RAID"]
    B --> LOOP["Loop · RAM-Disk"]
    B --> ISO["ISO9660 · EXT-Familie"]
```

Nichts davon braucht unser SoC. Es gibt keine SCSI-Platte, kein SATA, kein RAID,
keine CD. Aber `rv32_defconfig` kennt unseren winzigen FPGA nicht und schaltet
großzügig alles ein, was „ein normaler Computer" hätte.

### Lösung: die Erben hart abschalten

Jeder dieser Punkte wird explizit auf „not set" gezwungen:

```
# CONFIG_BTRFS_FS is not set
# CONFIG_ISO9660_FS is not set
# CONFIG_EXT2_FS is not set
# CONFIG_EXT4_FS is not set
# CONFIG_SCSI is not set
# CONFIG_BLK_DEV_SD is not set
# CONFIG_ATA is not set
# CONFIG_MD is not set
# CONFIG_BLK_DEV_LOOP is not set
# CONFIG_BLK_DEV_RAM is not set
# CONFIG_VIRTIO_BLK is not set
# CONFIG_IOSCHED_BFQ is not set
```

Übrig bleibt genau das Nötige: unser `nanosd_blk`, der blk-mq-Kern mit dem
schlanken `mq-deadline`-Scheduler, die MSDOS-Partitionstabelle und VFAT.

### Ergebnis 2

```
Image-Groesse: 5159 KiB
```

Sogar **kleiner** als vorher, obwohl jetzt Block-Layer und Dateisystem drin sind.

---

## 25.4 Problem 3 – OOM beim Boot: woher kam der Speicherfresser?

### Symptom: Kernel-Panic mitten im Boot

Mit Block-Layer, aber vor der großen Diät, blieben nur noch **2204 KiB** frei.
Mitten im Boot brach der Kernel ab – eine *Out-of-Memory*-Panik, ausgerechnet
bei `pty_init`. Nicht weil `pty_init` schuld war, sondern weil dort gerade die
letzte Allokation den Rest aufbrauchte.

### Analyse: Ballast, den niemand auf diesem SoC braucht

Woher kamen 2,5 MB Kernelcode, die mit unserer Hardware nichts zu tun haben?
`rv32_defconfig` bringt sie als Standard mit. Die größten Brocken:

- **`CONFIG_KVM` / `CONFIG_VIRTUALIZATION`** – der Hypervisor. Allein der
  Objektcode ist rund **1,8 MB**. Unser Kern hat gar keine H-Extension; er *kann*
  nicht virtualisieren.
- **`CONFIG_IOMMU_SUPPORT`** – eine Memory-Management-Unit für DMA-Geräte. Unser
  einziger Gerätetreiber ist PIO; es gibt kein DMA, also nichts zu schützen.
- **`CONFIG_CGROUPS`, `CONFIG_NAMESPACES`** – Container-Infrastruktur. Wir haben
  einen einzigen Prozess im Userland.
- **`CONFIG_PROFILING`** – Mess-Infrastruktur, die wir nicht nutzen.

> **Warum war das vorher nie aufgefallen?** Bis zu diesem Kapitel passte alles
> knapp, weil der Kernel ohne Block-Layer klein genug war. Erst der zusätzliche
> Platzbedarf des Dateisystems drückte uns über die Kante – und machte den
> schon immer vorhandenen Ballast tödlich. Das ist typisch für enge Systeme:
> Ein Symptom taucht erst auf, wenn eine *zweite* Sache dazukommt.

### Lösung: den Ballast über Bord werfen

```
# CONFIG_VIRTUALIZATION is not set
# CONFIG_KVM is not set
# CONFIG_IOMMU_SUPPORT is not set
# CONFIG_CGROUPS is not set
# CONFIG_NAMESPACES is not set
# CONFIG_PROFILING is not set
```

### Ergebnis 3

```
[    0.000000] Memory: 2708K/8192K available (3558K kernel code, 593K rwdata, 798K rodata, 205K init, 198K bss, 5484K reserved, 0K cma-reserved)
```

**2708 KiB frei** statt 2204 – über 500 KiB mehr Luft, und kein OOM mehr. Der
Boot läuft wieder durch.

---

## 25.5 Problem 4 – `/dev/nsd1` fehlt: `devtmpfs` beim initramfs-Boot

### Symptom: Der Mount scheitert, Schreiben landet im RAM

Der Kernel bootete, der Treiber meldete `nsd1`, und trotzdem schlug der
automatische Mount fehl. `ls /dev` zeigte nur die statischen Knoten aus dem
initramfs (`console`, `mem`). Kein `/dev/nsd1`. Schlimmer: `echo test > /mnt/x`
„funktionierte", aber die Datei war beim Remount wieder weg – sie landete im
RAM-Dateisystem unter `/mnt`, nicht auf der Karte.

### Analyse: `DEVTMPFS_MOUNT` wirkt nicht beim initramfs-Boot

Normalerweise erzeugt der Kernel über **`devtmpfs`** automatisch für jedes Gerät
einen Knoten unter `/dev`. Dafür muss `devtmpfs` aber *gemountet* sein. Und genau
hier steckt eine Falle, die in der Doku leicht überlesen wird:

> `CONFIG_DEVTMPFS_MOUNT` lässt den Kernel `devtmpfs` **nur** automatisch mounten,
> wenn er von einem echten Root-Dateisystem bootet – **nicht beim initramfs-Boot.**

Wir booten aber über ein initramfs (`rdinit=/init`). Also mountet niemand
`devtmpfs`, `/dev` bleibt die magere initramfs-Version, und `/dev/nsd1` entsteht
nie.

### Lösung: `/init` mountet `devtmpfs` selbst

Unsere Mini-Shell `nsh` ist zugleich `/init`. Sie mountet die Pseudodateisysteme
jetzt von Hand, bevor sie den SD-Mount versucht:

```c
SC5(SYS_mount, "proc",     "/proc", "proc",     0, 0);
SC5(SYS_mount, "devtmpfs", "/dev",  "devtmpfs", 0, 0);   /* <- neu */
mount_sd();
```

Schon offene Standard-Dateideskriptoren (0/1/2, die auf die Konsole zeigen)
bleiben dabei gültig – `devtmpfs` legt sich *über* das vorhandene `/dev`, ohne
die offenen Dateien zu stören.

### Ergebnis 4 (Teilerfolg – und ein neues Rätsel)

`ls /dev` zeigte nach dem Fix die Zeichengeräte (`null`, `zero`, `tty` …). Aber
die **Blockgeräte** `nsd`/`nsd1` tauchten trotzdem nicht auf. Eine Diagnose war
nötig – und die führte erst zu zwei weiteren, völlig anderen Ursachen.

---

## 25.6 Problem 5a – Eine defekte SD-Karte, getarnt als Kernel-Bug

### Symptom: illegal-instruction-Trap beim Kernelstart

Bei manchen Bootversuchen starb der Kernel ganz früh mit einem sauberen
M-Mode-Trap aus dem Bootloader:

```
[M-TRAP] illegal instruction  mepc=0x8037FEF8  mtval=0xCCCCCCCC
```

`mtval` ist der Befehl, über den die CPU gestolpert ist. `0xCCCCCCCC` ist kein
gültiger RISC-V-Befehl – es ist **Füllmuster**. Der Kernel hatte an dieser
Adresse also gar keinen echten Code; dort stand Müll.

### Analyse: Erst der Verdacht auf den Loader …

Der erste Verdacht fiel auf den **Bootloader** `boot_sd.c`, der den Kernel von der
Karte in den SDRAM schaufelt (siehe nächster Abschnitt). Um das zu prüfen, bekam
der Loader eine **Prüfsumme** über das geladene Image eingebaut. Sie blieb aber
hartnäckig falsch, und der Fortschrittsbalken (ein Punkt je 512 KB) hörte bei
rund 1,5 MB auf – das Laden brach vorzeitig ab.

### … dann der Beweis am PC

Die entscheidende Messung war nicht auf dem Board, sondern am PC. Ein direkter
Lesezugriff auf die verdächtige Stelle der Kartendatei:

```
$ dd if=IMAGE bs=1 skip=$((0x380000)) count=16 | xxd
dd: error reading 'IMAGE': Input/output error
```

**Input/output error.** Die Karte selbst konnte den Bereich physisch nicht lesen.
Ein früherer `md5sum`-„Treffer" war eine Täuschung gewesen: Linux hatte die Datei
noch im **Page-Cache** und gab die zwischengespeicherte Version zurück, nicht den
echten Flash-Inhalt.

### Lösung 5a: andere Karte

Mit einer anderen microSD (der 7,3-GB-Karte mit Label `NANOSD`) stimmte die
Prüfsumme auf Anhieb und es gab keinen Trap mehr. Lehre fürs Verifizieren:

> **Nie dem Page-Cache trauen.** Vor einem `md5sum`/`xxd` der Karte immer erst
> `umount` + erneut `mount`, damit die Daten vom physischen Flash kommen. Und
> `iflag=direct` hilft hier nicht – bei VFAT liefert direkt-I/O 0 Bytes.

---

## 25.7 Problem 5b – Der DQM-Byte-Schreib-Bug im Loader

Dieser Bug war real, auch wenn Problem 5a ihn zwischendurch überlagerte. Er ist
wichtig, weil er zeigt, wie eng Hardware und Software hier verzahnt sind.

### Analyse: byteweise Schreibzugriffe ins SDRAM sind marginal

Der Loader schrieb den Kernel ursprünglich **byteweise** in den SDRAM. Ein
einzelner Byte-Schreibzugriff läuft beim SDR-SDRAM über den **DQM-maskierten**
Pfad: Es wird ein volles Wort übertragen, und die DQM-Leitungen blenden die drei
nicht gemeinten Bytes aus. Dieser Pfad ist am GW2AR-Die bei 40,5 MHz **marginal**
– gelegentlich kippt ein Byte. Ein gekipptes Byte im Kernel-Image ist genau der
`0xCC`-artige Müll, über den die CPU dann trappt.

### Lösung 5b: wortweise, ausgerichtet schreiben

Statt vier einzelner Byte-Schreibzugriffe setzt der Loader jetzt vier Bytes zu
einem 32-Bit-Wort zusammen und schreibt es **wortausgerichtet** (alle vier
Byte-Enables aktiv, DQM = 0 – der sichere Vollwort-Pfad):

```c
static void sd_read_word(unsigned blk, volatile unsigned *dst){
    SD_BLK=blk; SD_CTRL=2u; while(SD_CTRL&1u){}
    SD_PTR=0;
    for(int i=0;i<128;i++){
        unsigned b0=SD_BUF, b1=SD_BUF, b2=SD_BUF, b3=SD_BUF;
        dst[i] = b0 | (b1<<8) | (b2<<16) | (b3<<24);   /* ein Vollwort */
    }
}
```

Zusätzlich druckt der Loader jetzt beim Boot eine Prüfsumme als
Transfer-Kontrolle:

```
Pruefsumme sum=0xDE2CA3F8 xor=0x8C63C072 @380000=0x00892703
```

Dieselbe Summe lässt sich am PC über dieselbe `IMAGE`-Datei nachrechnen; stimmen
die Werte überein, war der Transfer von der Karte in den SDRAM byte-genau.

---

## 25.8 Problem 5c – `devtmpfs` ist voll: die eigentliche Ursache

Jetzt zum Kern des Mount-Rätsels aus Abschnitt 25.5. Die entscheidende Information
lieferte eine Diagnose-Ausgabe, die ich vorübergehend in das `mount`-Kommando der
Shell einbaute: die **rohen Rückgabewerte** der beiden Syscalls `mknod` und
`mount`.

### Symptom: die beiden Fehlernummern

```
[diag] mknod=-28 mount=-2
mount: SD nicht verfuegbar (keine Karte / kein /dev/nsd1?)
```

- `mknod = -28` → **`-ENOSPC`**, „kein Platz mehr".
- `mount = -2` → **`-ENOENT`**, „gibt es nicht" (weil `/dev/nsd1` ja fehlt).

Warum „kein Platz"? Ein Blick in `/proc/mounts`:

```
devtmpfs /dev devtmpfs rw,relatime,size=1348k,nr_inodes=337,mode=755 0 0
```

### Analyse: 256 + 256 Legacy-PTY-Knoten fressen alle Inodes

`devtmpfs` dimensioniert sich nach dem RAM. Bei 8 MB bekommt es nur **337
Inodes**. Das klingt wenig, reicht aber für eine Handvoll Geräteknoten. Doch
`rv32_defconfig` hat `CONFIG_LEGACY_PTYS=y`, und das legt beim Boot **statisch
256 `/dev/ptyXX`- und 256 `/dev/ttyXX`-Knoten** an. Diese über 500 Knoten
sprengen die 337 Inodes sofort.

```mermaid
flowchart TD
    PTY["CONFIG_LEGACY_PTYS=y"] --> N["256 ptyXX + 256 ttyXX Knoten"]
    N --> FULL["devtmpfs voll · nr_inodes=337 erschöpft"]
    FULL --> K["Kernel kann /dev/nsd1 nicht anlegen"]
    FULL --> M["mknod aus nsh scheitert · -ENOSPC"]
    K --> FAIL["mount scheitert · -ENOENT"]
    M --> FAIL
```

Das erklärt **alles** auf einmal: Weil `devtmpfs` schon beim PTY-Flut voll ist,
kann weder der Kernel automatisch noch unser Userland-`mknod` den Blockknoten
`/dev/nsd1` anlegen. Darum fehlte er die ganze Zeit – und der Mount hatte nie
eine Chance.

### Lösung 5c: Legacy-PTYs abschalten

Wir brauchen keine PTYs: Unsere Konsole ist `hvc0` über SBI, kein Terminal-Paar.
Ein einziger Schalter in `kernel-fragment.config`:

```
# Legacy-PTYs AUS: sie legen 256+256 statische /dev/pty*- und /dev/tty*-Knoten an
# und verbrauchen damit ALLE Inodes der winzigen devtmpfs (nr_inodes=337) -> der
# SD-Blockknoten /dev/nsd1 kann dann NICHT mehr angelegt werden (mknod -ENOSPC).
# CONFIG_LEGACY_PTYS is not set
```

(`CONFIG_UNIX98_PTYS` darf bleiben – moderne PTYs werden dynamisch über `/dev/ptmx`
erzeugt und legen keine statischen Knoten an.)

Nebenbei macht das die `mknod`-Krücke in `nsh` überflüssig: Sobald `devtmpfs`
wieder Platz hat, legt der Kernel `/dev/nsd1` beim Boot selbst an. Die Funktion
`make_nsd_node()` bleibt trotzdem als Gürtel-und-Hosenträger stehen – sie liefert
dann einfach `-EEXIST`, was wir ignorieren.

### Ergebnis 5c

Nach dem Rebuild zeigt derselbe Diagnose-Print ein ganz anderes Bild:

```
[diag] mknod=-17 mount=-16
SD-Karte ist bereits unter /mnt gemountet.
```

- `mknod = -17` → **`-EEXIST`**: Der Knoten existiert schon – `devtmpfs` hat ihn
  beim Boot angelegt. Genau so soll es sein.
- `mount = -16` → **`-EBUSY`**: Schon gemountet – nämlich automatisch beim Boot.

Und `/proc/mounts` bestätigt es:

```
/dev/nsd1 /mnt vfat rw,relatime,fmask=0022,dmask=0022,codepage=437,iocharset=iso8859-1,shortname=mixed,errors=remount-ro 0 0
```

Die microSD ist als **VFAT** unter `/mnt` eingehängt.

---

## 25.9 Ergebnis: echte Persistenz, am PC gegengelesen

Zuerst der Blick auf die Karte aus Linux heraus – dort liegen die Dateien, die der
Bootloader selbst liest:

```
nanosipeed:/# ls /mnt
IMAGE  BOARD.DTB
```

Jetzt der eigentliche Beweis. Eine Datei schreiben, sichern, zurücklesen:

```
nanosipeed:/# echo PERSISTENZ-TEST-0xCAFE > /mnt/beweis.txt
nanosipeed:/# sync
nanosipeed:/# cat /mnt/beweis.txt
PERSISTENZ-TEST-0xCAFE
nanosipeed:/# ls /mnt
IMAGE  BOARD.DTB  beweis.txt
```

Das allein könnte noch der Page-Cache sein (wir haben aus 25.6 gelernt!). Also am
Board sauber aushängen – das erzwingt das Zurückschreiben auf den Flash –, die
Karte in den PC stecken und dort nachsehen:

```
nanosipeed:/# sync
nanosipeed:/# umount
/mnt ausgehaengt.
```

Am PC:

```
$ cat /run/media/$USER/NANOSD/beweis.txt
PERSISTENZ-TEST-0xCAFE
```

Eine Datei, die **Linux auf unserem selbst gebauten RISC-V-Kern** über **unseren
eigenen Blocktreiber** und den VFAT-Treiber geschrieben hat, liegt physisch auf
der microSD und ist an einem gewöhnlichen PC lesbar. Punkt 1 ist erreicht.

Die Zeile `FAT-fs (nsd1): Volume was not properly unmounted` beim Remount ist
übrigens harmlos – sie rührt vom automatischen rw-Mount beim Boot her, der vor
einem Power-Cycle nicht sauber ausgehängt wurde. Ein `umount` vor dem Ziehen
beseitigt sie.

---

## 25.10 Schritt für Schritt nachbauen

Alles, was dieses Kapitel braucht, steckt im Kernel-Image und auf der Karte – der
Bitstream bleibt unverändert. So stellt man es nach:

1. **Kernel bauen** (erzeugt `Image` + `eigenkern.dtb` mit mmc-Knoten):
   ```bash
   cd linux
   ./build-kernel.sh
   ```
2. **Image und Device-Tree auf die microSD** (Kartenleser am PC, Dateinamen
   **genau** `IMAGE` und `BOARD.DTB`):
   ```bash
   cp linux-6.6.52/arch/riscv/boot/Image  /run/media/$USER/NANOSD/IMAGE
   cp eigenkern.dtb                       /run/media/$USER/NANOSD/BOARD.DTB
   ```
3. **Physisch verifizieren** (nicht dem Cache trauen!):
   ```bash
   sync && udisksctl unmount -b /dev/sda1
   udisksctl mount   -b /dev/sda1
   md5sum linux-6.6.52/arch/riscv/boot/Image /run/media/$USER/NANOSD/IMAGE
   ```
   Beide Summen müssen gleich sein. Danach sauber aushängen und die Karte ins
   Board stecken.
4. **Power-Cycle**, dann die Konsole mitschneiden und die Shell fernsteuern:
   ```bash
   cd tools
   ./serial_cap.py 60 boot.log           # Boot mitschneiden
   ./serial_shell.py "mount" "ls /mnt"   # Mount prüfen
   ```
5. **Persistenz zeigen:**
   ```bash
   ./serial_shell.py "echo hallo-welt > /mnt/notiz.txt" "sync" "umount"
   # Karte in den PC, dann:  cat /run/media/$USER/NANOSD/notiz.txt
   ```

---

## 25.11 Was dieses Kapitel gelehrt hat

| # | Falle | Warum sie täuschte | Fix |
|---|-------|--------------------|-----|
| 1 | Treiberdesign | — (sauber) | PIO + `BLK_MQ_F_BLOCKING`, DT-Knoten |
| 2 | `BLOCK=y`-Lawine | still deaktivierte Erben kamen zurück | Erben hart `is not set` |
| 3 | OOM bei `pty_init` | alter Ballast, erst mit FS tödlich | KVM/IOMMU/CGROUPS raus |
| 4 | kein `/dev` | `DEVTMPFS_MOUNT` wirkt nicht bei initramfs | `/init` mountet `devtmpfs` |
| 5a | Kernel-Trap `0xCC` | Page-Cache verbarg defekte Karte | andere Karte, Cache umgehen |
| 5b | gekippte Bytes | byteweiser DQM-Pfad marginal | wortweise, ausgerichtet laden |
| 5c | `mount` scheitert | PTY-Flut füllte `devtmpfs` | `LEGACY_PTYS` aus |

Die wichtigste Lehre steht in der Spalte „Warum sie täuschte": Fünf von sechs
Fallen gaben sich als etwas anderes aus, als sie waren. Ein Kernel-Trap, der wie
ein CPU-Bug aussah, war eine defekte Karte. Ein fehlgeschlagener Mount, der wie
ein Treiberproblem aussah, war eine Kernel-Option 500 Knoten entfernt. Die
Methode, die jedes Mal ans Ziel führte, war immer dieselbe: **die rohe
Fehlernummer sichtbar machen** (`[diag] mknod=-28 mount=-2`) und **nie dem
Cache trauen** (am PC physisch gegenlesen). Keine Vermutung ohne Messung.

Im [nächsten Kapitel](24-tempo-tlb-takt.md) ging es um Tempo; von hier aus geht
der Weg weiter zum Ausbau des Userlands und – als großes eigenes Projekt – zum
Netzwerk.
