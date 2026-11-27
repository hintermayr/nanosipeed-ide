# Vertiefung V3 – SDRAM-Timing im Detail

[Kapitel 13](13-sdram.md) hat das SDRAM-Prinzip erklärt. Hier schauen wir uns die
**Kommando-Sequenzen Takt für Takt** an – so versteht man, warum ein SDRAM-Zugriff
viele Takte dauert und wo die Timing-Parameter herkommen.

## V3.1 Die Timing-Parameter

Ein SDRAM schreibt bestimmte **Mindestwartezeiten** zwischen Kommandos vor
(in Takten, bei unserem Controller parametrierbar):

| Parameter | Bedeutung | typisch |
|-----------|-----------|---------|
| `T_RCD` | ACTIVE → READ/WRITE (Zeile öffnen) | 2–3 Takte |
| `CL` | CAS-Latenz: READ → Daten da | 2–3 Takte |
| `T_RP` | PRECHARGE → nächstes ACTIVE (Zeile schließen) | 2–3 Takte |
| `T_RFC` | AUTO REFRESH-Dauer | 4+ Takte |
| `REF_INTERVAL` | Abstand zwischen Refreshes | ~7,8 µs |

Hält der Controller diese Zeiten nicht ein, liefert das SDRAM Müll. Darum zählt der
Controller in jedem Zustand die passende Zahl Takte ab.

## V3.2 Ein Lesezugriff Takt für Takt

Ein einzelnes Wort lesen (Closed-Page mit Auto-Precharge):

```
   Takt  Kommando         was passiert
   ────  ───────────────  ────────────────────────────────────────
   1     ACTIVE (Zeile)   Bank+Zeile öffnen; dann T_RCD warten
   2     NOP              (T_RCD)
   3     READ (Spalte)    Spalte + Auto-Precharge-Flag (A10=1); CL warten
   4     NOP              (CL)
   5     —                Daten erscheinen auf dq → rdata, ready=1
   6..   (Precharge läuft automatisch, T_RP)
```

📐 **Diagramm – Timing eines Lesezugriffs (CL=2, T_RCD=2):**

```
   clk     ┌─┐┌─┐┌─┐┌─┐┌─┐┌─┐
   cmd     ACT  NOP  RD   NOP  --   --
   dq      ────────────────⟨DATA⟩──    ← CL=2 Takte nach RD
   ready   ________________▔▔▔▔____
```

Man sieht: Zwischen „Zeile öffnen" und „Daten da" liegen mehrere Takte. Bei 27 MHz
(≈37 ns/Takt) dauert ein einzelner Lesezugriff also grob 150–250 ns – viel länger
als ein BRAM-Zugriff (1 Takt). Darum ist SDRAM „langsam" und ein Cache so wertvoll.

## V3.3 Ein Schreibzugriff mit DQM

Beim Schreiben werden die Daten *gleichzeitig* mit dem WRITE-Kommando angelegt,
und die **DQM-Masken** entscheiden, welche Bytes wirklich geschrieben werden
([Kapitel 13](13-sdram.md)):

```
   Takt  Kommando   dq        dqm      Wirkung
   ────  ─────────  ────────  ───────  ─────────────────────────
   1     ACTIVE     –         1111     Zeile öffnen (T_RCD)
   3     WRITE      ⟨DATA⟩    ~wstrb   nur freigegebene Bytes schreiben
   4..   —          –         –        Auto-Precharge (T_RP)
```

Für einen `sb` (ein Byte) wäre `wstrb=0001` → `dqm=1110`: nur Byte 0 wird
geschrieben, die anderen drei bleiben unberührt. So setzt der 32-Bit-Controller
byte-genaue Schreibzugriffe um, **ohne** vorher lesen zu müssen.

## V3.4 Die Init-Sequenz Takt für Takt

Nach dem Einschalten braucht SDRAM eine feste Aufwärmsequenz, sonst arbeitet es
nicht:

```
   Phase               Kommando        Dauer
   ──────────────────  ──────────────  ──────────────
   Power-up-Warten     NOP             ~100 µs
   alle Zeilen zu      PRECHARGE ALL   T_RP
   auffrischen (8×)    AUTO REFRESH     8 × T_RFC
   Modus einstellen    MODE REG SET    T_MRD
   → betriebsbereit    IDLE
```

Das **Mode Register** stellt u. a. die CAS-Latenz und die Burst-Länge ein (bei uns:
Burst-Länge 1, da wir Wort für Wort zugreifen). Unser Controller fährt diese Sequenz
in der Init-FSM (`S_INIT0 … S_WMRS`).

## V3.5 Refresh – der ständige Zwischenruf

Alle ~7,8 µs muss ein AUTO REFRESH eingeschoben werden, auch mitten im Betrieb
([Kapitel 13](13-sdram.md)). Der Controller führt dafür einen **Refresh-Timer**:

```
   ref_timer läuft runter ─────────────────► 0
                                              │ ref_due = 1
   im nächsten IDLE: AUTO REFRESH einschieben (T_RFC), Timer neu laden
```

Ein wartender Nutzerzugriff wird dafür kurz zurückgestellt – Datenerhalt hat
Vorrang. Bei ~7,8 µs Abstand und ~37 ns/Takt ist das etwa alle 210 Takte ein
Refresh; der Verlust an Bandbreite ist gering, aber zwingend.

## V3.6 Der 32↔16-Vergleich (warum der 32-Bit-Controller besser ist)

Der erste Controller (M7) war 16 Bit breit. Ein 32-Bit-CPU-Zugriff brauchte dann
**zwei** SDRAM-Zugriffe (untere + obere Hälfte) – und byte-genaues Schreiben sogar
ein **Read-Modify-Write** (erst lesen, Byte ändern, zurückschreiben = bis zu vier
Zugriffe). Der 32-Bit-Controller (M9b.2) macht aus einem CPU-Zugriff **genau einen**
SDRAM-Zugriff und erledigt byte-genaues Schreiben per DQM in einem Rutsch. Das
halbiert bis viertelt die Zugriffszeit – ein großer Gewinn, der nebenbei die Logik
vereinfacht (die 32↔16-Brücke entfällt komplett).

## V3.7 Zusammenfassung

- SDRAM-Timing besteht aus **Mindestwartezeiten** (T_RCD, CL, T_RP, T_RFC); der
  Controller zählt sie pro Zustand ab.
- Ein **Lesezugriff** dauert mehrere Takte (ACTIVE → T_RCD → READ → CL → Daten).
- **Schreiben** nutzt **DQM** für byte-genaue Zugriffe – ohne vorheriges Lesen.
- Die **Init-Sequenz** (Precharge, 8× Refresh, Mode Register) ist Pflicht.
- **Refresh** alle ~7,8 µs ist zwingend und hat Vorrang.
- Der **32-Bit-Controller** spart gegenüber 16 Bit die Hälfte bis drei Viertel der
  Zugriffe (und die Brücke).

---

*Weiter mit [Vertiefung V4 – Ein SBI-Aufruf Takt für Takt](V4-sbi-aufruf-detail.md).*
