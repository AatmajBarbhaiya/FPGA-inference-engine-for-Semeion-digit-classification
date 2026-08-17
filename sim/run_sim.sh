#!/usr/bin/env bash
#=============================================================================
# run_sim.sh -- RTL simulation of the inference engine with Vivado xsim
#
#   ./run_sim.sh            full dataset, all 1593 images
#   ./run_sim.sh 1100 1592  a specific row range
#
# Writes the transcript to ../results/rtl_sim.log
#
# Requires Vivado on PATH, or edit VIVADO_BIN below.
#=============================================================================

set -euo pipefail

VIVADO_BIN="${VIVADO_BIN:-/c/Xilinx/Vivado/2024.1/bin}"
export PATH="$VIVADO_BIN:$PATH"

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
ROOT="$(cd "$HERE/.." && pwd)"
RUN="$HERE/run"

LO="${1:-0}"
HI="${2:-1592}"

mkdir -p "$RUN" "$ROOT/results"
cd "$RUN"

# inference.v resolves $readmemb relative to the launch directory
cp -f "$ROOT/data/weights/"*.txt .
cp -f "$ROOT/data/images_data.txt" .
cp -f "$ROOT/data/labels_data.txt" .

# apply the requested row range to a scratch copy of the testbench
sed -e "s/parameter integer TEST_LO  = [0-9]*;/parameter integer TEST_LO  = ${LO};/" \
    -e "s/parameter integer TEST_HI  = [0-9]*;/parameter integer TEST_HI  = ${HI};/" \
    "$ROOT/tb/tb_inference.v" > tb_run.v

echo "### compiling"
xvlog "$ROOT/rtl/inference.v" tb_run.v

echo "### elaborating"
xelab tb_inference -s tb_snap --debug typical

echo "### simulating rows ${LO}..${HI}"
xsim tb_snap -runall | tee "$ROOT/results/rtl_sim.log"

echo
echo "### transcript saved to results/rtl_sim.log"
grep -E "TEST ACCURACY|Latency|Correct" "$ROOT/results/rtl_sim.log" || true
