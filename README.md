# FPGA Implementation of a Neural Network Inference Engine

**Handwritten digit classification on the Semeion dataset**
IISc Bangalore / TalentSprint — Digital VLSI Design project

A fixed-point hardware inference engine for a 256 → 20 → 10 fully connected
neural network: Verilog RTL, verified over the full dataset against a
bit-exact software model, and implemented on a Digilent Basys 3.

---

## Results

Test vectors are exported from the randomised ordering the network was trained
on, so rows 0–1099 are the training set and rows 1100–1592 are the 493
held-out images.

| Split | Images | Correct | Accuracy |
|---|---:|---:|---:|
| **Held-out test** | 493 | 430 | **87.22 %** |
| Training | 1100 | 1078 | 98.00 % |
| Full dataset | 1593 | 1508 | 94.66 % |

**The requirement is > 85 %; the held-out test set gives 87.22 %.** The
full-dataset figure mixes training and test images and is therefore
optimistic — it is not the number to quote.

Latency is **290 cycles**, identical for every input (min = mean = max),
because the engine has no data-dependent control flow.

### Basys 3 implementation

Full build of `basys3_top` against `xc7a35tcpg236-1`, timing signed off:

| Resource | Used | Available | Utilisation |
|---|---:|---:|---:|
| Slice LUTs | 1 863 | 20 800 | 8.96 % |
| Slice registers | 1 216 | 41 600 | 2.92 % |
| Block RAM tiles | 27 | 50 | 54.00 % |
| **DSP48** | **10** | 90 | 11.11 % |
| Bonded IOB | 43 | 106 | 40.57 % |

| Metric | Value |
|---|---|
| Timing | **All constraints met** — WNS +6.722 ns, WHS +0.039 ns, 0 failing endpoints |
| Core clock | 50 MHz (divided from the board's 100 MHz) |
| Latency | 290 cycles = 5.80 µs |
| Bitstream | `fpga/bitstream/inference_basys3.bit` |

The **DSP count of 10** is the number that matters: it confirms the layer-1
optimisation was actually inferred by the tool. A naive implementation would
report ~5120.

Two measurements drove the design:

- **The argmax was the critical path.** Resolving it combinationally measured
  17.687 ns over 26 logic levels, capping Fmax at 56.5 MHz. Serialising it to
  one compare per cycle raised Fmax to **98.1 MHz** for 9 extra cycles out of
  290 — a 74 % frequency gain for a 3.2 % latency cost.
- **100 MHz does not close.** At the board's native clock the design misses
  setup by 0.194 ns on 8 endpoints, and Vivado writes a bitstream anyway
  (`write_bitstream` does not block on setup violations). The core therefore
  runs from a divided 50 MHz clock so the shipped build is genuinely clean.

---

## Architecture

```
        256-bit binary image
                 |
        [ layer 1: 20 parallel conditional accumulators ]   256 cycles
                 |                    no multipliers: the image is binary,
             leaky ReLU               so w*x collapses to an enable
                 |
        [ layer 2: 10 parallel signed MACs ]                20 cycles
                 |
             leaky ReLU
                 |
             argmax over 10                                  10 cycles
                 |
            4-bit digit
```

| Property | Value |
|---|---|
| Topology | 256 → 20 → 10, fully connected |
| Activation | Leaky ReLU, negative slope 2⁻⁶ + 2⁻⁸ = 0.01953 (≈ 0.02) |
| Number format | Signed Q2.5 weights (8-bit), Q12.5 layer-1 accumulator (18-bit) |
| Layer-1 multipliers | **0** — binary input reduces w·x to a conditional add |
| Layer-2 multipliers | 10 × signed 18 × 8 |
| Latency | 290 clock cycles, deterministic |
| Interface | `start` / `busy` / `done` handshake |

The single largest area saving is the layer-1 optimisation: because every
Semeion pixel is 0 or 1, the 5120 layer-1 multiplications degenerate into
enables on 20 adders.

---

## Repository layout

```
rtl/          inference.v          the engine
              basys3_top.v         board wrapper (ROM, switches, 7-segment)
tb/           tb_inference.v       full-dataset testbench
sim/          run_sim.sh           reproducible xsim run
matlab/       inference_fixed.m    bit-exact fixed-point model
              bit_sweep.m          precision sweep (accuracy vs area)
              show_10_images.m     10-image montage with predictions
              gen_hw_vectors.m     regenerate test vectors + weight files
              quant_int.m, hw_lrelu_int.m   bit-exact helpers
tools/        MatFile.ps1          MAT v5/v7 array reader
              gen_hw_vectors.ps1   regenerate test vectors + weight files
fpga/         scripts/             Vivado batch build, project creation
              constraints/         Basys 3 pin assignments
              bitstream/           built bitstream
              reports/             synthesis and implementation reports
data/         images_data.txt, labels_data.txt, weights/
docs/         report.md, report.pdf
results/      simulation transcripts
```

---

## Reproducing the results

### RTL simulation (requires Vivado)

```bash
cd sim
./run_sim.sh 1100 1592   # held-out test set  -> 87.22 %
./run_sim.sh 0 1099      # training set       -> 98.00 %
./run_sim.sh             # all 1593 images    -> 94.66 %
```

Writes the transcript to `results/rtl_sim.log`.

### Regenerating test vectors and weight files

```powershell
cd tools
.\gen_hw_vectors.ps1              # s8.5, row-major
.\gen_hw_vectors.ps1 -WL 6 -FL 4  # any other precision
```

Reads `semeion_data_randomized.mat` and `trained_params.mat` directly and
writes `data/images_data.txt`, `data/labels_data.txt` and the weight files.
The MATLAB equivalent is `matlab/gen_hw_vectors.m`.

### FPGA build

```bash
cd fpga/run && cp ../../data/weights/*.txt ../../data/*_data.txt .
vivado -mode batch -source ../scripts/build_fpga.tcl
```

Produces `fpga/bitstream/inference_basys3.bit` plus utilisation, timing, power
and DRC reports. Requires Vivado with Artix-7 device support installed.

To work in the GUI instead:

```bash
cd fpga/scripts
vivado -mode batch -source create_project.tcl
# then open fpga/vivado_project/semeion_nn.xpr
```

### Running on the board

Program `fpga/bitstream/inference_basys3.bit` via *Open Hardware Manager →
Auto Connect → Program Device*.

| Control | Effect |
|---|---|
| `sw[10:0]` | image index 0–1592 |
| `btnC` | classify the selected image |
| `btnU` | reset |
| `sw[15]` | auto-sweep the whole dataset |

In manual mode the seven-segment display reads *index-hi | index-lo | truth |
prediction*, and `LED[1]` lights on a match. In sweep mode it shows the
running count of correct classifications in hex; a complete sweep settles at
`0x5E4` = 1508, and `LED[15]` lights when it finishes.

---

## Notes for anyone reading the code

**Weight file ordering.** The `*_fixed_binary.txt` files are serialised
**row-major** — file line `i*NCOL + j` holds element `(i,j)`, matching the
`W12_ROW_MAJOR` / `W23_ROW_MAJOR` = 1 defaults in `rtl/inference.v`. The
ordering carried no documentation and the original generating script is
absent, so it was established experimentally by sweeping all four
possibilities in simulation: 18.26 % / 17.85 % / 18.46 % / **95.13 %**.
`tools/gen_hw_vectors.ps1` writes row-major; `matlab/gen_hw_vectors.m` writes
column-major, so if you regenerate with the MATLAB version set both
parameters to 0.

**Image bit order.** `images_data.txt` writes pixel 1 leftmost, and
`$readmemb` maps the leftmost character to the MSB, so pixel `j` is
`image[255-j]`.

**`trained_params.mat` is not the deployed network.** It was written 5.5 hours
before the weight files, and `semeion_top.m` retrains from a fresh random
initialisation on every run, so quantising the `.mat` reproduces neither file
(4660 of 5120 `w12` lines differ, with no saturation involved). The deployed
weights are the ones in `data/weights/`. The train/test split is unaffected,
because training always takes rows 1–1100 of the randomised ordering.
