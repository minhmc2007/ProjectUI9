# Decoding model

## Frame state

Frame 0 is decoded from block 0 alone. Every later frame is decoded from its block plus the previous frame.

The previous frame is read-only during a decode. The decoder copies it into the destination buffer first, then applies skips, copies, and deltas. This matters for motion compensation: pixels are always read from the previous frame, never from partially written output.

## Reference blocks

| Block | Decoder | Depends on |
| --- | --- | --- |
| 0 | `_A9LL` | nothing |
| 1..N-1 | `_ani` | previous frame |

## Bit readers

Each frame uses independent bit readers with absolute positions. Refills may load different byte counts, but the consumed bit position is invariant.

- Frame 0: control stream at byte 32, code stream at `c1`, side stream at `c2` (or `c2 + 0x600` when the version 15 custom delta table is present).
- Frames 1..N-1: one bitstream at byte 32, literal pool at `c1`.

## Prediction

Spatial predictors use the current frame:

| Offset | Neighbor |
| --- | --- |
| `-1` | left |
| `-stride` | above |
| `-stride-1` | above-left |

Temporal predictors use the previous frame:

| Code | Predictor |
| --- | --- |
| 4 | same position |
| 6 | position plus motion vector |
| 7 | 4x4 copy at motion vector |

The fill-left mode copies the pixel immediately left of the block, so at `x = 0` it reads the last pixel of the previous row.

## Validation

The three samples in `prebuilt/` decode fully:

| File | Frames | Result |
| --- | --- | --- |
| `bootsamsung.qmg` | 36 | decodes fully |
| `bootsamsungloop.qmg` | 2 | decodes fully |
| `shutdown.qmg` | 62 | decodes fully |

All samples are 1080x2340.

## Limits

- The frame-0 path requires width and height divisible by 4.
- The frame-1+ path handles a partial last 16-row band; height must be divisible by 4. Width tails are decoded in 4-wide groups; leftover columns are not touched.
- The tail flag value 1 was never observed in the samples; the decoder leaves the previous frame in that case.
