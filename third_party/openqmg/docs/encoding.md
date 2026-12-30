# Encoding model

`openqmg` reads video via ffmpeg, or raw RGBA8888 frames from stdin or a file, and writes a QMG animation. Alpha is ignored. RGB is quantized to RGB565 by rounding each channel to its nearest 5- or 6-bit value.

Output defaults to QMG version 15. Use `--qmg-version 11` to write the older version 11 format.

Input dimensions must be a multiple of 4 wide. Version 15 allows any height that is a multiple of 4; version 11 requires height to be a multiple of 16.

## Output blocks

Every frame is written as a block with `c1` and `c2` set to the payload offsets used by the decoder.

- Version 15 uses an extended header with byte 4 bit 7 set and byte 11 set to `0x20`. Frame 0 stores `block_size / 4` in the block size field; later frames store the raw block size. Version 11 stores the raw block size in every frame.
- Frame 0 uses the `_A9LL` layout. Each 4x4 tile chooses fill-left, the left/above/above-left predictor, or a literal tile, whichever costs the fewest bits. Predictor tiles use the selected version's delta table with `k = 7` literals for values outside the table. The control and code streams are padded to 4 bytes; version 15 also pads the side stream to 4 bytes.
- Frames 1..N-1 use the `_ani` layout. Identical full 16x16 macroblocks are skipped. Other macroblocks choose between intra prediction (spatial predictors or fill-left) and inter prediction with zero motion (subblock keep, fill-left, spatial predictors, previous-frame deltas, or literals). The width tail uses intra subblocks and has its own skip flag. Literals are stored after the bitstream at `c1` and are padded to 4 bytes for version 15.

The block header frame count is patched once the input ends, because the frame count is not known until then.

## Round-trip

Decoding an encoded QMG reproduces the RGB565-quantized input exactly: each output pixel equals the RGBA expansion of the quantized input. The encoder uses the built-in delta table for the selected QMG version.

## Limits

- Width must be divisible by 4.
- Version 15 height must be divisible by 4; version 11 height must be divisible by 16.
- Each compressed frame block must fit in `width * height * 2` bytes, the limit enforced by the Samsung decoder.
- At most 65535 frames.
- No alpha channel is stored in QMG.
