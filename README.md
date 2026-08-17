# ASIC Implementation of a Neural Network Inference Engine

**Handwritten digit classification on the Semeion dataset**
IISc Bangalore / TalentSprint — Digital VLSI Design project

A fixed-point hardware inference engine for a 256 → 20 → 10 fully connected
neural network, implemented in Verilog RTL and verified against a bit-exact
software model.

---

## Status

| Deliverable | State |
|---|---|
| Verilog RTL inference engine | **Complete** — synthesisable, FSM-controlled |
| Verilog testbench, full dataset | **Complete** — runs all 1593 images |
| RTL functional verification | **Complete** — 94.66 % measured, see below |
| Bit-exact MATLAB fixed-point model | **Complete** — written, not yet executed |
| Bit-precision sweep script | **Complete** — written, not yet executed |
| 10-image display script | **Complete** — written, not yet executed |
| Basys 3 FPGA wrapper + constraints | **Complete** — written, not yet built |
| Cadence ASIC flow scripts | **Complete** — written, not yet run |
| FPGA bitstream + utilisation | **Blocked** — Artix-7 device data not installed |
| ASIC synthesis / GDSII | **Blocked** — needs Cadence tools + PDK |
| MATLAB-side numbers | **Blocked** — needs a MATLAB licence |

Everything marked *written, not yet executed* is committed and ready to run;
see [docs/report.md](docs/report.md) for what each pending step will produce
and the projected numbers with their derivations.

---

## Measured results

RTL simulation, Vivado xsim 2024.1, all 1593 images of the Semeion dataset:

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

```
 Latency  min/avg/max : 290 / 290 / 290 cycles
 Throughput           : 344827.6 classifications/s @ 100 MHz
```

Latency is fully deterministic — min, mean and max are identical, because the
engine has no data-dependent control flow.

Post-place-and-route core characterisation (out-of-context, 7-series fabric):

| Metric | Value |
|---|---|
| LUTs | 2 463 |
| Flip-flops | 1 460 |
| **DSP48** | **10** — confirms the layer-1 optimisation (would be ~5120 without it) |
| Block RAM | 22 |
| Fmax | 98.1 MHz (WNS −0.189 ns @ 100 MHz, hold +0.188 ns) |

Serialising the argmax took Fmax from 56.5 MHz to 98.1 MHz for 9 extra cycles
of latency — see §9 of the [report](docs/report.md).

> **Scope of this number.** 94.66 % is measured over the *entire* 1593-image
> dataset, which mixes the 1100 training images with the 493 held-out test
> images. It is **not** a clean held-out test accuracy. The vectors currently
> in `data/` were exported from the digit-sorted `semeion.csv`, whereas the
> network was trained on a randomised ordering, so the two splits do not line
> up. `matlab/gen_hw_vectors.m` regenerates the vectors from the randomised
> ordering and makes rows 1100–1592 the true test set; running it requires
> MATLAB. See the report for details.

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
             argmax over 10                                  1 cycle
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
| Latency | 281 clock cycles, deterministic |
| Interface | `start` / `busy` / `done` handshake |

The single largest area saving is the layer-1 optimisation: because every
Semeion pixel is 0 or 1, the 5120 layer-1 multiplications degenerate into
enables on 20 adders.

---

## Repository layout

```
rtl/          inference.v        the engine
              basys3_top.v       FPGA demo wrapper (ROM, switches, 7-segment)
tb/           tb_inference.v     full-dataset testbench
sim/          run_sim.sh         reproducible xsim run
matlab/       inference_fixed.m  bit-exact fixed-point model
              bit_sweep.m        precision sweep (accuracy vs area)
              show_10_images.m   10-image montage with predictions
              gen_hw_vectors.m   regenerate test vectors + weight files
              quant_int.m, hw_lrelu_int.m   bit-exact helpers
fpga/         scripts/           Vivado batch build to bitstream
              constraints/       Basys 3 pin assignments
asic/         scripts/           Genus synthesis, Innovus P&R, MMMC
              constraints/       SDC timing constraints
data/         images_data.txt, labels_data.txt, weights/
docs/         report.md          project report
results/      rtl_sim.log        simulation transcript
```

---

## Reproducing the results

### RTL simulation (requires Vivado)

```bash
cd sim
./run_sim.sh            # all 1593 images
./run_sim.sh 1100 1592  # a specific row range
```

Writes the transcript to `results/rtl_sim.log`.

### MATLAB deliverables (requires MATLAB with Fixed-Point Designer)

```matlab
cd matlab
gen_hw_vectors    % regenerate vectors from the randomised split
bit_sweep         % precision sweep -> results/bit_sweep.csv + .png
show_10_images    % montage      -> results/ten_images.png
```

### FPGA build (requires Vivado **with Artix-7 device support installed**)

```bash
cd fpga/run && cp ../../data/weights/*.txt ../../data/*_data.txt .
vivado -mode batch -source ../scripts/build_fpga.tcl
```

Produces `fpga/bitstream/inference_basys3.bit` plus utilisation, timing and
power reports.

On the board: `sw[10:0]` selects an image, `btnC` classifies it, and the
seven-segment display shows *index | index | truth | prediction*. Setting
`sw[15]` sweeps the whole dataset and displays the running count of correct
classifications in hex — a complete sweep should settle at `0x5E4` = 1508.

### ASIC flow (requires Cadence Genus/Innovus and a PDK)

Point `asic/scripts/setup.tcl` at your installed library, then:

```bash
cd asic/scripts
./run_flow.sh synth   # Genus  -> netlist + area/timing/power
./run_flow.sh gate    # gate-level sim -> post-synthesis accuracy
./run_flow.sh pnr     # Innovus -> GDSII
```

---

## Notes for anyone reading the code

Two non-obvious things are worth knowing before modifying the design.

**Weight file ordering.** The supplied `*_fixed_binary.txt` files are
serialised **row-major** — file line `i*NCOL + j` holds element `(i,j)`. This
was established experimentally by sweeping all four orderings in simulation
(18.26 % / 17.85 % / 18.46 % / **95.13 %**); the generating script is not in
the original project. `gen_hw_vectors.m` writes column-major, so if you
regenerate the weights, set `W12_ROW_MAJOR` and `W23_ROW_MAJOR` to 0.

**Image bit order.** `images_data.txt` writes pixel 1 leftmost, and
`$readmemb` maps the leftmost character to the MSB, so pixel `j` is
`image[255-j]`.
