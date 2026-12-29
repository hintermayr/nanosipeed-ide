# KT39 – AI at the Edge: Energy, Latency and Why INT8 on the FPGA

Why run a network on a tiny FPGA at all, when there are huge GPUs in the cloud? This
appendix explains the reasons for **edge inference** – and why INT8 on
self-built hardware is just right for it.

## KT39.1 – Cloud vs. edge

```mermaid
flowchart LR
  subgraph Cloud
    S["Sensor"] -->|"network, latency, privacy?"| C["GPU in the data center"]
    C -->|response back| A1["Actuator"]
  end
  subgraph Edge
    S2["Sensor"] --> E["Mammoth NPU on the device"] --> A2["Actuator"]
  end
```

**Cloud:** large models, but every inference has to go over the network – that costs latency, bandwidth,
and the data leaves the device. **Edge:** the model runs *on* the device – instant, offline,
private. For many real tasks (a sensor reacts to a pattern) edge is the better or only
option.

## KT39.2 – The four edge arguments

| Reason | Explanation |
|---|---|
| **Latency** | no network round trip; response in milliseconds, deterministic |
| **Privacy** | raw data (microphone, camera) never leaves the device |
| **Availability** | works offline, without a server, without a contract |
| **Energy/cost** | no constant radio, no data center per inference |

Keyword spotting ([KT25](KT25-zweites-modell-keyword.md)), gesture recognition, anomaly detection
on machines – all of this you want locally, in real time, without the cloud.

## KT39.3 – Why INT8 is so energy-efficient

Energy sits above all in **data movement** and **multiplication**:

- An INT8 value is **4× smaller** than float32 → 4× less memory energy per weight.
- An INT8 multiplier is **many times smaller** (and more frugal) than a float32 FPU path.
- More weights fit into fast on-chip memory → fewer expensive accesses to external RAM.

Roughly: one INT8 MAC operation costs an order of magnitude less energy than a
float32 operation. For battery-powered or passively cooled devices this is decisive –
and the reason the whole edge world bets on INT8 ([T0.6](T0-einfuehrung-tensorflow.md)).

## KT39.4 – FPGA vs. microcontroller vs. ASIC

| Platform | Strength | Weakness |
|---|---|---|
| **Microcontroller** (TFLite-Micro) | cheap, simple, everywhere | computes INT8 serially in SW, slow |
| **FPGA** (our path) | real parallel MAC HW, flexible | pricier than an MCU, learning curve |
| **ASIC/NPU IP** (phone) | maximally efficient | only affordable in high volume |

The FPGA is the middle path: **real hardware acceleration** (DSP MACs, parallel) without the
cost of your own chip. You can change the NPU, enlarge it, reload it – ideal for learning
and for small batches. This is exactly the niche the Mammoth NPU occupies.

## KT39.5 – The latency calculation

For our mini CNN ([KT19.7](KT19-rechenuebungen-teil2.md)): ~154,560 clock cycles at ~35.7 MHz ≈
**4.3 ms** per inference. For comparison:

```
Cloud-Rundreise (Funk + Server):  50–500 ms, schwankend, braucht Netz
Edge (Mammut-NPU):                 ~4 ms, konstant, offline
```

For a reaction "sensor → decision → actuator", the difference between 4 ms and 200 ms
is often the one between "usable" and "unusable" – for instance in a machine control.

## KT39.6 – The honest limit

Edge AI is made for **small, fixed** tasks: a few classes, small inputs, clear
patterns. Large language models, image generation, open-ended recognition belong in the cloud – they fit
neither into the memory nor into the energy budget of a tiny FPGA. The art is to tailor the task
so that a small INT8 network solves it. Then edge is not only possible, but
superior.

> 🦣 **The lesson of this appendix.** AI at the edge wins on latency, privacy, availability and
> energy – and INT8 is the right format for it, because it shrinks memory and multipliers.
> The FPGA is the middle path between a slow microcontroller and an expensive ASIC:
> real, flexible, self-built acceleration for small, fixed tasks.
