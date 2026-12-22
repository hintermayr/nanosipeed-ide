# NPU Studio

Eine kleine Desktop-IDE für den INT8-NPU-Beschleuniger auf dem Tang Nano 20K. Sie bündelt
den ganzen Weg aus [Kapitel S16](../../04-eigener-mmu-kern/doku/S16-npu-tflite-board.md) an
einem Ort:

1. **Modell** – ein INT8-quantisiertes TensorFlow-Lite-Modell einlesen, die NPU-Parameter
   (M0, shift, Output-Zero-Point, Bias, 4er-gepackte Gewichte) extrahieren und als
   C-Header exportieren, den der Board-Code direkt mit `npu.h` benutzt.
2. **Flashen & Deploy** – den Bitstream per `openFPGALoader` ins SRAM oder den Flash
   bringen; Firmware/Kernel/DTB per Seriell→SD (`sdput.py`) auf die Karte schieben.
3. **Konsole** – ein serielles Terminal zum Board (pyserial).
4. **NPU-Info** – die Registerkarte als Referenz plus live aus dem seriellen Strom geparste
   NPU-/Inferenzzeilen (`logits=`, `argmax=`, `[NPU]`, `[PROF]`).

## Starten

```bash
python3 npu_studio.py
```

Es wird nur **tkinter** (Python-Standardbibliothek) zwingend gebraucht. Alles andere ist
optional und wird, wenn es fehlt, sauber deaktiviert – die Statuszeile unten zeigt, was da
ist:

| Funktion | braucht | ohne … |
|---|---|---|
| `.tflite` lesen / Mini-CNN trainieren | `tensorflow` (oder `tflite-runtime`) | Modell-Tab zeigt „kein Backend"; Quant-/Export-Rechnung läuft trotzdem (numpy) |
| Konsole / Seriell→SD-Deploy | `pyserial` | Terminal deaktiviert |
| Bitstream flashen | `openFPGALoader` im Pfad | Pfadfeld anpassen |

Installation der optionalen Teile (nur wenn gewünscht):

```bash
pip install pyserial            # Konsole + Deploy
pip install tensorflow          # echtes Modell trainieren/quantisieren
```

## Der Modell-Workflow im Detail

`quantize.py` ist das Rechen-Herz und **ohne GUI/TensorFlow importierbar**. Es enthält die
bit-genaue TFLite/gemmlowp-Requantisierung (`srdhm`/`rdbpot`/`mbqm`/`requant`, identisch zu
`npu_requant.v` und `gen_cnn.py`) sowie `quantize_multiplier(M)` (TFLites float→Fixpunkt).

```bash
# CLI ohne GUI:
python3 quantize.py model.tflite npu_model.h
```

Der erzeugte Header legt pro Schicht ab: `L<i>_M0`, `L<i>_SHIFT`, `L<i>_OUTZP`,
`L<i>_W[out][len/4]` (4er-gepackte INT8 wie `npu_pack4`) und `L<i>_BIAS[out]`. Der
Board-Code ruft damit `npu_cell()` / `npu_run_batch()` aus `../npu.h` auf – das `im2col`
und die Schicht-Schleife bleiben beim RISC-V-Kern (der NPU rechnet je Aufruf **ein**
Punktprodukt).

## Ehrlicher Stand

- Quant-Mathematik, Export und Treiber sind **simulativ bit-genau** bewiesen
  (MLP/Conv/voll-CNN-Co-Sim).
- Ein **echtes trainiertes `.tflite`** und der **Lauf auf der Hardware** sind noch nicht
  validiert (TensorFlow ist hier nicht installiert; der Board-Schritt steht aus).
- **Flächen-Haken:** NPU + Forwarding-Pipeline-Kern passen zusammen nicht auf den GW2AR-18
  (LUT4 93 %). Für einen Board-Build mit NPU den Interlock-Kern nehmen oder den SoC
  verschlanken. Details in S16.
- Das `npu?`-Debugkommando im NPU-Info-Tab wird von der **Monitor-Firmware**
  `../../06_eigener_kern_doppelter_takt/npu_mon.c` beantwortet: `npu?` liest die
  NPU-Register aus, `npu!` macht einen HW-Selbsttest (bekanntes Punktprodukt). Der
  passende Bitstream entsteht mit `build_npu_mon.sh` (Top `soc_npu_board` = minimaler
  Kern + UART + CLINT/PLIC + NPU). **Konsole dafür auf 115200 Baud** stellen (dieser
  kleine Board-Top taktet mit 27 MHz, UART_DIV 234). Ohne diese Firmware zeigt die
  Ansicht nur die ohnehin ausgegebenen Zeilen.

## Dateien

- `npu_studio.py` – die Tkinter-IDE (vier Tabs, Thread-sichere UI über eine Queue-Pumpe).
- `quantize.py` – TFLite-INT8 → NPU-Parameter → C-Header, bit-genau; auch als CLI.
