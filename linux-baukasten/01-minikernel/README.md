# Variante D – Mini-Kernel (läuft sofort, Eigencode)

Ein winziger **kooperativer Multitasking-Kernel** für den vorhandenen RISC-V-SoC
(PicoRV32, RV32I) auf dem Tang Nano 20K. **Kein Linux** – aber ein echter,
vollständiger kleiner Kernel, der in die BRAM passt und ohne zusätzliche Hardware
läuft. Komplett eigener Code, auf dem echten PicoRV32 (iverilog-Sim) verifiziert.

## Was drin ist

| Datei | Zweck |
|-------|-------|
| `start.S` | Reset-Einstieg: Stackpointer, `.bss` nullen, `kmain()` |
| `ctx.S` | Kontextwechsel (sichert `ra` + `s0..s11`, tauscht `sp`) |
| `kernel.c` | Scheduler (Round-Robin), `yield()`, `k_sleep_ms()`, 3 Demo-Tasks |
| `link.ld` | Linker-Script (RAM ab 0, 32 KiB) |
| `build.sh` | baut `firmware.hex` für das Board |
| `sim.sh` + `tb_soc.v` | SoC-Simulation auf echtem PicoRV32 |
| `bin2hex.py` | `.bin` → Wort-Hex für `$readmemh` |

## Demo-Tasks

- **A** – blinkt LED0, meldet `[A] blink` (alle 200 ms)
- **B** – Lauflicht LED1..LED3, `[B] run` (alle 120 ms)
- **C** – Zähler über UART, `[C] tick N` (alle 300 ms)

Die unterschiedlichen Intervalle zeigen, dass die Tasks wirklich unabhängig
laufen und kooperativ (über `k_sleep_ms` → `yield`) die CPU abgeben.

## Bauen & aufs Board

```bash
./build.sh          # erzeugt firmware.hex
```

Dann in der NanoSipeed-IDE den **generischen SoC** (soc_top) bauen und diese
`firmware.hex` verwenden; UART mit 115200 Baud (Pin 69) für die Task-Ausgabe,
LEDs zeigen Blink/Lauflicht. Der Kernel belegt nur ~5,3 KB (Code + 4 Task-Stacks),
die **Standard-RAM-Größe 4096 Wörter (16 KiB) reicht** also problemlos.

> **Schneller Weg:** Der Mini-Kernel ist auch direkt in der IDE als Firmware
> **„Mini-Kernel (Multitasking, kooperativ)"** wählbar (generischer SoC) – dann
> genügt „Firmware compilieren" → „SoC bauen" → „Flash". Dieselbe Quelle liegt
> hier als eigenständiges, simulierbares Projekt.

## Selbst simulieren (echter PicoRV32)

```bash
./sim.sh
```

Baut den Kernel mit kleiner Zeitkonstante (`-DMS_TICKS=100`, damit die Sim nicht
Millionen Takte braucht) und lässt ihn in `tb_soc.v` auf dem echten
`picorv32.v`-Kern laufen. Erwartete Ausgabe – A/B/C sauber verschränkt:

```
NanoSipeed Mini-Kernel (kooperativ) auf PicoRV32
[A] blink
[B] run
[C] tick 0
[B] run
[A] blink
...
```

## Wie der Kontextwechsel funktioniert

`yield()` schaltet per Round-Robin zum nächsten Task und ruft `ctx_switch()`
(ctx.S) auf. Dort werden nur die **aufrufer-erhaltenen** Register (`ra`,
`s0..s11`) auf den Stack des alten Tasks gelegt, der `sp` gespeichert, auf den
`sp` des neuen Tasks umgeschaltet und dessen Register restauriert – das `ret`
springt in den neuen Task. Ein neu angelegter Task bekommt einen „gefälschten"
Startkontext (`ra` = Task-Einsprung, `s*` = 0), sodass der erste Wechsel sauber
in seine Funktion springt.

## Grenzen / Ausbau

- **Kooperativ**: ein Task, der nie `yield()`/`k_sleep_ms()` ruft, blockiert alle
  anderen. Für **preemptives** Scheduling kann der SoC mit PicoRV32s eigenem
  Timer-IRQ (`ENABLE_IRQ=1`) gebaut werden; der IRQ-Handler ruft dann `yield()`.
  (Erfordert eine SoC-Variante mit aktiviertem IRQ – nicht im Standard-soc_top.)
- Keine Speicherverwaltung/Schutz (kein MMU im PicoRV32).
- Für **echtes Linux** siehe die Schwester-Varianten im Baukasten
  (`../02-buildkit`, `../03-vexriscv`, `../04-eigener-mmu-kern`).
