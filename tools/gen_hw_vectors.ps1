<#
.SYNOPSIS
    Regenerate Verilog test vectors and weight files from the .mat sources,
    without MATLAB.

.DESCRIPTION
    PowerShell equivalent of matlab/gen_hw_vectors.m, using tools/MatFile.ps1
    to read the MAT v7 files directly.

    The point of this script is the TRAIN/TEST SPLIT. The network was trained
    on rows 1..1100 of semeion_data_randomized.mat, but the vectors previously
    shipped in data/ were exported from the digit-sorted semeion.csv. Those
    two orderings do not correspond, so rows 1100..1592 of the old files were
    neither held out nor class-balanced, and no clean test accuracy could be
    measured. Exporting from the randomised ordering makes hardware rows
    1100..1592 exactly the 493 images MATLAB held out.

    Weight ordering: written ROW-MAJOR (file line i*NCOL + j holds element
    (i,j)), matching the W12_ROW_MAJOR / W23_ROW_MAJOR = 1 defaults in
    rtl/inference.v.

.PARAMETER WL   Word length in bits (default 8)
.PARAMETER FL   Fractional bits (default 5)
.PARAMETER OutDir  Destination for images/labels (default ..\data)
.PARAMETER WeightDir  Destination for weight files (default ..\data\weights)
#>

param(
    [int]$WL = 8,
    [int]$FL = 5,
    [string]$OutDir    = '..\data',
    [string]$WeightDir = '..\data\weights',
    [switch]$SkipData
)

Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'

. (Join-Path $PSScriptRoot 'MatFile.ps1')

$matDir = Join-Path $PSScriptRoot '..\matlab'
$OutDir    = (Resolve-Path (Join-Path $PSScriptRoot $OutDir)).Path
$WeightDir = (Resolve-Path (Join-Path $PSScriptRoot $WeightDir)).Path

function Quant-Int {
    <# round(x * 2^FL) with MATLAB's half-away-from-zero, saturated to WL bits #>
    param([double]$X, [int]$WL, [int]$FL)
    $q = [Math]::Round($X * [Math]::Pow(2, $FL), [MidpointRounding]::AwayFromZero)
    $lo = -[Math]::Pow(2, $WL - 1)
    $hi =  [Math]::Pow(2, $WL - 1) - 1
    if ($q -lt $lo) { $q = $lo }
    if ($q -gt $hi) { $q = $hi }
    return [int]$q
}

function To-TwosComplementBinary {
    param([int]$Q, [int]$WL)
    $u = $Q
    if ($u -lt 0) { $u += [int][Math]::Pow(2, $WL) }
    $s = [Convert]::ToString($u, 2)
    return $s.PadLeft($WL, '0')
}

#-----------------------------------------------------------------------------
# 1. Test vectors from the randomised ordering
#-----------------------------------------------------------------------------
if (-not $SkipData) {
    Write-Output "Reading semeion_data_randomized.mat ..."
    $v = Read-MatFile (Join-Path $matDir 'semeion_data_randomized.mat')
    $d = $v['data']
    $nRow = $d.Dims[0]; $nCol = $d.Dims[1]
    Write-Output "  data = $nRow x $nCol"
    if ($nCol -ne 266) { throw "expected 266 columns, got $nCol" }

    $imgLines = New-Object string[] $nRow
    $lblLines = New-Object string[] $nRow
    $sbI = New-Object System.Text.StringBuilder 256
    $sbL = New-Object System.Text.StringBuilder 10

    for ($r = 0; $r -lt $nRow; $r++) {
        [void]$sbI.Clear(); [void]$sbL.Clear()
        for ($c = 0; $c -lt 256; $c++) {
            # column-major: element (r,c) lives at c*nRow + r
            $bit = if ($d.Data[$c * $nRow + $r] -gt 0.5) { '1' } else { '0' }
            [void]$sbI.Append($bit)
        }
        for ($c = 256; $c -lt 266; $c++) {
            $bit = if ($d.Data[$c * $nRow + $r] -gt 0.5) { '1' } else { '0' }
            [void]$sbL.Append($bit)
        }
        $imgLines[$r] = $sbI.ToString()
        $lblLines[$r] = $sbL.ToString()
    }

    [System.IO.File]::WriteAllLines((Join-Path $OutDir 'images_data.txt'), $imgLines)
    [System.IO.File]::WriteAllLines((Join-Path $OutDir 'labels_data.txt'), $lblLines)
    Write-Output "  wrote images_data.txt and labels_data.txt ($nRow rows, randomised order)"

    # class balance of the held-out block, as a sanity check on the split
    $counts = New-Object int[] 10
    for ($r = 1100; $r -lt $nRow; $r++) {
        $lbl = $lblLines[$r]
        for ($k = 0; $k -lt 10; $k++) { if ($lbl[$k] -eq '1') { $counts[9 - $k]++ } }
    }
    Write-Output ("  held-out rows 1100..$($nRow-1) class counts: " + ($counts -join ','))
}

#-----------------------------------------------------------------------------
# 2. Weights and biases
#-----------------------------------------------------------------------------
Write-Output "Reading trained_params.mat ..."
$p = Read-MatFile (Join-Path $matDir 'trained_params.mat')

function Write-WeightsRowMajor {
    param($Var, [string]$Path, [int]$WL, [int]$FL)
    $rows = $Var.Dims[0]; $cols = $Var.Dims[1]
    $lines = New-Object string[] ($rows * $cols)
    $n = 0
    for ($i = 0; $i -lt $rows; $i++) {
        for ($j = 0; $j -lt $cols; $j++) {
            $x = $Var.Data[$j * $rows + $i]      # column-major source
            $q = Quant-Int -X $x -WL $WL -FL $FL
            $lines[$n++] = To-TwosComplementBinary -Q $q -WL $WL
        }
    }
    [System.IO.File]::WriteAllLines($Path, $lines)
    Write-Output ("  wrote {0} ({1} x {2} = {3} lines, row-major)" -f (Split-Path $Path -Leaf), $rows, $cols, $lines.Length)
}

Write-WeightsRowMajor -Var $p['w12'] -Path (Join-Path $WeightDir 'w12_fixed_binary.txt') -WL $WL -FL $FL
Write-WeightsRowMajor -Var $p['w23'] -Path (Join-Path $WeightDir 'w23_fixed_binary.txt') -WL $WL -FL $FL
Write-WeightsRowMajor -Var $p['b12'] -Path (Join-Path $WeightDir 'b12_fixed_binary.txt') -WL $WL -FL $FL
Write-WeightsRowMajor -Var $p['b23'] -Path (Join-Path $WeightDir 'b23_fixed_binary.txt') -WL $WL -FL $FL

Write-Output ("Done (s{0}.{1})." -f $WL, $FL)
