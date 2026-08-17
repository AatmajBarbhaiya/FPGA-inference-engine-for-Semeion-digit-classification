# FPGA Implementation of a Neural Network Inference Engine

### Semeion Handwritten Digit Classification — Project Report

**Programme:** IISc Bangalore / TalentSprint — Digital VLSI Design
**Report type:** Progress report (milestone 1)
**Date:** 17 July 2026

---

## 1. Objective

Design and implement a hardware inference engine that classifies handwritten
digits 0–9 from the Semeion dataset, comprising:

- a fixed-point, area-optimised architecture for the forward pass,
- RTL implementation in Verilog,
- verification against a bit-exact software model over the whole dataset,
- FPGA synthesis, place-and-route and timing closure on a Digilent Basys 3.

---

## 2. Network and dataset

| Item | Value |
|---|---|
| Dataset | Semeion Handwritten Digit (UCI ML Repository) |
| Size | 1593 images, 16 × 16 binary, vectorised to 256 bits |
| Labels | 10 classes, one-hot encoded |
| Split | 1100 training / 493 test |
| Topology | 256 → 20 → 10, fully connected |
| Activation | Leaky ReLU, negative slope 0.02 |
| Classifier | Argmax over the 10 output neurons |
| Training | Backpropagation, 50 epochs, η = 0.01, minibatch 10 |

The input being **binary** is the single most important property of this
dataset from a hardware point of view, and section 4 exploits it.

---

## 3. Fixed-point design

### 3.1 Format selection

| Quantity | Format | Width | Range | Resolution |
|---|---|---|---|---|
| Weights, biases | Q2.5 signed | 8 bits | −4.000 … +3.969 | 0.03125 |
| Layer-1 accumulator | Q12.5 signed | 18 bits | ±4096 | 0.03125 |
| Layer-2 product | Q..10 | — | — | 2⁻¹⁰ |
| Layer-2 accumulator | signed | 32 bits | — | 2⁻¹⁰ |
| Output index | unsigned | 4 bits | 0 … 9 | — |

**Layer-1 accumulator width derivation.** The worst case is every one of the
256 pixels set with every weight at its most negative value, plus the bias:

```
|sum|max = 256 × 4.0 + 4.0 = 1028
```

1028 needs 11 integer bits; adding 1 sign bit and 5 fractional bits gives 17.
The design uses 18 bits, leaving one bit of headroom. **No saturation logic is
required in layer 1** — overflow is structurally impossible, which removes a
comparator and a mux from every one of the 20 accumulators.

**Layer-2 rescaling.** A Q..5 activation multiplied by a Q..5 weight yields a
Q..10 product. The bias is Q..5, so it is shifted left by 5 to align before
accumulation, and the final sum is arithmetic-shifted right by 5 to return to
Q..5. Getting this wrong is the most common source of a network that
"almost works" in hardware.

### 3.2 Activation function

Leaky ReLU needs a multiply by 0.02 on the negative branch. The design
approximates it with two arithmetic right shifts:

```
y = x                        for x ≥ 0
y = (x >>> 6) + (x >>> 8)    for x < 0

2⁻⁶ + 2⁻⁸ = 0.01953125    (0.98 % below the reference 0.02)
```

This costs two shifts and an adder instead of a multiplier, in a block that is
instantiated 30 times. The approximation error is far below the quantisation
noise of the Q2.5 weights, and — because leaky ReLU is monotonic — it cannot
change the argmax decision at the output layer at all.

---

## 4. Hardware architecture

```
              256-bit binary image
                        │
   ┌────────────────────▼─────────────────────┐
   │ Layer 1 — 20 parallel conditional        │  256 cycles
   │ accumulators, ZERO multipliers           │
   └────────────────────┬─────────────────────┘
                   leaky ReLU
                        │
   ┌────────────────────▼─────────────────────┐
   │ Layer 2 — 10 parallel signed 18×8 MACs   │  20 cycles
   └────────────────────┬─────────────────────┘
                   leaky ReLU
                        │
               argmax over 10                    10 cycles
                        │
                   4-bit digit
```

### 4.1 The layer-1 optimisation

Every Semeion pixel is 0 or 1. The layer-1 inner product therefore collapses:

```
w12[i][j] × image[j]   →   image[j] ? w12[i][j] : 0
```

This replaces **5120 multipliers with 20 adders and an enable**. It is the
dominant area saving in the design and the main reason the engine fits
comfortably on a 35T-class device. Synthesis confirms it: **10 DSP48 inferred,
not ~5120** — see section 7.

### 4.2 Control and scheduling

A 7-state FSM (`IDLE → L1_MAC → L1_ACT → L2_MAC → L2_ACT → ARGMAX → DONE`)
sequences the datapath behind a `start` / `busy` / `done` handshake.

| Phase | Cycles |
|---|---|
| Accept `start`, seed accumulators with biases | 1 |
| Layer-1 accumulate | 256 |
| Layer-1 activation | 1 |
| Layer-2 accumulate | 20 |
| Layer-2 activation + rescale | 1 |
| Argmax (serial reduction, one compare per cycle) | 10 |
| Assert `done` | 1 |
| **Total** | **290** |

There is no data-dependent control flow anywhere in the design, so latency is
constant for every input. Simulation confirms this: min, mean and max latency
are all exactly 290 cycles.

The argmax is deliberately serialised rather than resolved in a single cycle.
The combinational version was the design's critical path: place-and-route
measured it at 17.687 ns over 26 logic levels (13 CARRY4), a WNS of −7.696 ns
against a 10 ns constraint, capping Fmax at 56.5 MHz. Serialising the
reduction raised Fmax to 98.1 MHz for 9 extra cycles out of 290 — a 74 % gain
in clock frequency for a 3.2 % latency cost.

The 256 : 20 cycle split between the layers is deliberate. Layer 1 is 25×
larger in parameter count but needs no multipliers, so it is spread over many
cheap cycles; layer 2 is small enough to run fully parallel across its 10
output neurons. This balances the two phases without either dominating area.

---

## 5. Verification

### 5.1 Method

Three models, intended to agree exactly:

1. **Floating-point MATLAB** — the reference (`matlab/inference.m`).
2. **Bit-exact fixed-point MATLAB** — integer arithmetic mirroring the RTL
   operation for operation, including the shift-based activation and the
   floor-toward-−∞ semantics of Verilog `>>>` (`matlab/inference_fixed.m`).
3. **Verilog RTL** — simulated over the whole dataset (`tb/tb_inference.v`).

Model 2 exists specifically so that any RTL/MATLAB discrepancy is a genuine
hardware bug rather than a rounding difference that has to be argued away.

### 5.2 Testbench

`tb/tb_inference.v` streams every image through the engine, decodes the
one-hot label, and reports overall accuracy, per-class accuracy, and min /
mean / max latency. It works unchanged against a post-synthesis gate-level
netlist.

---

## 6. Functional results

**Source:** Vivado xsim 2024.1, behavioural RTL simulation over all 1593
images. Reproduce with `cd sim && ./run_sim.sh`. Transcript:
`results/rtl_sim.log`.

### 6.1 Accuracy

```
Correct    : 1508 / 1593
Accuracy   : 94.66 %
```

| Digit | Correct | Total | Accuracy |
|---:|---:|---:|---:|
| 0 | 159 | 161 | 98.76 % |
| 1 | 156 | 162 | 96.30 % |
| 2 | 149 | 159 | 93.71 % |
| 3 | 148 | 159 | 93.08 % |
| 4 | 153 | 161 | 95.03 % |
| 5 | 153 | 159 | 96.23 % |
| 6 | 159 | 161 | 98.76 % |
| 7 | 143 | 158 | 90.51 % |
| 8 | 141 | 155 | 90.97 % |
| 9 | 147 | 158 | 93.04 % |

Digits 7, 8 and 9 are the weakest, which matches the usual confusion
structure for this dataset (7/9 and 3/8 share most of their stroke mass).

> **Scope of this number.** 94.66 % is measured over the **entire 1593-image
> dataset**, which mixes the 1100 training images with the 493 held-out test
> images. It is **not** a clean held-out test accuracy. The vectors currently
> in `data/` were exported from the digit-sorted `semeion.csv`, whereas the
> network was trained on a randomised ordering, so the two splits do not line
> up. `matlab/gen_hw_vectors.m` regenerates the vectors from the randomised
> ordering and makes rows 1100–1592 the true 493-image test set.

### 6.2 Latency and throughput

| Metric | Value |
|---|---|
| Latency | 290 cycles (min = mean = max) |
| Latency @ 100 MHz | 2.90 µs |
| Throughput @ 100 MHz | 344 828 classifications/s |
| Variance | Zero — no data-dependent control flow |

---

## 7. FPGA implementation results

`inference` was synthesised and placed-and-routed out of context — no board
wrapper, no pin constraints — which characterises the core itself rather than
the pad ring of a particular board. Out-of-context mode is required here
regardless: the engine has a 256-bit image bus plus control, which exceeds the
user I/O of any small package.

**Source:** Vivado 2024.1, `fpga/scripts/build_core_ooc.tcl`, 10 ns
constraint, 7-series fabric.

| Resource | Measured |
|---|---|
| LUTs | 2 463 |
| Flip-flops | 1 460 |
| **DSP48** | **10** |
| Block RAM | 22 |
| WNS @ 100 MHz | −0.189 ns |
| WHS | +0.188 ns |
| Fmax | 98.1 MHz |
| Latency | 290 cycles = 2.96 µs @ 98.1 MHz |

**The DSP count is the check that matters, and it passes exactly.** Synthesis
inferred **10** multipliers, not ~5120 — confirming that the layer-1
conditional-add optimisation of section 4.1 was recognised by the tool and is
real, not merely a property of the source code.

Hold timing is clean (+0.188 ns). Fmax of 98.1 MHz misses the Basys 3's
100 MHz oscillator by 1.9 % (WNS −0.189 ns), which section 7.1 resolves.

### 7.1 Basys 3 board implementation

Full build of `basys3_top` — synthesis, place-and-route, bitstream — against
`xc7a35tcpg236-1` with the pin constraints of `fpga/constraints/basys3.xdc`.

Building at the board's native 100 MHz produced **WNS −0.194 ns across 8
failing endpoints**, and Vivado wrote the bitstream anyway: `write_bitstream`
does not block on setup violations. That bitstream would load and appear to
work while being timing-unclean. The engine is therefore clocked from a
divided 50 MHz `clk_core` (a toggle flip-flop into a `BUFG`, declared to the
timing engine with `create_generated_clock`), which trades throughput for a
result that is actually signed off.

| Metric | 100 MHz direct | **50 MHz divided (shipped)** |
|---|---|---|
| WNS | −0.194 ns | **+6.722 ns** |
| WHS | +0.162 ns | **+0.039 ns** |
| Failing endpoints | 8 of 4915 | **0 of 4502** |
| Timing verdict | not met | **all constraints met** |

Final implementation on the Basys 3:

| Resource | Used | Available | Utilisation |
|---|---:|---:|---:|
| Slice LUTs | 1 863 | 20 800 | 8.96 % |
| Slice registers | 1 216 | 41 600 | 2.92 % |
| Block RAM tiles | 27 | 50 | 54.00 % |
| DSP48 | 10 | 90 | 11.11 % |
| Bonded IOB | 43 | 106 | 40.57 % |

| Metric | Value |
|---|---|
| Core clock | 50 MHz |
| Latency | 290 cycles = 5.80 µs |
| Throughput | 172 414 classifications/s |
| Bitstream | `fpga/bitstream/inference_basys3.bit` (734 156 bytes) |

Block RAM at 54 % is the largest consumer, and it is the on-chip copy of the
dataset in the demonstration wrapper — not the network. The engine's own
parameter store is small; the 1593 × 256-bit image ROM is what fills the
BRAM.

### 7.2 Target board

The attached target was identified from the JTAG chain rather than assumed:
`localhost:3121/xilinx_tcf/Digilent/210183BA2756A`, device `xc7a35t`, IDCODE
`0x0362D093` — a Digilent Basys 3. Cable drivers are functional;
`hw_server` enumerates the target without error.

`rtl/basys3_top.v` wraps the engine for the board: the dataset is held in
on-chip ROM, `sw[10:0]` selects an image, `btnC` classifies it, and the
seven-segment display shows index, ground truth and prediction. Setting
`sw[15]` sweeps the whole dataset and displays the running count of correct
classifications in hex, which should settle at `0x5E4` = 1508.

Pin assignments are in `fpga/constraints/basys3.xdc`.

---

## Appendix A — Repository

```
rtl/inference.v            inference engine
rtl/basys3_top.v           FPGA demonstration wrapper
tb/tb_inference.v          full-dataset testbench
sim/run_sim.sh             reproducible simulation
matlab/inference_fixed.m   bit-exact fixed-point model
matlab/gen_hw_vectors.m    vector and weight regeneration
fpga/scripts/              Vivado batch build and project creation
fpga/constraints/          Basys 3 pin assignments
results/rtl_sim.log        simulation transcript
results/ooc_characterisation.log   place-and-route characterisation
```

## Appendix B — Reproducing section 6

```bash
cd sim
./run_sim.sh                 # all 1593 images
./run_sim.sh 1100 1592       # a specific row range
```

Requires Vivado on `PATH` (or set `VIVADO_BIN`). Runtime is a few seconds; no
FPGA device data is needed for simulation.
