<#
.SYNOPSIS
    Minimal MATLAB MAT-file (v5 / v7) reader in pure PowerShell.

.DESCRIPTION
    Reads numeric arrays out of a .mat file without MATLAB, Python or SciPy.

    Why this exists: the project's train/test split lives inside
    semeion_data_randomized.mat, and the trained weights inside
    trained_params.mat. Without reading those two files the held-out test set
    cannot be identified, so the only accuracy obtainable is over the full
    dataset. This parser removes the MATLAB dependency entirely.

    Format notes (MAT v5 spec, "MAT-File Format" appendix):
      * 128-byte header: 116 bytes ASCII text, 8 bytes subsystem offset,
        2 bytes version (0x0100), 2 bytes endian indicator ("IM" = little).
      * Body is a sequence of data elements, each:
            [uint32 dataType][uint32 numBytes][payload, padded to 8 bytes]
      * Small-element form: if the upper 16 bits of dataType are non-zero,
        then numBytes = dataType >> 16, dataType = dataType & 0xFFFF, and the
        payload is the 4 bytes immediately following - total element is 8
        bytes with no padding.
      * v7 wraps each element as miCOMPRESSED (type 15) holding a zlib
        stream. Windows PowerShell 5.1 runs on .NET Framework, which has
        DeflateStream but not ZLibStream, so the 2-byte zlib header is
        skipped manually and raw DEFLATE is inflated.
      * Numeric arrays arrive as miMATRIX (type 14) with subelements:
        array flags, dimensions, name, then the real part (and optionally an
        imaginary part, which this reader ignores).

    Data is returned in MATLAB's native COLUMN-MAJOR order, matching the
    on-disk layout, together with the dimensions so callers can index it.

.EXAMPLE
    . .\MatFile.ps1
    $vars = Read-MatFile 'trained_params.mat'
    $vars['w12'].Dims     # 20 256
    $vars['w12'].Data     # double[] in column-major order
#>

Set-StrictMode -Version Latest

# MAT data type codes
$script:miINT8   = 1
$script:miUINT8  = 2
$script:miINT16  = 3
$script:miUINT16 = 4
$script:miINT32  = 5
$script:miUINT32 = 6
$script:miSINGLE = 7
$script:miDOUBLE = 9
$script:miINT64  = 12
$script:miUINT64 = 13
$script:miMATRIX = 14
$script:miCOMPRESSED = 15

function Get-MatElementSize {
    param([int]$Type)
    switch ($Type) {
        1  { 1 } 2  { 1 }
        3  { 2 } 4  { 2 }
        5  { 4 } 6  { 4 }
        7  { 4 } 9  { 8 }
        12 { 8 } 13 { 8 }
        default { 1 }
    }
}

function Expand-Zlib {
    <# Inflate a zlib stream by skipping its 2-byte header and using raw DEFLATE. #>
    param([byte[]]$Bytes)

    # zlib header: CMF byte then FLG byte. 0x78 is the usual CMF for deflate/32K.
    $offset = 2
    $inMs  = New-Object System.IO.MemoryStream(,([byte[]]$Bytes[$offset..($Bytes.Length-1)]))
    $ds    = New-Object System.IO.Compression.DeflateStream($inMs, [System.IO.Compression.CompressionMode]::Decompress)
    $outMs = New-Object System.IO.MemoryStream
    $buf   = New-Object byte[] 65536
    while (($n = $ds.Read($buf, 0, $buf.Length)) -gt 0) { $outMs.Write($buf, 0, $n) }
    $ds.Dispose(); $inMs.Dispose()
    $result = $outMs.ToArray()
    $outMs.Dispose()
    return $result
}

function Read-MatTag {
    <# Returns @{Type; NumBytes; DataOffset; TotalSize} for the element at $Offset. #>
    param([byte[]]$Buf, [int]$Offset)

    $raw = [BitConverter]::ToUInt32($Buf, $Offset)
    $upper = $raw -shr 16

    if ($upper -ne 0) {
        # small-element format: 4 bytes of payload live inside the tag
        return @{
            Type       = [int]($raw -band 0xFFFF)
            NumBytes   = [int]$upper
            DataOffset = $Offset + 4
            TotalSize  = 8
        }
    }

    $nbytes = [BitConverter]::ToUInt32($Buf, $Offset + 4)

    # miCOMPRESSED elements are NOT padded to an 8-byte boundary; the next
    # element begins immediately after the deflate stream. Every other type is
    # padded. Treating compressed elements as padded overshoots by up to 7
    # bytes and lands mid-stream, which silently truncates the variable list.
    if ([int]$raw -eq $script:miCOMPRESSED) {
        $total = 8 + [int]$nbytes
    } else {
        $total = 8 + [int](([math]::Ceiling($nbytes / 8.0)) * 8)
    }

    return @{
        Type       = [int]$raw
        NumBytes   = [int]$nbytes
        DataOffset = $Offset + 8
        TotalSize  = $total
    }
}

function ConvertTo-DoubleArray {
    <# Convert a numeric payload of any MAT type into double[]. #>
    param([byte[]]$Buf, [int]$Offset, [int]$NumBytes, [int]$Type)

    $esize = Get-MatElementSize -Type $Type
    $count = [int]($NumBytes / $esize)
    $out   = New-Object double[] $count

    if ($Type -eq $script:miDOUBLE) {
        # fast path: bulk copy, avoids a per-element PowerShell loop
        [System.Buffer]::BlockCopy($Buf, $Offset, $out, 0, $NumBytes)
        return $out
    }

    for ($i = 0; $i -lt $count; $i++) {
        $o = $Offset + $i * $esize
        switch ($Type) {
            1  { $out[$i] = [double][sbyte]$Buf[$o] }
            2  { $out[$i] = [double]$Buf[$o] }
            3  { $out[$i] = [double][BitConverter]::ToInt16($Buf, $o) }
            4  { $out[$i] = [double][BitConverter]::ToUInt16($Buf, $o) }
            5  { $out[$i] = [double][BitConverter]::ToInt32($Buf, $o) }
            6  { $out[$i] = [double][BitConverter]::ToUInt32($Buf, $o) }
            7  { $out[$i] = [double][BitConverter]::ToSingle($Buf, $o) }
            12 { $out[$i] = [double][BitConverter]::ToInt64($Buf, $o) }
            13 { $out[$i] = [double][BitConverter]::ToUInt64($Buf, $o) }
            default { $out[$i] = 0.0 }
        }
    }
    return $out
}

function Read-MatMatrix {
    <# Parse a miMATRIX payload. Returns @{Name; Dims; Data} or $null if unsupported. #>
    param([byte[]]$Buf, [int]$Offset, [int]$NumBytes)

    $end = $Offset + $NumBytes
    $pos = $Offset

    # 1. array flags (miUINT32, 8 bytes)
    $t = Read-MatTag -Buf $Buf -Offset $pos
    $flagsWord = [BitConverter]::ToUInt32($Buf, $t.DataOffset)
    $class = [int]($flagsWord -band 0xFF)
    $pos += $t.TotalSize

    # 2. dimensions (miINT32)
    $t = Read-MatTag -Buf $Buf -Offset $pos
    $ndim = [int]($t.NumBytes / 4)
    $dims = New-Object int[] $ndim
    for ($i = 0; $i -lt $ndim; $i++) {
        $dims[$i] = [BitConverter]::ToInt32($Buf, $t.DataOffset + $i * 4)
    }
    $pos += $t.TotalSize

    # 3. array name (miINT8)
    $t = Read-MatTag -Buf $Buf -Offset $pos
    $name = ''
    if ($t.NumBytes -gt 0) {
        $name = [System.Text.Encoding]::ASCII.GetString($Buf, $t.DataOffset, $t.NumBytes)
    }
    $pos += $t.TotalSize

    # Only plain numeric arrays are supported (class 6 = mxDOUBLE_CLASS,
    # 7..15 = single/int types). Structs, cells and sparse are skipped.
    if ($class -lt 6 -or $class -gt 15) {
        return @{ Name = $name; Dims = $dims; Data = $null; Unsupported = $true; Class = $class }
    }

    if ($pos -ge $end) {
        return @{ Name = $name; Dims = $dims; Data = $null; Unsupported = $true; Class = $class }
    }

    # 4. real part
    $t = Read-MatTag -Buf $Buf -Offset $pos
    $data = ConvertTo-DoubleArray -Buf $Buf -Offset $t.DataOffset -NumBytes $t.NumBytes -Type $t.Type

    return @{ Name = $name; Dims = $dims; Data = $data; Unsupported = $false; Class = $class }
}

function Read-MatFile {
    <#
    .SYNOPSIS
        Read numeric variables from a MAT v5/v7 file.
    .OUTPUTS
        Hashtable keyed by variable name; each value has .Dims (int[]) and
        .Data (double[], column-major).
    #>
    param([Parameter(Mandatory)][string]$Path)

    $bytes = [System.IO.File]::ReadAllBytes((Resolve-Path $Path))

    if ($bytes.Length -lt 128) { throw "Not a MAT file (too short): $Path" }

    $hdrText = [System.Text.Encoding]::ASCII.GetString($bytes, 0, 116).Trim()
    if ($hdrText -notmatch '^MATLAB 5') {
        throw "Unsupported MAT format (expected 'MATLAB 5...', got '$($hdrText.Substring(0,[Math]::Min(40,$hdrText.Length)))'). v7.3/HDF5 is not handled."
    }

    $endian = [System.Text.Encoding]::ASCII.GetString($bytes, 126, 2)
    if ($endian -ne 'IM') {
        throw "Big-endian MAT files are not supported (endian marker '$endian')."
    }

    $vars = @{}
    $pos = 128

    while ($pos -lt $bytes.Length - 8) {
        $tag = Read-MatTag -Buf $bytes -Offset $pos

        if ($tag.Type -eq $script:miCOMPRESSED) {
            $comp = New-Object byte[] $tag.NumBytes
            [Array]::Copy($bytes, $tag.DataOffset, $comp, 0, $tag.NumBytes)
            $plain = Expand-Zlib -Bytes $comp

            $inner = Read-MatTag -Buf $plain -Offset 0
            if ($inner.Type -eq $script:miMATRIX) {
                $m = Read-MatMatrix -Buf $plain -Offset $inner.DataOffset -NumBytes $inner.NumBytes
                if ($m -and $m.Name) { $vars[$m.Name] = $m }
            }
        }
        elseif ($tag.Type -eq $script:miMATRIX) {
            $m = Read-MatMatrix -Buf $bytes -Offset $tag.DataOffset -NumBytes $tag.NumBytes
            if ($m -and $m.Name) { $vars[$m.Name] = $m }
        }

        $pos += $tag.TotalSize
    }

    return $vars
}

function Get-MatElement {
    <# Column-major element access: Get-MatElement $v $row $col  (0-based). #>
    param($Var, [int]$Row, [int]$Col)
    return $Var.Data[$Col * $Var.Dims[0] + $Row]
}
