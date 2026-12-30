# QMG format

All integers are little-endian. Bitstreams are read MSB-first.

## Container

A QMG file is a sequence of blocks. Every block starts with a 32-byte header.

| Offset | Size | Field |
| --- | --- | --- |
| 0 | 2 | magic `QM` |
| 2 | 2 | version (11 and 15 in the samples) |
| 4 | 1 | flags; bit 7 is the extended-header flag |
| 5 | 1 | flags; bit 4 selects a custom delta table in version 15 frame 0 |
| 6 | 2 | width |
| 8 | 2 | height |
| 10 | 1 | reserved |
| 11 | 1 | `0x20` in version 15 samples |
| 12 | 4 | block size, including this header |
| 16 | 2 | total frame count |
| 18 | 2 | block index, 1-based |
| 20 | 2 | frames per second |
| 22 | 2 | flags |
| 24 | 4 | `c1` |
| 28 | 4 | `c2` |
| 32 | ... | payload |

`c1` and `c2` are payload offsets. Their meaning depends on the frame type.

For versions 12 and later, the block size at offset 12 is stored divided by 4 when the extended-header flag is clear or the block index is `<= 1`. The version 15 samples and encoder set the extended-header flag, so frame 0 (index 1) stores `block_size / 4` and later frames (index 2+) store the raw block size.

## Frame 0

Frame 0 uses the `_A9LL` decoder and is independent of any previous frame. The payload is split into three streams:

| Range | Stream |
| --- | --- |
| `32 .. c1` | control bits |
| `c1 .. c2` | code bits |
| `c2 .. block_size` | side data, read as 16-bit values |

Example (`prebuilt/bootsamsung.qmg`, block 0): stored block size field 12896 (`block_size` 51584), `c1` 42972, `c2` 45268.

In version 15, if header byte 5 bit 4 is set, bytes `c2 .. c2 + 0x600` hold a custom delta table instead of side data: 512 flag bytes followed by 512 little-endian signed 16-bit values. Table entry 0 is zero; entry `i` (1..512) is the signed 16-bit value at index `i - 1` when its flag byte is 1, otherwise the negated value. The side stream then starts at `c2 + 0x600`. `prebuilt/bootsamsung.qmg` block 0 uses this custom table.

The frame is decoded in 4x4 tiles, row-major. For each tile at `(x, y)`:

```
t = read2(control)
if t == 3:
    fill each row from the pixel immediately left of that row
else:
    bitmap = read_u16(side)
    d = (-1, -stride, -stride-1)[t]
    for r, c in 4x4:
        if bitmap bit (r*4+c):
            pixel = framebuffer[y+r][x+c+d]
        else:
            k = read3(codes)
            if k == 7:
                pixel = read_u16(side)
            else:
                idx = read_{k+1}(control) + (2 << k)
                pixel = (int16)(table[idx] + framebuffer[y+r][x+c+d])
```

A literal tile is coded with predictor `t = 0`, a zero bitmap, and `k = 7` for all 16 pixels. The deltas use 16-bit wraparound. Version 11 uses `delta_table`; version 15 uses `delta_table_new` unless the frame-0 custom table flag is set.

## Frames 1..N-1

Frames after the first use the `_ani` decoder. Bits start at byte 32. The literal pool starts at byte `c1` and holds 16-bit values. `c1` equals the block size when no literals are stored; otherwise the literals occupy the rest of the block.

The image is split into 16x16 macroblocks. Full macroblocks cover `width & ~15` columns; the remaining tail strip is handled per 16-row band. The last band may be shorter when height is not a multiple of 16.

Macroblock header:

```
if read1() == 0:        # intra
    decode 16 4x4 subblocks
else:
    if read1() == 1:    # skip
        keep the previous frame's macroblock
    else:
        if read1() == 0:            # not zero motion
            dx = read8() - 0x7f
            dy = read7() - 0x3f
            if read1() == 1:        # whole-block copy
                copy 16x16 from the previous frame at (dx, dy)
                next macroblock
        decode 16 4x4 subblocks
```

Intra subblock:

```
sel = read2()
if sel == 3:
    fill each row from the pixel immediately left of that row
else:
    predictor offset = (-1, -stride, -stride-1)[sel]
    decode 16 pixels with that predictor using the current frame
```

Inter subblock:

```
code = read3()
0, 1, 2: spatial prediction inside the current frame, offsets -1, -stride, -stride-1
3:       fill each row from the pixel immediately left of that row
4:       per-pixel delta from the previous frame at the same position
5:       keep the previous frame's subblock
6:       per-pixel delta from the previous frame at (dx, dy)
7:       copy 4x4 from the previous frame at (dx, dy)
```

Per-pixel coding for predictors:

```
if read1() == 1:
    pixel = predictor pixel
else:
    k = read3()
    if k == 7:
        pixel = next u16 from the literal pool
    else:
        idx = read_{k+1}() + (2 << k)
        pixel = (int16)(table[idx] + predictor pixel)
```

Tail strip per 16-row band:

```
if read1() == 0:
    decode intra subblocks across the tail, in 4-wide groups
```

## Delta tables

Two 513-entry `int32` tables are embedded: `delta_table` (used by version 11) and `delta_table_new` (used by version 15). A version 15 frame 0 can replace the table with the custom table described above; later frames select the built-in table by version. The grammar uses indices 2 through 255 (`k` is 0..6). Entries are RGB565 deltas, added to the predictor and truncated to 16 bits.

## Output

The decoder produces a 16-bit RGB565 framebuffer, row-major. `openqmg` converts each pixel to RGBA8888:

```
r = (v >> 11) & 0x1f
g = (v >> 5)  & 0x3f
b =  v        & 0x1f
R = (r * 255 + 15) / 31
G = (g * 255 + 31) / 63
B = (b * 255 + 15) / 31
A = 255
```
