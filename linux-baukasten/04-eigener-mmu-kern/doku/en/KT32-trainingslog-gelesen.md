# KT32 – Reading a Complete Training Log

What do the numbers that `model.fit` spits out mean? This appendix reads a complete
training log line by line – and shows how to read off its health, overfitting and the
right stopping point.

## KT32.1 – The log

```
Epoch 1/15
469/469 ━━━━━━━━ 3s 5ms/step - loss: 0.6132 - accuracy: 0.8217 - val_loss: 0.2451 - val_accuracy: 0.9290
Epoch 2/15
469/469 ━━━━━━━━ 2s 4ms/step - loss: 0.2206 - accuracy: 0.9352 - val_loss: 0.1724 - val_accuracy: 0.9490
Epoch 3/15
469/469 ━━━━━━━━ 2s 4ms/step - loss: 0.1619 - accuracy: 0.9523 - val_loss: 0.1383 - val_accuracy: 0.9588
Epoch 4/15
469/469 ━━━━━━━━ 2s 4ms/step - loss: 0.1322 - accuracy: 0.9607 - val_loss: 0.1198 - val_accuracy: 0.9641
Epoch 5/15
469/469 ━━━━━━━━ 2s 4ms/step - loss: 0.1135 - accuracy: 0.9663 - val_loss: 0.1083 - val_accuracy: 0.9672
...
Epoch 11/15
469/469 ━━━━━━━━ 2s 4ms/step - loss: 0.0712 - accuracy: 0.9789 - val_loss: 0.0951 - val_accuracy: 0.9718
Epoch 12/15
469/469 ━━━━━━━━ 2s 4ms/step - loss: 0.0668 - accuracy: 0.9801 - val_loss: 0.0968 - val_accuracy: 0.9715
Epoch 13/15
469/469 ━━━━━━━━ 2s 4ms/step - loss: 0.0629 - accuracy: 0.9815 - val_loss: 0.0981 - val_accuracy: 0.9712
Early stopping: val_loss stieg 2 Epochen → restore_best_weights (Epoche 11)
```

## KT32.2 – What each column means

- **`469/469`** – the steps per epoch (60000 images / 128 batch ≈ 469).
- **`5ms/step`** – pace; only relevant for a feel of the timing.
- **`loss`** – training loss (falling = learning).
- **`accuracy`** – training accuracy.
- **`val_loss` / `val_accuracy`** – the same on *unseen* validation data. **These are
  the honest numbers.**

## KT32.3 – The story the log tells

**Epochs 1–5 (healthy):** `loss` falls, `accuracy` rises – and `val_accuracy` rises **along
with it** (0.929 → 0.967). Training and validation climb together → the network is learning real
patterns, not memorizing.

**Epochs 11–13 (tipping point):** `loss`/`accuracy` keep rising (0.9815!), but `val_loss`
*rises* again (0.0951 → 0.0981) and `val_accuracy` *falls* slightly (0.9718 → 0.9712). **This is
the onset of overfitting:** the network is now learning training idiosyncrasies that do not
help on new data.

**Stopping:** `EarlyStopping` sees two epochs of rising `val_loss` (patience=2), stops and
restores the weights from **epoch 11** (best `val_loss`). This is exactly how it should go.

## KT32.4 – The gap as an overfitting indicator

```
Epoche:     1     5     11    13
train-acc:  0.82  0.966 0.979 0.982   ← steigt immer weiter
val-acc:    0.929 0.967 0.972 0.971   ← flacht ab, kippt leicht
Lücke:     −0.11  0.00  0.007 0.011   ← wächst = Overfitting
```

As long as the **gap** stays small, all is well. If it grows steadily, the network is overfitting –
time for regularization or stopping ([T1.8](T1-modell-erstellen.md),
[KT18.3](KT18-trainingsexperimente.md)).

## KT32.5 – Warning signs in the log

| Observation | Meaning | Remedy |
|---|---|---|
| `loss: nan` | learning rate too high / numbers exploding | lower `η`, normalize data |
| `loss` not falling | `η` too small / model too weak | raise `η`, more capacity |
| `accuracy` high, `val` low | overfitting | dropout, augmentation, EarlyStopping |
| both low, flat | underfitting | more layers/epochs |
| `val` jumps wildly | validation set too small / `η` too high | more validation data, lower `η` |

## KT32.6 – From the log to the board

After training it is settled: epoch 11, `val_accuracy ≈ 0.972`. These weights are saved
(`restore_best_weights`), quantized ([T2](T2-tflite-int8-quantisierung.md)) and the
INT8 accuracy measured – which according to [KT18.6](KT18-trainingsexperimente.md) stays almost
the same. The log is thus not only a training record, but the justification for *which* weights go
onto the board at all.

> 🦣 **The lesson of this appendix.** A training log reads like a detective story: if `accuracy`
> and `val_accuracy` rise together, all is healthy; if the gap opens up, overfitting begins.
> `EarlyStopping` captures the best moment – and it is precisely those weights that travel,
> quantized, to the NPU.
