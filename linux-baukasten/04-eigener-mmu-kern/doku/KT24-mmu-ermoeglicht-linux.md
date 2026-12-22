# KT24 – Wie die MMU Linux ermöglicht

Unsere NPU läuft auch bare-metal – aber der eigentliche Reiz ist, sie *unter Linux* zu
benutzen ([T6](T6-modell-aufs-board.md), `/dev/mem`). Linux wiederum gibt es nur, weil der
Kern eine **MMU** hat. Dieser Anhang erklärt, warum virtueller Speicher die Voraussetzung für
ein Betriebssystem ist – und was Sv32 ([T3.9](T3-prozessor-architektur.md)) dafür leistet.

## KT24.1 – Das Problem ohne MMU

Ohne Speicherverwaltung sehen alle Programme **dieselben** physischen Adressen. Daraus folgt:

- Ein Programm kann (versehentlich oder böswillig) den Speicher eines anderen überschreiben.
- Zwei Programme können nicht beide „ihre" Adresse `0x1000` haben.
- Der Kernel hat keinen Schutz vor Anwendungen.

Ein Mehrprozess-Betriebssystem wie Linux ist so nicht baubar. Die MMU löst das durch
**virtuellen Speicher**: Jeder Prozess bekommt seinen *eigenen* Adressraum, der erst durch
Übersetzung auf echten physischen Speicher abgebildet wird.

## KT24.2 – Virtuell vs. physisch

```mermaid
flowchart LR
  subgraph P1["Prozess A (eigener Adressraum)"]
    VA1["virtuelle 0x1000"]
  end
  subgraph P2["Prozess B (eigener Adressraum)"]
    VA2["virtuelle 0x1000"]
  end
  VA1 -->|MMU/satp_A| PA1["physisch 0x8020_0000"]
  VA2 -->|MMU/satp_B| PA2["physisch 0x8041_0000"]
```

Beide Prozesse benutzen „Adresse `0x1000`", aber die MMU bildet sie über **verschiedene
Seitentabellen** (verschiedene `satp`) auf **verschiedenen** physischen Speicher ab. Sie können
sich nicht in die Quere kommen – das ist **Isolation**.

## KT24.3 – Der Seitentabellen-Wechsel beim Kontextwechsel

Wenn Linux von Prozess A zu B umschaltet, lädt es einfach ein anderes `satp` (die Wurzel von
Bs Seitentabelle). Ab dem nächsten Befehl übersetzt die MMU durch Bs Tabellen – Bs Adressraum
ist aktiv. Der TLB ([T3.2](T3-prozessor-architektur.md)) wird dabei (teilweise) geleert, damit
keine alten Übersetzungen von A hängenbleiben. So entsteht die Illusion, jeder Prozess hätte
den Rechner für sich.

## KT24.4 – Seiten-Rechte und Schutz

Jeder Seitentabellen-Eintrag (PTE) trägt neben der physischen Adresse **Rechte-Bits**:

| Bit | Bedeutung |
|---|---|
| `V` | gültig (Eintrag benutzbar) |
| `R`/`W`/`X` | lesbar / schreibbar / ausführbar |
| `U` | im User-Mode zugänglich |
| `A`/`D` | accessed / dirty (für Paging) |

Versucht ein Programm, auf eine Seite ohne passendes Recht zuzugreifen (z. B. in nur-lesbaren
Code schreiben), löst die MMU einen **Page-Fault** aus – eine präzise Exception
([T3.8](T3-prozessor-architektur.md)), die der Kernel behandelt. Das ist der Mechanismus hinter
„Segmentation fault" und hinter dem Nachladen ausgelagerter Seiten.

## KT24.5 – Demand Paging und `mmap`

Die MMU erlaubt es, Seiten **erst bei Bedarf** einzurichten. Ein `mmap` legt zunächst nur einen
Eintrag „diese virtuelle Region gehört Datei X" an; erst beim ersten Zugriff lädt ein
Page-Fault die echten Daten. Genau dieser `mmap`-Mechanismus macht die NPU unter Linux
sichtbar:

```c
uintptr_t base = (uintptr_t)mmap(NULL, 0x1000, PROT_READ|PROT_WRITE,
                                 MAP_SHARED, fd, 0x0200E000);
```

Hier wird die **physische** MMIO-Region der NPU (`0x0200E000`) in den virtuellen Adressraum des
Programms eingeblendet. Die MMU übersetzt dann die Zugriffe des Treibers auf die echten
NPU-Register. Ohne MMU gäbe es dieses saubere „Peripherie in den Prozess einblenden" nicht.

## KT24.6 – Warum Sv32 für dieses Projekt reicht

Sv32 adressiert 4 GiB virtuell mit 4-KiB-Seiten (und 4-MiB-Superpages), zweistufig
([T3.9](T3-prozessor-architektur.md)). Unser Board hat 8 MiB SDRAM – Sv32 ist also mehr als
genug. Größere Systeme nutzen Sv39/Sv48 (mehr Ebenen, mehr Adressraum), aber für einen
32-Bit-Linux-Rechner mit wenigen MiB RAM ist Sv32 die passende, schlanke Wahl. Mehr Ebenen
hätten nur mehr Logik und langsamere Walks gebracht, ohne Nutzen.

> 🦣 **Die Lehre dieses Anhangs.** Die MMU ist nicht Beiwerk, sondern das Fundament eines
> Betriebssystems: Sie gibt jedem Prozess einen isolierten Adressraum, schützt Speicher über
> Rechte-Bits und erlaubt es, Peripherie (wie die NPU) per `mmap` sauber einzublenden. Ohne sie
> gäbe es kein Linux auf dem Board – und damit kein „NPU unter Linux".
