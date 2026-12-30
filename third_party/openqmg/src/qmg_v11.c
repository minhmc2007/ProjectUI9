#include "qmg_decode.h"

#include <string.h>

static const int32_t delta_table[513] = {
    0, 0, -32, 32, -1, -2080, -2048, -33,
    1, 2048, 33, 2080, 2113, -2113, -2081, 2081,
    -2112, -65, 65, -64, 2145, 2112, 31, 2146,
    -31, -2145, 64, -2049, -2016, 2114, 4226, 2016,
    -2146, 2049, 4193, 4194, 2047, -4226, -4193, -2047,
    -2114, -4161, 34, 2178, -4128, -4160, 2015, 4161,
    2079, 4259, 66, 4225, -4194, -2079, -2015, -2178,
    -97, 4258, 4160, -66, 4227, 4128, -4259, -4225,
    -34, -4258, 2, 97, -2144, 6339, -4227, 2082,
    -98, -4096, 2144, -6339, -4192, 2177, -4129, 1983,
    -2177, 98, -2, 6307, 4291, 2179, 6372, 4192,
    2147, 4096, 6306, -6372, -2082, 4129, 4162, 6340,
    -4291, 6371, -1983, -6307, 6273, -6340, -6208, 6338,
    -6306, -2179, 4260, 1984, -2017, 4292, -130, 63,
    -1984, -6241, 8452, -96, -63, 6305, -6273, -4162,
    -2147, 6274, 4257, -6371, 4195, -6240, -6176, -2111,
    6241, 2211, 6208, -6338, 2111, -4095, -8452, -2210,
    96, 8485, 2017, 4095, -4257, -6274, -4127, -6404,
    4290, 2210, 35, 6240, -4292, -4290, 67, -4064,
    -2211, 1951, 4127, -8485, -4260, -30, -2014, 8420,
    30, 2115, -6209, 8419, 130, -8453, -4195, 6404,
    -129, 6176, -6305, 99, -4224, 8453, 6405, -8451,
    8484, -8420, 8451, 4224, -8419, -6405, 1982, 10565,
    -8484, -4063, 4064, -6373, -4097, -1982, 8386, 1950,
    -2046, 4063, 8418, 6370, -6272, 2014, 6272, -8288,
    8385, -67, 2212, 4324, 6337, -8256, 4159, 3,
    -8518, -131, 6209, -6144, 8353, -4159, -99, -2176,
    6373, 4323, 4228, 129, 10598, -35, 2243, 6308,
    -8486, -162, -8321, 6275, -8517, 8517, -10565, -2115,
    8387, 6403, 1918, 2180, -1951, -6370, 4097, -6308,
    131, -10566, 2046, 8450, -8320, 8321, 2176, -8386,
    10566, -6403, 8518, -4324, -8289, -8418, -6337, -6242,
    8354, -10598, -6275, 8486, -8353, 10465, -10533, -3,
    -8387, -8450, 2244, 6144, -2209, 2050, -163, 36,
    6242, -2143, 10597, -10597, -4323, 8288, 10564, -12678,
    10532, -6437, -6175, -2078, -8483, -6177, 2209, 2078,
    10531, -1950, 6304, -10564, 8483, -8224, -2243, 8256,
    -8354, 8320, -10532, -4228, -10599, -2050, -10531, 10533,
    8417, -2180, -1981, 12678, -6143, -10336, -10499, 6437,
    -4031, -2212, 68, -4191, 4031, 6175, 8516, -36,
    1919, 4, 4325, 10466, 4289, 8352, 10433, -6341,
    6207, 10499, -8421, 8550, -6207, 10631, -2013, -68,
    12545, -4256, -6436, -6304, 8289, 162, 8421, -10368,
    6143, -10630, -10631, -4289, 6177, 4293, 10498, -8385,
    -12711, 10596, -12677, 4130, 1952, -12645, -2242, 12711,
    -8352, 10630, 10497, 4191, 6341, 4256, -4130, -12710,
    -8257, -12679, 163, 10599, 8384, 100, -4293, -14791,
    2242, 12710, 1886, 12645, 8224, -4032, 2148, -12744,
    -8516, -10500, -6112, 4163, -2244, 6436, -1952, 12677,
    -8550, 2143, 4322, 10500, -12646, -10369, 12644, -10304,
    -29, -195, -6438, -6111, -1949, -4325, 6438, -10563,
    -10400, -10401, -8549, 12679, 12712, -6402, -4094, 6369,
    10530, 132, -10663, -4062, 4356, 10563, -8454, -14823,
    -12712, -4322, 8322, 8388, 14791, -4357, -10596, -69,
    2083, 12577, -10498, -10629, 10432, 12744, 29, 10401,
    -12644, -61361, 12675, -2148, -100, 6239, 4261, 10434,
    10368, -2045, -8388, -8322, 12646, 4032, 10629, -14824,
    -95, -8223, -6406, -14758, 62, 10336, 6402, -161,
    164, 12513, 14790, 6111, -12416, -128, -37, -10466,
    12676, 10467, 128, 1885, 4357, -12743, 37, 10400,
    -16904, -12709, -6239, 12578, -10467, -4, -62, 8482,
    -4223, 6435, 12643, 12709, -44428, 12611, 1949, -2083,
    -10433, -4030, 14823, 8454, -8519, -4356, -194, 69,
    6336, -132, -12676, -12612, -2175, -16900, -14790, -8192,
    -4126,
};

const int32_t *qmg_delta_table_v11(void) {
    return delta_table;
}

int qmg_decode_v11_ani(const uint8_t *qmg, size_t qmg_size, size_t offset,
                       unsigned width, unsigned height, const uint16_t *prev,
                       uint16_t *dst) {
    const uint8_t *block = qmg + offset;
    uint32_t bs = qmg_le32(block + 12);
    uint32_t c1 = qmg_le32(block + 24);
    if (c1 < QMG_HEADER_SIZE || c1 > bs)
        return -1;

    memcpy(dst, prev, (size_t)width * height * sizeof(uint16_t));

    struct qmg_bit_reader br = {block, (size_t)QMG_HEADER_SIZE * 8,
                                (size_t)c1 * 8};
    struct qmg_side_stream side = {qmg, offset + (size_t)c1, qmg_size};
    ptrdiff_t stride = width;
    ptrdiff_t total = (ptrdiff_t)width * height;
    unsigned full_width = width & ~15u;
    unsigned tail_width = width - full_width;

    for (unsigned y0 = 0; y0 < height; y0 += 16) {
        unsigned rows = height - y0 < 16 ? height - y0 : 16;
        for (unsigned x0 = 0; x0 < full_width; x0 += 16) {
            uint32_t flag;
            if (qmg_br_bit(&br, &flag) != 0)
                return -1;
            if (flag == 0) {
                for (unsigned sy = 0; sy < rows; sy += 4) {
                    for (unsigned sx = 0; sx < 16; sx += 4) {
                        uint32_t sel;
                        if (qmg_br_bits(&br, 2, &sel) != 0)
                            return -1;
                        ptrdiff_t base = (ptrdiff_t)((y0 + sy) * stride +
                                                     x0 + sx);
                        if (sel == 3) {
                            if (qmg_fill_left(dst, base, stride, 4, 4) != 0)
                                return -1;
                        } else {
                            ptrdiff_t off = sel == 0 ? -1 :
                                            sel == 1 ? -stride : -stride - 1;
                            if (qmg_decode_4x4(&br, &side, delta_table, dst,
                                               dst, base, stride, off,
                                               total) != 0)
                                return -1;
                        }
                    }
                }
                continue;
            }

            uint32_t skip;
            if (qmg_br_bit(&br, &skip) != 0)
                return -1;
            if (skip)
                continue;

            int dx = 0;
            int dy = 0;
            uint32_t zero_mv;
            if (qmg_br_bit(&br, &zero_mv) != 0)
                return -1;
            if (zero_mv == 0) {
                uint32_t ux, uy, whole;
                if (qmg_br_bits(&br, 8, &ux) != 0 ||
                    qmg_br_bits(&br, 7, &uy) != 0)
                    return -1;
                dx = (int)ux - 0x7f;
                dy = (int)uy - 0x3f;
                if (qmg_br_bit(&br, &whole) != 0)
                    return -1;
                if (whole) {
                    if (qmg_copy_rect(dst, prev, x0, y0, dx, dy, width,
                                      16, rows, total) != 0)
                        return -1;
                    continue;
                }
            }

            ptrdiff_t motion = (ptrdiff_t)dx + (ptrdiff_t)dy * stride;
            for (unsigned sy = 0; sy < rows; sy += 4) {
                for (unsigned sx = 0; sx < 16; sx += 4) {
                    uint32_t code;
                    if (qmg_br_bits(&br, 3, &code) != 0)
                        return -1;
                    ptrdiff_t base = (ptrdiff_t)((y0 + sy) * stride +
                                                 x0 + sx);
                    if (code <= 2) {
                        ptrdiff_t off = code == 0 ? -1 :
                                        code == 1 ? -stride : -stride - 1;
                        if (qmg_decode_4x4(&br, &side, delta_table, dst,
                                           dst, base, stride, off,
                                           total) != 0)
                            return -1;
                    } else if (code == 3) {
                        if (qmg_fill_left(dst, base, stride, 4, 4) != 0)
                            return -1;
                    } else if (code == 5) {
                        /* dst already holds the previous frame */
                    } else if (code == 7) {
                        if (qmg_copy_rect(dst, prev, x0 + sx, y0 + sy, dx,
                                          dy, width, 4, 4, total) != 0)
                            return -1;
                    } else {
                        ptrdiff_t off = code == 6 ? motion : 0;
                        if (qmg_decode_4x4(&br, &side, delta_table, prev,
                                           dst, base, stride, off,
                                           total) != 0)
                            return -1;
                    }
                }
            }
        }

        if (tail_width) {
            uint32_t flag;
            if (qmg_br_bit(&br, &flag) != 0)
                return -1;
            if (flag == 0) {
                unsigned cols = tail_width & ~3u;
                for (unsigned sy = 0; sy < rows; sy += 4) {
                    for (unsigned sx = 0; sx < cols; sx += 4) {
                        uint32_t sel;
                        if (qmg_br_bits(&br, 2, &sel) != 0)
                            return -1;
                        ptrdiff_t base = (ptrdiff_t)((y0 + sy) * stride +
                                                     full_width + sx);
                        if (sel == 3) {
                            if (qmg_fill_left(dst, base, stride, 4, 4) != 0)
                                return -1;
                        } else {
                            ptrdiff_t off = sel == 0 ? -1 :
                                            sel == 1 ? -stride : -stride - 1;
                            if (qmg_decode_4x4(&br, &side, delta_table, dst,
                                               dst, base, stride, off,
                                               total) != 0)
                                return -1;
                        }
                    }
                }
            }
        }
    }
    return 0;
}

int qmg_decode_v11_a9ll(const uint8_t *qmg, size_t qmg_size, size_t offset,
                        unsigned width, unsigned height, uint16_t *dst) {
    if ((width & 3u) || (height & 3u))
        return -1;

    const uint8_t *block = qmg + offset;
    uint32_t bs = qmg_le32(block + 12);
    uint32_t c1 = qmg_le32(block + 24);
    uint32_t c2 = qmg_le32(block + 28);
    if (c1 < QMG_HEADER_SIZE || c1 > bs || c2 < c1 || c2 > bs ||
        offset + (size_t)bs > qmg_size)
        return -1;

    struct qmg_bit_reader control = {block, (size_t)QMG_HEADER_SIZE * 8,
                                     (size_t)c1 * 8};
    struct qmg_bit_reader codes = {block, (size_t)c1 * 8, (size_t)c2 * 8};
    struct qmg_side_stream side = {qmg, offset + (size_t)c2,
                                   offset + (size_t)bs};
    ptrdiff_t stride = width;
    ptrdiff_t total = (ptrdiff_t)width * height;

    for (unsigned y = 0; y < height; y += 4) {
        for (unsigned x = 0; x < width; x += 4) {
            uint32_t code;
            if (qmg_br_bits(&control, 2, &code) != 0)
                return -1;

            if (code == 4) {
                for (unsigned r = 0; r < 4; r++) {
                    for (unsigned c = 0; c < 4; c++) {
                        uint16_t v;
                        if (qmg_side_u16(&side, &v) != 0)
                            return -1;
                        dst[(y + r) * stride + x + c] = v;
                    }
                }
                continue;
            }
            if (code == 3) {
                if (qmg_fill_left(dst, (ptrdiff_t)(y * stride + x), stride,
                                  4, 4) != 0)
                    return -1;
                continue;
            }

            uint16_t bitmap;
            if (qmg_side_u16(&side, &bitmap) != 0)
                return -1;
            ptrdiff_t off = code == 0 ? -1 :
                            code == 1 ? -stride : -stride - 1;
            for (unsigned r = 0; r < 4; r++) {
                for (unsigned c = 0; c < 4; c++) {
                    ptrdiff_t p = (ptrdiff_t)((y + r) * stride + x + c);
                    if ((bitmap >> (r * 4 + c)) & 1) {
                        if (p + off < 0 || p + off >= total)
                            return -1;
                        dst[p] = dst[p + off];
                        continue;
                    }
                    uint32_t k;
                    if (qmg_br_bits(&codes, 3, &k) != 0)
                        return -1;
                    if (k == 7) {
                        uint16_t v;
                        if (qmg_side_u16(&side, &v) != 0)
                            return -1;
                        dst[p] = v;
                    } else {
                        uint32_t bits;
                        if (qmg_br_bits(&control, k + 1, &bits) != 0)
                            return -1;
                        uint32_t idx = bits + (2u << k);
                        if (p + off < 0 || p + off >= total)
                            return -1;
                        dst[p] = (uint16_t)(delta_table[idx] + dst[p + off]);
                    }
                }
            }
        }
    }
    return 0;
}
