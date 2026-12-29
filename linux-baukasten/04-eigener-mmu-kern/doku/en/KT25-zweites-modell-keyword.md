# KT25 – A Second Model: Keyword Spotting

MNIST is the classic – but the NPU can do more. This appendix sketches a second,
realistic mini-project: **keyword spotting** ("yes"/"no"/rest from the microphone). It shows
that the same path (TF → INT8 → NPU) also carries for audio, and repeats the design rules on
a new example.

## KT25.1 – The problem

A small device is to react to a few voice commands, without cloud, in real time. That is
the prime example for **TFLite-Micro** – and exactly the size class a small NPU is
made for. Task: 1 second of audio → class from `{yes, no, unknown, silence}`.

## KT25.2 – From audio to an "image": MFCC

Raw audio (16,000 samples/s) is unsuitable for a CNN. You transform it into a
**spectrogram** or **MFCC** (Mel-Frequency Cepstral Coefficients) – a 2D map
"time × frequency" that looks like a small grayscale image:

```
Frequenz ↑   (ein MFCC-"Bild", z.B. 49×10)
  hoch | . . @ @ . . . . . .
       | . @ @ @ @ . . . . .
  tief | @ @ @ . . @ @ @ . .
       +------------------- Zeit →
```

With that, the audio problem is reduced to an **image classification problem** – and our
CNN knowledge from [T1](T1-modell-erstellen.md)/[KT4](KT4-faltung-im-detail.md) applies one to one.
The MFCC computation (FFT, mel filter, log, DCT) is done once per window by the CPU; it is not a
dot product and therefore not an NPU job.

## KT25.3 – The model (designed to be NPU-friendly)

```python
model = tf.keras.Sequential([
    tf.keras.layers.Input((49, 10, 1)),                 # MFCC-"Bild"
    tf.keras.layers.Conv2D(8, 3, strides=2, padding="same", activation="relu"),
    tf.keras.layers.Conv2D(16, 3, strides=2, padding="same", activation="relu"),
    tf.keras.layers.Flatten(),
    tf.keras.layers.Dense(4),                            # 4 Klassen
])
```

The same rules as in [T1.11](T1-modell-erstellen.md): only `Conv2D`/`Dense`, only ReLU, kept
small. About 5,000 weights – fits on-chip, ideal for the NPU.

## KT25.4 – The path is identical

From here on **nothing** changes compared to MNIST:

```mermaid
flowchart LR
  A["Audio → MFCC<br/>(CPU, once)"] --> B["INT8 quantization<br/>(TFLite, T2)"]
  B --> C["Pull parameters<br/>(quantize.py, T6)"]
  C --> D["Orchestration<br/>Conv/ReLU/Pool/FC/Argmax (T5)"]
  D --> E["NPU computes dot products<br/>(T4)"]
```

The same driver (`npu.h`), the same quantization, the same co-sim infrastructure. Only the
input is an MFCC image instead of a pixel image, and there are 4 classes instead of 10. **That is the
proof that the Volume-4 path is general** – not tailored to MNIST.

## KT25.5 – Real-time loop on the board

```c
for (;;) {
    audio_capture(buf, 16000);          // 1 s Mikrofon (CPU/Peripherie)
    mfcc(buf, mfcc_img);                // Audio → 49×10 (CPU)
    quantize(mfcc_img, q_in);           // float → INT8 (CPU)
    conv_layer(base, q_in, ...);        // NPU + im2col
    // ... ReLU, Pool, Conv, FC ...
    int kw = argmax(logits, 4);         // Entscheidung (CPU)
    if (kw == JA)  led_gruen();
    if (kw == NEIN) led_rot();
}
```

At ~4 ms per inference ([KT19.7](KT19-rechenuebungen-teil2.md)) there is plenty of time between the
1-second windows – real time is comfortably achievable.

## KT25.6 – Limits and realism

Let us stay honest: keyword spotting with 4 classes is feasible; real speech recognition
(thousands of words, grammar) is not – those are large networks (transformers) that neither fit
on-chip nor consist only of dot products. The Mammut NPU plays in the league of **TFLite-Micro**:
small, fixed tasks (keyword, gesture, anomaly, simple image classes). Precisely there it is,
however, fully capable – and precisely there the world most often needs "AI at the edge".

> 🦣 **The lesson of this appendix.** The same path – train TF, quantize INT8, compute on the NPU –
> carries far beyond MNIST as soon as you translate the problem into an "image" (for
> audio: MFCC). Driver, quantization and co-sim stay unchanged. The NPU is not a
> single-purpose thing, but a small, general dot-product accelerator for edge models.
