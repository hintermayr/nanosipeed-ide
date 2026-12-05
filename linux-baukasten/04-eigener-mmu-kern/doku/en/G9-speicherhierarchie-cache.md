# G9 – Memory Hierarchy and Caches

In [G5](G5-pipelining-timing.md) we saw that a CPU can only get as much work done per
clock cycle as the combinational logic between two clock edges allows.
But even the fastest pipeline stalls when the next instruction or the
next data word is not there yet. That brings us to perhaps the most important
bottleneck of every modern computer: **the processor is fast, the memory is
slow.** This chapter explains why that is so, what trick real
processors use to defuse the problem (**caches** and the **memory hierarchy**) –
and why our own core deliberately does *not* use that trick.

As always we stay honest: our RISC-V has **(as yet) no cache**. Every
instruction and every data word goes straight to the BRAM or SDRAM. That is slower, but
simple and easy to verify – and this very real fact shows
*what* caches are for in the first place.

## G9.1 The Basic Problem: the Memory Wall

Over the decades processors have become much faster – clock rates rose, and
pipelines execute several instructions at once. Main memory (DRAM) did
grow *larger*, but hardly any **faster**: the time from "I want this word" to
"here it is" (the **latency**) fell only sluggishly. The gap between CPU speed and
memory latency has been widening since the 1980s. This effect is called the
**memory wall** – the wall the processor
runs into.

The core problem is not bandwidth (how *many* bytes flow per second),
but **latency** (how *long* the first byte takes). A modern core
could execute hundreds of instructions while waiting for *one* DRAM word – if only it had
something to do.

📐 **Diagram – the scissors (schematic):**

<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 680 310" font-family="DejaVu Sans, Arial" font-size="12">
  <line x1="70.0" y1="270.0" x2="70.0" y2="34.0" stroke="#3a5a8c" stroke-width="1.6"/>
  <polygon points="70.0,34.0 73.8,41.0 66.2,41.0" fill="#3a5a8c"/>
  <line x1="70.0" y1="270.0" x2="624.0" y2="270.0" stroke="#3a5a8c" stroke-width="1.6"/>
  <polygon points="624.0,270.0 617.0,273.8 617.0,266.2" fill="#3a5a8c"/>
  <text x="74.0" y="30.0" text-anchor="start" fill="#10233f" font-size="11">Performance (log)</text>
  <text x="618.0" y="290.0" text-anchor="end" fill="#10233f" font-size="11">Year &#8594;</text>
  <polyline points="90,262 200,244 320,206 430,146 520,92 600,52" fill="none" stroke="#b23b3b" stroke-width="2.2"/>
  <text x="596.0" y="44.0" text-anchor="end" fill="#b23b3b" font-size="11">CPU speed</text>
  <polyline points="90,252 250,242 430,230 600,220" fill="none" stroke="#3a5a8c" stroke-width="2.2"/>
  <text x="596.0" y="236.0" text-anchor="end" fill="#3a5a8c" font-size="11">DRAM latency (almost flat)</text>
  <line x1="520.0" y1="96.0" x2="520.0" y2="214.0" stroke="#2e7d32" stroke-width="1.6" stroke-dasharray="5,4"/>
  <line x1="520.0" y1="150.0" x2="520.0" y2="98.0" stroke="#2e7d32" stroke-width="1.6"/>
  <polygon points="520.0,98.0 523.8,105.0 516.2,105.0" fill="#2e7d32"/>
  <line x1="520.0" y1="160.0" x2="520.0" y2="212.0" stroke="#2e7d32" stroke-width="1.6"/>
  <polygon points="520.0,212.0 516.2,205.0 523.8,205.0" fill="#2e7d32"/>
  <text x="512.0" y="150.0" text-anchor="end" fill="#2e7d32" font-size="11">the gap = &#8222;memory wall&#8220;</text>
</svg>

To grasp the orders of magnitude, a comparison of **access times** helps. The
following table gives typical values for a desktop processor (not our core –
more on that later). "Cycles" means: that many CPU cycles the processor waits on average.

| Level | Typical latency | ≈ CPU cycles | Human scale* |
|-------|-----------------|-------------|------------------------|
| **Register** | < 1 ns | 0–1 | "right now" (1 s) |
| **L1 cache** | ~1 ns | ~3–4 | a few seconds |
| **L2 cache** | ~4 ns | ~10–15 | half a minute |
| **L3 cache** | ~15 ns | ~40–75 | a few minutes |
| **DRAM (main memory)** | ~60–100 ns | ~200–400 | **several hours** |
| **SSD/flash** | ~50–100 µs | ~100 000+ | **weeks to months** |
| **Hard disk (HDD)** | ~5–10 ms | ~10 million | **years** |

\* *The "human scale" scales a register access up to 1 second,
so that the proportions become tangible.* The message: between register and DRAM
lie roughly **two to three orders of magnitude**, between DRAM and hard disk another
four to five. A single main-memory access costs as much time as
*hundreds* of computation steps.

💡 **Why isn't fast memory simply everywhere?** Because fast, large and
cheap **cannot all be had at once**. A fast SRAM bit (as in a cache)
needs 6 transistors and a lot of chip area; a DRAM bit only 1 transistor + 1
capacitor (see [Chapter 13](13-sdram.md)). So SRAM is fast but small
and expensive, DRAM slow but large and cheap. You *have* to mix – and this is exactly
how the memory hierarchy arises.

## G9.2 Why Caches Work: Locality

If main memory is so slow, why does anything run quickly at all? Because
programs do **not** move through memory randomly. They show two
regular patterns, together called **locality**:

- **Temporal locality:** What has just been used is very likely to be used
  **again soon**. Example: the counter variable of a
  loop, the return address, a frequently called function.
- **Spatial locality:** What lies near a datum that was just used will soon be used
  **as well**. Example: the next array element, the
  next instruction (programs mostly run straight ahead), fields of a struct.

📐 **Diagram – both localities in a loop:**

<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 680 205" font-family="DejaVu Sans, Arial" font-size="12">
  <rect x="30.0" y="26.0" width="250.0" height="56.0" fill="#f2f6fc" stroke="#1a3a6b" stroke-width="1.2"/>
  <text x="42.0" y="48.0" text-anchor="start" fill="#10233f" font-size="11" font-family="DejaVu Sans Mono,monospace">for (i = 0 &#8230; N-1)</text>
  <text x="42.0" y="68.0" text-anchor="start" fill="#10233f" font-size="11" font-family="DejaVu Sans Mono,monospace">    summe += a[i];</text>
  <text x="320.0" y="42.0" text-anchor="start" fill="#10233f" font-size="11">Accesses to summe and a[i]:</text>
  <text x="40.0" y="112.0" text-anchor="start" fill="#10233f" font-size="11" font-family="DejaVu Sans Mono,monospace">summe:</text>
  <line x1="150.0" y1="108.0" x2="350.0" y2="108.0" stroke="#3a5a8c" stroke-width="1.6"/>
  <circle cx="150.0" cy="108.0" r="4" fill="#3a5a8c"/>
  <circle cx="200.0" cy="108.0" r="4" fill="#3a5a8c"/>
  <circle cx="250.0" cy="108.0" r="4" fill="#3a5a8c"/>
  <circle cx="300.0" cy="108.0" r="4" fill="#3a5a8c"/>
  <circle cx="350.0" cy="108.0" r="4" fill="#3a5a8c"/>
  <text x="366.0" y="112.0" text-anchor="start" fill="#b23b3b" font-size="10">always the same address (TEMPORAL)</text>
  <text x="40.0" y="162.0" text-anchor="start" fill="#10233f" font-size="11" font-family="DejaVu Sans Mono,monospace">a[]:</text>
  <line x1="156.0" y1="158.0" x2="184.0" y2="158.0" stroke="#2e7d32" stroke-width="1.6"/>
  <polygon points="184.0,158.0 177.0,161.8 177.0,154.2" fill="#2e7d32"/>
  <circle cx="150.0" cy="158.0" r="4" fill="#2e7d32"/>
  <line x1="206.0" y1="158.0" x2="234.0" y2="158.0" stroke="#2e7d32" stroke-width="1.6"/>
  <polygon points="234.0,158.0 227.0,161.8 227.0,154.2" fill="#2e7d32"/>
  <circle cx="200.0" cy="158.0" r="4" fill="#2e7d32"/>
  <line x1="256.0" y1="158.0" x2="284.0" y2="158.0" stroke="#2e7d32" stroke-width="1.6"/>
  <polygon points="284.0,158.0 277.0,161.8 277.0,154.2" fill="#2e7d32"/>
  <circle cx="250.0" cy="158.0" r="4" fill="#2e7d32"/>
  <line x1="306.0" y1="158.0" x2="334.0" y2="158.0" stroke="#2e7d32" stroke-width="1.6"/>
  <polygon points="334.0,158.0 327.0,161.8 327.0,154.2" fill="#2e7d32"/>
  <circle cx="300.0" cy="158.0" r="4" fill="#2e7d32"/>
  <circle cx="350.0" cy="158.0" r="4" fill="#2e7d32"/>
  <text x="150.0" y="180.0" text-anchor="middle" fill="#10233f" font-size="9" font-family="DejaVu Sans Mono,monospace">a0</text>
  <text x="200.0" y="180.0" text-anchor="middle" fill="#10233f" font-size="9" font-family="DejaVu Sans Mono,monospace">a1</text>
  <text x="250.0" y="180.0" text-anchor="middle" fill="#10233f" font-size="9" font-family="DejaVu Sans Mono,monospace">a2</text>
  <text x="300.0" y="180.0" text-anchor="middle" fill="#10233f" font-size="9" font-family="DejaVu Sans Mono,monospace">a3</text>
  <text x="350.0" y="180.0" text-anchor="middle" fill="#10233f" font-size="9" font-family="DejaVu Sans Mono,monospace">a4</text>
  <text x="366.0" y="162.0" text-anchor="start" fill="#2e7d32" font-size="10">neighboring addresses, in sequence (SPATIAL)</text>
</svg>

Locality is the whole reason why a **small, fast** memory (the cache)
can intercept the bulk of accesses even though it holds only a tiny fraction of
main memory. You simply keep the **most recently and most frequently** used
data close to the CPU. Because programs are local, this small stock hits
surprisingly often – real programs often reach **over 90 %** hits in the L1 cache.

⚠️ **Locality is a tendency, not a guarantee.** Programs with a poor access
pattern (e.g. huge hash tables, random pointer chasing through all of memory)
have *little* locality. For them the cache gains almost nothing, and you feel the full
DRAM latency. Good programmers deliberately *structure* data locally (e.g. arrays
instead of linked lists) to cater to the cache.

## G9.3 Cache Basics: Line, Hit and Miss

A **cache** is a small, fast buffer (usually SRAM on the CPU
chip) that holds copies of data from the slow main memory. The CPU
*always asks the cache first*. Two cases:

- **Cache hit:** the word sought is in the cache → fast answer.
- **Cache miss:** it is *not* there → the cache must first fetch it from
  main memory (slow) and stores it for next time.

The cache stores **not individual bytes** but always a whole
block of neighboring bytes: a **cache line**, typically **32 or 64
bytes**. This directly exploits *spatial* locality: when the CPU fetches a word,
its neighbors come along automatically – and are already there at the next access.

📐 **Diagram – the core idea:**

<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 680 320" font-family="DejaVu Sans, Arial" font-size="12">
  <rect x="40.0" y="130.0" width="90.0" height="50.0" fill="#eaf0fa" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="85.0" y="160.0" text-anchor="middle" fill="#10233f" font-size="12" font-weight="bold">CPU</text>
  <rect x="250.0" y="70.0" width="240.0" height="110.0" fill="#f2f6fc" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="370.0" y="96.0" text-anchor="middle" fill="#10233f" font-size="12" font-weight="bold">CACHE</text>
  <text x="370.0" y="116.0" text-anchor="middle" fill="#10233f" font-size="10">fast, small (SRAM)</text>
  <text x="370.0" y="134.0" text-anchor="middle" fill="#10233f" font-size="10">holds whole cache lines</text>
  <line x1="130.0" y1="148.0" x2="250.0" y2="120.0" stroke="#3a5a8c" stroke-width="1.6"/>
  <polygon points="250.0,120.0 244.0,125.3 242.3,117.9" fill="#3a5a8c"/>
  <text x="190.0" y="112.0" text-anchor="middle" fill="#10233f" font-size="9">wants address A</text>
  <line x1="250.0" y1="150.0" x2="130.0" y2="166.0" stroke="#2e7d32" stroke-width="1.6"/>
  <polygon points="130.0,166.0 136.5,161.3 137.5,168.9" fill="#2e7d32"/>
  <text x="190.0" y="182.0" text-anchor="middle" fill="#2e7d32" font-size="9">Hit: fast reply</text>
  <rect x="250.0" y="250.0" width="240.0" height="56.0" fill="#eaf0fa" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="370.0" y="275.0" text-anchor="middle" fill="#10233f" font-size="12" font-weight="bold">MAIN MEMORY</text>
  <text x="370.0" y="293.0" text-anchor="middle" fill="#10233f" font-size="10">slow, large (DRAM)</text>
  <line x1="340.0" y1="180.0" x2="340.0" y2="250.0" stroke="#b23b3b" stroke-width="1.6"/>
  <polygon points="340.0,250.0 336.2,243.0 343.8,243.0" fill="#b23b3b"/>
  <text x="348.0" y="218.0" text-anchor="start" fill="#b23b3b" font-size="9">Miss: fetch line</text>
  <line x1="410.0" y1="250.0" x2="410.0" y2="180.0" stroke="#3a5a8c" stroke-width="1.6"/>
  <polygon points="410.0,180.0 413.8,187.0 406.2,187.0" fill="#3a5a8c"/>
  <text x="418.0" y="218.0" text-anchor="start" fill="#10233f" font-size="9">store line</text>
</svg>

The **benefit** of a cache is the *average* access time. With hit rate `h`
(fraction of hits), hit time `t_hit` and miss penalty `t_miss`, roughly:

```
   mittlere Zugriffszeit  ≈  t_hit  +  (1 − h) × t_miss
```

Even `h = 0.95` turns 200 slow cycles into just a few on average – *provided*
the hit rate is high. That is why cache design revolves around a single goal:
**keep the miss rate low**.

## G9.4 Where Does a Line Go? Direct-Mapped vs. Associative

The cache holds far fewer lines than main memory has blocks. So a
rule must decide: *Which place in the cache may a given memory block occupy?* There
are three basic forms.

**Direct-mapped.** Every memory block has **exactly one**
permitted place in the cache, determined by a part of its address (the **index**).
Simple and fast, but inflexible: two frequently used blocks that happen to fall on
the same index keep evicting each other (a **conflict miss**).

**Fully associative.** Every block may go in **any** place. No conflicts, but expensive:
you have to compare *all* lines simultaneously. In practice only common for very small
caches (e.g. TLBs).

**Set-associative.** The compromise and the normal case: the cache
is divided into **sets**; a block may go to one *particular set*, but within it to
any of the `n` lines (**`n`-way associative**, e.g. 4-way). Few comparators,
hardly any conflicts.

For the lookup, the hardware splits the address into **three fields**:

| Field | Purpose |
|------|-------|
| **Tag** | upper address bits – identifies *which* block currently sits in the line |
| **Index** | middle bits – selects the line (direct-mapped) or the set |
| **Offset** | lower bits – selects the byte *within* the cache line |

📐 **Diagram – address decomposition (direct-mapped, example with 32-byte lines):**

<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 680 140" font-family="DejaVu Sans, Arial" font-size="12">
  <text x="70.0" y="44.0" text-anchor="middle" fill="#3a5a8c" font-size="9">31</text>
  <text x="406.9" y="44.0" text-anchor="middle" fill="#3a5a8c" font-size="9">10|9</text>
  <text x="483.4" y="44.0" text-anchor="middle" fill="#3a5a8c" font-size="9">5|4</text>
  <text x="560.0" y="44.0" text-anchor="middle" fill="#3a5a8c" font-size="9">0</text>
  <rect x="70.0" y="50.0" width="336.9" height="40.0" fill="#eaf0fa" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="238.4" y="75.0" text-anchor="middle" fill="#10233f" font-size="12" font-weight="bold">Tag</text>
  <text x="238.4" y="108.0" text-anchor="middle" fill="#10233f" font-size="9">upper bits: which block?</text>
  <rect x="406.9" y="50.0" width="76.6" height="40.0" fill="#f2f6fc" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="445.2" y="75.0" text-anchor="middle" fill="#10233f" font-size="12" font-weight="bold">Index</text>
  <text x="445.2" y="108.0" text-anchor="middle" fill="#10233f" font-size="9">middle: which line / which set?</text>
  <rect x="483.4" y="50.0" width="76.6" height="40.0" fill="#eaf0fa" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="521.7" y="75.0" text-anchor="middle" fill="#10233f" font-size="12" font-weight="bold">Offset</text>
  <text x="521.7" y="108.0" text-anchor="middle" fill="#10233f" font-size="9">lower: which byte in the line?</text>
</svg>

### A Small Example (direct-mapped)

Take a mini cache with **4 lines** of **16 bytes** each (offset = 4 bits,
index = 2 bits). The line number of a block is `(address / 16) mod 4`. We access
these addresses in succession:

| Access | Address | Block (`addr/16`) | Line (`mod 4`) | Result |
|---------|---------|------------------|----------------|----------|
| 1 | `0x0000` | 0 | 0 | **Miss** (cache empty) → line 0 ← block 0 |
| 2 | `0x0004` | 0 | 0 | **Hit** (same line, just a different byte) |
| 3 | `0x0040` | 4 | 0 | **Miss** (block 4 also wants line 0) → evicts block 0 |
| 4 | `0x0000` | 0 | 0 | **Miss** (block 0 was just evicted!) |
| 5 | `0x0010` | 1 | 1 | **Miss** → line 1 ← block 1 |

Access 2 shows *spatial* locality (the neighboring byte comes for free). Accesses
3 and 4 show the **conflict miss**: block 0 and block 4 compete for the same
line, even though the rest of the cache is empty. A 2-way associative cache of the same
size could have kept both – that is the whole point of associativity.

## G9.5 The Lookup Procedure Step by Step

This is how an access proceeds internally in the direct-mapped cache:

📐 **Diagram – cache lookup (direct-mapped):**

<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 680 456" font-family="DejaVu Sans, Arial" font-size="12">
  <rect x="240.0" y="20.0" width="200.0" height="38.0" fill="#eaf0fa" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="340.0" y="43.0" text-anchor="middle" fill="#10233f" font-size="12" font-weight="bold">CPU address</text>
  <line x1="340.0" y1="58.0" x2="340.0" y2="76.0" stroke="#3a5a8c" stroke-width="1.6"/>
  <polygon points="340.0,76.0 336.2,69.0 343.8,69.0" fill="#3a5a8c"/>
  <rect x="220.0" y="78.0" width="240.0" height="38.0" fill="#f2f6fc" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="340.0" y="101.0" text-anchor="middle" fill="#10233f" font-size="12">split into tag / index / offset</text>
  <line x1="340.0" y1="116.0" x2="340.0" y2="134.0" stroke="#3a5a8c" stroke-width="1.6"/>
  <polygon points="340.0,134.0 336.2,127.0 343.8,127.0" fill="#3a5a8c"/>
  <rect x="200.0" y="136.0" width="280.0" height="48.0" fill="#eaf0fa" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="340.0" y="158.0" text-anchor="middle" fill="#10233f" font-size="12">read Line[index]:</text>
  <text x="340.0" y="174.0" text-anchor="middle" fill="#10233f" font-size="10">valid bit, stored tag, data</text>
  <line x1="340.0" y1="184.0" x2="340.0" y2="206.0" stroke="#3a5a8c" stroke-width="1.6"/>
  <polygon points="340.0,206.0 336.2,199.0 343.8,199.0" fill="#3a5a8c"/>
  <polygon points="340.0,206.0 470.0,252.0 340.0,298.0 210.0,252.0" fill="#f2f6fc" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="340.0" y="248.0" text-anchor="middle" fill="#10233f" font-size="11">Valid = 1 AND</text>
  <text x="340.0" y="264.0" text-anchor="middle" fill="#10233f" font-size="11">tag matches?</text>
  <line x1="210.0" y1="252.0" x2="120.0" y2="320.0" stroke="#2e7d32" stroke-width="1.6"/>
  <polygon points="120.0,320.0 123.3,312.7 127.9,318.8" fill="#2e7d32"/>
  <text x="150.0" y="290.0" text-anchor="middle" fill="#2e7d32" font-size="10">yes = HIT</text>
  <line x1="470.0" y1="252.0" x2="540.0" y2="320.0" stroke="#b23b3b" stroke-width="1.6"/>
  <polygon points="540.0,320.0 532.3,317.9 537.6,312.4" fill="#b23b3b"/>
  <text x="520.0" y="290.0" text-anchor="middle" fill="#b23b3b" font-size="10">no = MISS</text>
  <rect x="30.0" y="322.0" width="200.0" height="48.0" fill="#eaf0fa" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="130.0" y="344.0" text-anchor="middle" fill="#10233f" font-size="12">select byte via offset</text>
  <text x="130.0" y="360.0" text-anchor="middle" fill="#10233f" font-size="10">&#8594; to CPU</text>
  <rect x="430.0" y="322.0" width="220.0" height="48.0" fill="#f2f6fc" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="540.0" y="344.0" text-anchor="middle" fill="#10233f" font-size="12">fetch whole line from</text>
  <text x="540.0" y="360.0" text-anchor="middle" fill="#10233f" font-size="10">main memory</text>
  <line x1="540.0" y1="370.0" x2="540.0" y2="392.0" stroke="#3a5a8c" stroke-width="1.6"/>
  <polygon points="540.0,392.0 536.2,385.0 543.8,385.0" fill="#3a5a8c"/>
  <rect x="430.0" y="394.0" width="220.0" height="46.0" fill="#eaf0fa" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="540.0" y="415.0" text-anchor="middle" fill="#10233f" font-size="12">store line:</text>
  <text x="540.0" y="431.0" text-anchor="middle" fill="#10233f" font-size="10">data, tag, valid=1</text>
  <path d="M430,417 L250,417 L250,360 L230,352" fill="none" stroke="#3a5a8c" stroke-width="1.6"/>
  <line x1="248.0" y1="356.0" x2="230.0" y2="348.0" stroke="#3a5a8c" stroke-width="1.6"/>
  <polygon points="230.0,348.0 238.0,347.3 234.9,354.4" fill="#3a5a8c"/>
</svg>

Every line therefore carries not only the data but also **bookkeeping bits**:

- a **valid bit** (does this line contain valid data at all? – after reset:
  everything invalid),
- the stored **tag** (which memory block does the data belong to?),
- with write-back (see G9.6) additionally a **dirty bit**.

A hit means: `Valid = 1` **and** stored tag = tag of the address. Otherwise a miss.

## G9.6 Writing: Write-Through vs. Write-Back

So far it was about reading. **Writing** raises a new question: the CPU changes
a word in the cache – when does the change land in main memory? Two strategies:

| Strategy | What happens on a write | Properties |
|-----------|------------------------------|---------------|
| **Write-through** | Cache **and** main memory are written *immediately* | simple, memory always current; but lots of bus traffic |
| **Write-back** | Only the cache is written, the line marked **dirty**; main memory is updated only when the line is **evicted** | little bus traffic (several writes to the same line cost only once); but more complex, memory temporarily *stale* |

📐 **Diagram – the difference:**

<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 680 240" font-family="DejaVu Sans, Arial" font-size="12">
  <text x="40.0" y="48.0" text-anchor="start" fill="#1a3a6b" font-size="12" font-weight="bold">WRITE-THROUGH</text>
  <rect x="40.0" y="58.0" width="70.0" height="40.0" fill="#eaf0fa" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="75.0" y="83.0" text-anchor="middle" fill="#10233f" font-size="12">CPU</text>
  <line x1="110.0" y1="78.0" x2="158.0" y2="78.0" stroke="#3a5a8c" stroke-width="1.6"/>
  <polygon points="158.0,78.0 151.0,81.8 151.0,74.2" fill="#3a5a8c"/>
  <rect x="160.0" y="58.0" width="90.0" height="40.0" fill="#f2f6fc" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="205.0" y="83.0" text-anchor="middle" fill="#10233f" font-size="12">Cache</text>
  <line x1="250.0" y1="78.0" x2="298.0" y2="78.0" stroke="#3a5a8c" stroke-width="1.6"/>
  <polygon points="298.0,78.0 291.0,81.8 291.0,74.2" fill="#3a5a8c"/>
  <rect x="300.0" y="58.0" width="150.0" height="40.0" fill="#eaf0fa" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="375.0" y="83.0" text-anchor="middle" fill="#10233f" font-size="12">Main memory</text>
  <text x="466.0" y="82.0" text-anchor="start" fill="#3a5a8c" font-size="10">both immediately, every time</text>
  <text x="40.0" y="148.0" text-anchor="start" fill="#1a3a6b" font-size="12" font-weight="bold">WRITE-BACK</text>
  <rect x="40.0" y="158.0" width="70.0" height="40.0" fill="#eaf0fa" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="75.0" y="183.0" text-anchor="middle" fill="#10233f" font-size="12">CPU</text>
  <line x1="110.0" y1="178.0" x2="158.0" y2="178.0" stroke="#3a5a8c" stroke-width="1.6"/>
  <polygon points="158.0,178.0 151.0,181.8 151.0,174.2" fill="#3a5a8c"/>
  <rect x="160.0" y="158.0" width="120.0" height="40.0" fill="#f2f6fc" stroke="#b23b3b" stroke-width="1.8"/>
  <text x="220.0" y="183.0" text-anchor="middle" fill="#b23b3b" font-size="12">Cache (dirty)</text>
  <line x1="280.0" y1="178.0" x2="338.0" y2="178.0" stroke="#3a5a8c" stroke-width="1.6" stroke-dasharray="5,4"/>
  <polygon points="338.0,178.0 331.0,181.8 331.0,174.2" fill="#3a5a8c"/>
  <rect x="340.0" y="158.0" width="150.0" height="40.0" fill="#eaf0fa" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="415.0" y="183.0" text-anchor="middle" fill="#10233f" font-size="12">Main memory</text>
  <text x="310.0" y="215.0" text-anchor="middle" fill="#b23b3b" font-size="9">only on eviction</text>
  <text x="506.0" y="182.0" text-anchor="start" fill="#3a5a8c" font-size="10">little bus traffic</text>
</svg>

Write-back is the normal case in modern CPUs (because of the lower traffic). It goes together with
the **dirty bit** per line: it remembers whether the line was *modified*. Only
a dirty line has to be written back on eviction; a clean line may simply be
overwritten.

⚠️ **Cache coherence – the follow-up problem.** As soon as there are *several* caches (several
CPU cores) or other writers to memory (DMA, peripherals), copies
of the same datum can **diverge**: core A has the new value in its cache,
core B still sees the old one in memory. Preventing that (**cache coherence**) is
one of the hardest topics in computer architecture – and a strong argument
*against* premature caches in a learning project.

## G9.7 Replacement Policy: Whom Do You Throw Out? (LRU)

In associative caches several blocks fit into the same set. When the set is full
and a new block arrives, **one** existing line must make way. *Which one?* That is decided by the
**replacement policy**:

- **LRU (Least Recently Used):** throw out the line that has gone unused for the **longest time**. It rests on
  temporal locality: what has been unused for a long time is probably
  not needed in the future either. In practice the best simple choice – but exact
  LRU is expensive at high associativity, so hardware often uses **pseudo-LRU**
  (a cheap approximation).
- **FIFO:** throw out the line that has been *present* the longest (regardless of use).
  Simpler, but worse.
- **Random:** throw out a random line. Surprisingly usable and almost free.

💡 **With direct-mapped there is no choice.** Every block has only *one* permitted
place – if it is occupied, that one gets evicted, done. A replacement policy
is only needed from 2-way associativity on, where there are several candidates.

📐 **Diagram – LRU in a 4-way set:**

<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 680 240" font-family="DejaVu Sans, Arial" font-size="12">
  <text x="340.0" y="28.0" text-anchor="middle" fill="#10233f" font-size="11">Set (4 lines), ordered by last use</text>
  <text x="120.0" y="52.0" text-anchor="start" fill="#3a5a8c" font-size="10">most recently used</text>
  <text x="620.0" y="52.0" text-anchor="end" fill="#3a5a8c" font-size="10">unused the longest</text>
  <line x1="90.0" y1="60.0" x2="630.0" y2="60.0" stroke="#3a5a8c" stroke-width="1.6"/>
  <polygon points="630.0,60.0 623.0,63.8 623.0,56.2" fill="#3a5a8c"/>
  <rect x="110.0" y="74.0" width="100.0" height="44.0" fill="#f2f6fc" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="160.0" y="102.0" text-anchor="middle" fill="#10233f" font-size="12" font-weight="bold">C</text>
  <rect x="250.0" y="74.0" width="100.0" height="44.0" fill="#f2f6fc" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="300.0" y="102.0" text-anchor="middle" fill="#10233f" font-size="12" font-weight="bold">A</text>
  <rect x="390.0" y="74.0" width="100.0" height="44.0" fill="#f2f6fc" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="440.0" y="102.0" text-anchor="middle" fill="#10233f" font-size="12" font-weight="bold">D</text>
  <rect x="530.0" y="74.0" width="100.0" height="44.0" fill="#f2f6fc" stroke="#b23b3b" stroke-width="1.8"/>
  <text x="580.0" y="102.0" text-anchor="middle" fill="#b23b3b" font-size="12" font-weight="bold">B</text>
  <text x="580.0" y="138.0" text-anchor="end" fill="#b23b3b" font-size="10">if needed: this one goes (LRU)</text>
  <line x1="580.0" y1="134.0" x2="580.0" y2="120.0" stroke="#b23b3b" stroke-width="1.6"/>
  <polygon points="580.0,120.0 583.8,127.0 576.2,127.0" fill="#b23b3b"/>
  <text x="340.0" y="170.0" text-anchor="middle" fill="#10233f" font-size="11">After an access to B, B moves all the way to the front:</text>
  <rect x="110.0" y="182.0" width="100.0" height="44.0" fill="#eaf0fa" stroke="#2e7d32" stroke-width="1.8"/>
  <text x="160.0" y="210.0" text-anchor="middle" fill="#2e7d32" font-size="12" font-weight="bold">B</text>
  <rect x="250.0" y="182.0" width="100.0" height="44.0" fill="#eaf0fa" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="300.0" y="210.0" text-anchor="middle" fill="#10233f" font-size="12" font-weight="bold">C</text>
  <rect x="390.0" y="182.0" width="100.0" height="44.0" fill="#eaf0fa" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="440.0" y="210.0" text-anchor="middle" fill="#10233f" font-size="12" font-weight="bold">A</text>
  <rect x="530.0" y="182.0" width="100.0" height="44.0" fill="#eaf0fa" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="580.0" y="210.0" text-anchor="middle" fill="#10233f" font-size="12" font-weight="bold">D</text>
</svg>

## G9.8 The Memory Hierarchy as a Whole

A single cache is already better than nothing – but real systems stack **several
levels**. The principle is always the same and wonderfully simple:

> **Every level is a cache for the level below it.**

From the CPU outward, each level gets *larger* and *slower*. L1 intercepts most
accesses; whatever L1 misses, L2 tries; then L3; only then main memory; and
the disk is in the end a (very slow) "cache" for everything, including the
paged-out part of main memory.

📐 **Diagram – the hierarchy pyramid (with orders of magnitude):**

<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 680 376" font-family="DejaVu Sans, Arial" font-size="12">
  <polygon points="250.0,30.0 242.0,46.0 258.0,46.0" fill="#b23b3b"/>
  <text x="250.0" y="22.0" text-anchor="middle" fill="#b23b3b" font-size="12">faster, smaller, more expensive / bit</text>
  <polygon points="250.0,48.0 218.0,87.0 282.0,87.0" fill="#eaf0fa" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="250.0" y="72.0" text-anchor="middle" fill="#10233f" font-size="11">Registers</text>
  <line x1="270.0" y1="68.0" x2="455.0" y2="68.0" stroke="#3a5a8c" stroke-width="1.6"/>
  <circle cx="270.0" cy="68.0" r="3" fill="#3a5a8c"/>
  <text x="460.0" y="72.0" text-anchor="start" fill="#10233f" font-size="10">32 registers  &#183;  under 1 ns  &#183;  (in the arithmetic unit)</text>
  <polygon points="218.0,89.0 282.0,89.0 313.0,133.0 187.0,133.0" fill="#f2f6fc" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="250.0" y="114.0" text-anchor="middle" fill="#10233f" font-size="11">L1</text>
  <line x1="298.0" y1="110.0" x2="455.0" y2="110.0" stroke="#3a5a8c" stroke-width="1.6"/>
  <circle cx="298.0" cy="110.0" r="3" fill="#3a5a8c"/>
  <text x="460.0" y="114.0" text-anchor="start" fill="#10233f" font-size="10">~32&#8211;64 KB  &#183;  ~1 ns  &#183;  (per core)</text>
  <polygon points="187.0,135.0 313.0,135.0 345.0,180.0 155.0,180.0" fill="#eaf0fa" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="250.0" y="160.0" text-anchor="middle" fill="#10233f" font-size="11">L2</text>
  <line x1="329.0" y1="156.0" x2="455.0" y2="156.0" stroke="#3a5a8c" stroke-width="1.6"/>
  <circle cx="329.0" cy="156.0" r="3" fill="#3a5a8c"/>
  <text x="460.0" y="160.0" text-anchor="start" fill="#10233f" font-size="10">~256 KB&#8211;1 MB  &#183;  ~4 ns  &#183;  (per core)</text>
  <polygon points="155.0,182.0 345.0,182.0 377.0,227.0 123.0,227.0" fill="#f2f6fc" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="250.0" y="206.0" text-anchor="middle" fill="#10233f" font-size="11">L3</text>
  <line x1="361.0" y1="202.0" x2="455.0" y2="202.0" stroke="#3a5a8c" stroke-width="1.6"/>
  <circle cx="361.0" cy="202.0" r="3" fill="#3a5a8c"/>
  <text x="460.0" y="206.0" text-anchor="start" fill="#10233f" font-size="10">~8&#8211;32 MB  &#183;  ~15 ns  &#183;  (shared)</text>
  <polygon points="123.0,229.0 377.0,229.0 408.0,273.0 92.0,273.0" fill="#eaf0fa" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="250.0" y="253.0" text-anchor="middle" fill="#10233f" font-size="11">Main memory</text>
  <line x1="393.0" y1="249.0" x2="455.0" y2="249.0" stroke="#3a5a8c" stroke-width="1.6"/>
  <circle cx="393.0" cy="249.0" r="3" fill="#3a5a8c"/>
  <text x="460.0" y="253.0" text-anchor="start" fill="#10233f" font-size="10">~8&#8211;64 GB  &#183;  ~80 ns  &#183;  (DRAM)</text>
  <polygon points="92.0,275.0 408.0,275.0 440.0,320.0 60.0,320.0" fill="#f2f6fc" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="250.0" y="300.0" text-anchor="middle" fill="#10233f" font-size="11">SSD / hard disk</text>
  <line x1="424.0" y1="296.0" x2="455.0" y2="296.0" stroke="#3a5a8c" stroke-width="1.6"/>
  <circle cx="424.0" cy="296.0" r="3" fill="#3a5a8c"/>
  <text x="460.0" y="300.0" text-anchor="start" fill="#10233f" font-size="10">~TB  &#183;  ~50 µs&#8211;10 ms</text>
  <polygon points="250.0,338.0 242.0,322.0 258.0,322.0" fill="#2e7d32"/>
  <text x="250.0" y="356.0" text-anchor="middle" fill="#2e7d32" font-size="12">slower, larger, cheaper / bit</text>
</svg>

💡 **The hierarchy is an illusion machine.** For the programmer it *looks*
as if there were a single, huge memory that is almost as fast as the
L1 cache. In truth the levels cooperate in the background to make the slow,
large memory *usually* appear as fast as the small one. This
"fast and large at the same time" illusion is one of the most important ideas in all of
computer architecture.

## G9.9 Honest Project Relevance: Our Core Has (as yet) No Cache

Now the truth about our own RISC-V: **it has no cache – neither for
instructions nor for data.** Every single instruction fetch and every load/
store access goes **directly** to memory – to the on-chip BRAM
or, for the large address range, to the SDRAM via our own controller
([Chapter 13](13-sdram.md)).

<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 680 240" font-family="DejaVu Sans, Arial" font-size="12">
  <rect x="30.0" y="40.0" width="300.0" height="170.0" fill="none" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="180.0" y="62.0" text-anchor="middle" fill="#10233f" font-size="12" font-weight="bold">Real CPU (with caches)</text>
  <rect x="45.0" y="110.0" width="60.0" height="36.0" fill="#eaf0fa" stroke="#1a3a6b" stroke-width="1.3"/>
  <text x="75.0" y="133.0" text-anchor="middle" fill="#10233f" font-size="11">Core</text>
  <rect x="120.0" y="110.0" width="45.0" height="36.0" fill="#f2f6fc" stroke="#1a3a6b" stroke-width="1.3"/>
  <text x="142.5" y="133.0" text-anchor="middle" fill="#10233f" font-size="11">L1</text>
  <line x1="105.0" y1="128.0" x2="120.0" y2="128.0" stroke="#3a5a8c" stroke-width="1.6"/>
  <polygon points="120.0,128.0 113.0,131.8 113.0,124.2" fill="#3a5a8c"/>
  <rect x="185.0" y="110.0" width="45.0" height="36.0" fill="#f2f6fc" stroke="#1a3a6b" stroke-width="1.3"/>
  <text x="207.5" y="133.0" text-anchor="middle" fill="#10233f" font-size="11">L2</text>
  <line x1="165.0" y1="128.0" x2="185.0" y2="128.0" stroke="#3a5a8c" stroke-width="1.6"/>
  <polygon points="185.0,128.0 178.0,131.8 178.0,124.2" fill="#3a5a8c"/>
  <rect x="250.0" y="110.0" width="70.0" height="36.0" fill="#f2f6fc" stroke="#1a3a6b" stroke-width="1.3"/>
  <text x="285.0" y="133.0" text-anchor="middle" fill="#10233f" font-size="11">DRAM</text>
  <line x1="230.0" y1="128.0" x2="250.0" y2="128.0" stroke="#3a5a8c" stroke-width="1.6"/>
  <polygon points="250.0,128.0 243.0,131.8 243.0,124.2" fill="#3a5a8c"/>
  <text x="180.0" y="172.0" text-anchor="middle" fill="#2e7d32" font-size="10">mostly hits, fast</text>
  <rect x="350.0" y="40.0" width="300.0" height="170.0" fill="none" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="500.0" y="62.0" text-anchor="middle" fill="#10233f" font-size="12" font-weight="bold">Our core</text>
  <rect x="378.0" y="112.0" width="70.0" height="36.0" fill="#eaf0fa" stroke="#1a3a6b" stroke-width="1.3"/>
  <text x="413.0" y="135.0" text-anchor="middle" fill="#10233f" font-size="11">Core</text>
  <line x1="448.0" y1="130.0" x2="518.0" y2="130.0" stroke="#3a5a8c" stroke-width="1.6"/>
  <polygon points="518.0,130.0 511.0,133.8 511.0,126.2" fill="#3a5a8c"/>
  <rect x="520.0" y="106.0" width="110.0" height="48.0" fill="#f2f6fc" stroke="#1a3a6b" stroke-width="1.3"/>
  <text x="575.0" y="126.0" text-anchor="middle" fill="#10233f" font-size="11">BRAM / SDRAM</text>
  <text x="575.0" y="144.0" text-anchor="middle" fill="#10233f" font-size="9">(no cache)</text>
  <text x="500.0" y="180.0" text-anchor="middle" fill="#b23b3b" font-size="10">every access pays the full latency</text>
</svg>

This has clear **consequences** – honestly stated:

| Aspect | Without cache (our core) |
|--------|--------------------------|
| **Build effort** | low – no tag memory, no replacement, no dirty/valid bookkeeping |
| **Verification** | simple – every access can be followed *directly*, no hidden cache state |
| **Coherence** | no problem – there is only a single view of memory |
| **Speed** | slower – every instruction pays the full memory latency, especially with SDRAM |

At a **27 MHz** clock and with the learning goal of this project, that is **perfectly fine**.
The purpose is to build an *understandable, correct* processor, not a
fast one. A cache would make the core considerably more complicated (its own memory,
its own FSM, coherence considerations, new sources of bugs) – effort that does not serve
the learning goal. The same stance as with "multi-cycle instead of pipeline" from [G5](G5-pipelining-timing.md):
**simplicity and correctness before speed.**

🔧 **Real project note – no I-cache, hence no `fence.i` needed.** RISC-V has the
instruction `fence.i` (from the **Zifencei** extension). It makes sure that
freshly *written* code is really executed – needed exactly when
an **instruction cache** holds an *old* copy of the code after the data path has
already changed memory (classically when loading or self-modifying
code). Because our core has **no I-cache**, this discrepancy cannot arise at all:
the next fetch *always* reads the current memory contents. That is why
our SBI firmware needs **no `fence.i`/Zifencei** – a concrete example
of how omitting the cache *simplifies* the system, not just slows it down.

📐 **Outlook – where a cache would attach:**

<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 680 210" font-family="DejaVu Sans, Arial" font-size="12">
  <text x="40.0" y="36.0" text-anchor="start" fill="#10233f" font-size="12" font-weight="bold">Today:</text>
  <rect x="60.0" y="44.0" width="90.0" height="40.0" fill="#eaf0fa" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="105.0" y="69.0" text-anchor="middle" fill="#10233f" font-size="12">Fetch</text>
  <line x1="150.0" y1="64.0" x2="418.0" y2="64.0" stroke="#b23b3b" stroke-width="1.6"/>
  <polygon points="418.0,64.0 411.0,67.8 411.0,60.2" fill="#b23b3b"/>
  <text x="284.0" y="54.0" text-anchor="middle" fill="#b23b3b" font-size="10">full &#8211; every instruction</text>
  <rect x="420.0" y="44.0" width="120.0" height="40.0" fill="#f2f6fc" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="480.0" y="69.0" text-anchor="middle" fill="#10233f" font-size="12">SDRAM</text>
  <text x="40.0" y="128.0" text-anchor="start" fill="#10233f" font-size="12" font-weight="bold">With I-cache:</text>
  <rect x="60.0" y="136.0" width="90.0" height="40.0" fill="#eaf0fa" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="105.0" y="161.0" text-anchor="middle" fill="#10233f" font-size="12">Fetch</text>
  <line x1="150.0" y1="156.0" x2="228.0" y2="156.0" stroke="#3a5a8c" stroke-width="1.6"/>
  <polygon points="228.0,156.0 221.0,159.8 221.0,152.2" fill="#3a5a8c"/>
  <rect x="230.0" y="136.0" width="120.0" height="40.0" fill="#f2f6fc" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="290.0" y="161.0" text-anchor="middle" fill="#10233f" font-size="12">I-cache</text>
  <text x="290.0" y="126.0" text-anchor="middle" fill="#2e7d32" font-size="10">mostly hits (loops)</text>
  <line x1="350.0" y1="156.0" x2="478.0" y2="156.0" stroke="#b23b3b" stroke-width="1.6"/>
  <polygon points="478.0,156.0 471.0,159.8 471.0,152.2" fill="#b23b3b"/>
  <text x="414.0" y="146.0" text-anchor="middle" fill="#b23b3b" font-size="10">Miss</text>
  <rect x="480.0" y="136.0" width="120.0" height="40.0" fill="#f2f6fc" stroke="#1a3a6b" stroke-width="1.5"/>
  <text x="540.0" y="161.0" text-anchor="middle" fill="#10233f" font-size="12">SDRAM</text>
</svg>

The most obvious first step would be a small **instruction cache (I-cache)**.
Loops in particular – where the same few instructions are fetched from SDRAM
thousands of times – would benefit massively, because the *temporal* locality of code is very high.
That would remain a self-contained, not-small sub-project (including `fence.i`,
as soon as code can change) and is noted as a possible extension in the outlook,
[Chapter 21](21-debugging-ausblick.md). As of today: deliberately not built.

## G9.10 Cache ≠ MMU: Two Separate Things

A common mistake in thinking: lumping cache and **MMU** (memory management unit) together,
because both do "something with addresses and memory". But they solve
**completely different problems**:

| | **MMU** | **Cache** |
|--|---------|-----------|
| **Task** | **translate** addresses (virtual → physical) | **speed up** accesses |
| **Motive** | protection & isolation (each process its own address space) | hide latency (memory wall) |
| **Effect on the result** | changes *which* physical address is hit | changes only *how fast* – the datum is the same |
| **If you leave it out…** | …there is no virtual memory/protection | …everything runs correctly, just slower |

You can have the two **independently**: an MMU without a cache (our case – we *do* have
an Sv32 MMU, see [Chapter 11](11-mmu-sv32.md) and the code walkthrough
[K4](K4-code-mmu.md), but *no* cache) or a cache without an MMU. That a CPU
has both does not mean they are the same thing.

💡 **How do they work together?** In big CPUs the MMU and cache sit *one after the other*
in the access path: first the MMU translates the virtual address into a physical one (and
uses its *own* small cache for that, the **TLB** – translation lookaside buffer),
then the data cache looks up with that address. Two separate accelerators that work
in sequence: the TLB speeds up *translating*, the cache *fetching*.

## G9.11 Summary

- The **memory wall**: CPUs became much faster, DRAM **latency** hardly at all. A
  main-memory access costs hundreds of CPU cycles – fast memory is only available small
  and expensive.
- **Locality** (temporal + spatial) is the reason why a small fast
  memory can intercept many accesses – real programs often hit > 90 %.
- A **cache** keeps **cache lines** (32/64 bytes) close to the CPU: **hit** = fast,
  **miss** = reload from main memory. Address = **tag / index / offset**.
- Placement: **direct-mapped** (simple, conflicts) ↔ **associative** (flexible,
  more expensive). Writing: **write-through** ↔ **write-back** (+ dirty bit). Eviction:
  **LRU** & co.
- The **memory hierarchy** (registers → L1 → L2 → L3 → DRAM → disk) follows one
  principle: *every level caches the one below* – and creates the illusion of "fast and
  large at the same time".
- **Honest project relevance:** our core has **no cache** – every instruction/
  data access goes directly to BRAM/SDRAM. That is slower, but simple to build
  and to verify; at 27 MHz and with this learning goal perfectly fine. Because there is
  no I-cache, the SBI firmware needs **no `fence.i`/Zifencei**. An
  I-cache would be a possible extension ([Chapter 21](21-debugging-ausblick.md)).
- **Cache ≠ MMU:** the MMU *translates* addresses (protection), the cache *speeds things up*
  (latency) – separate things (see [K4](K4-code-mmu.md)).

---

*Continue with [Chapter 21 – Debugging and Outlook](21-debugging-ausblick.md) for the
possible extensions – or back to the code walkthrough of the MMU in
[K4](K4-code-mmu.md).*
