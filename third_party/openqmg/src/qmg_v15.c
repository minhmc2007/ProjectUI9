#include "qmg_decode.h"

#include <string.h>

static const int32_t delta_table_new[513] = {
    0, 0, -32, 32, -1, 1, -2048, 2048,
    -2081, -33, -2080, 33, -2113, 2081, 2080, 2113,
    -2049, 2049, -64, 2016, -2016, -2047, 2047, -2112,
    -31, 64, 31, -65, -2145, 2112, 65535, 65,
    2145, -4226, 4226, -4194, 63519, -2144, -65535, -6339,
    -4193, 4194, 2144, 4193, 6339, 2015, -2114, -4258,
    -4161, -2146, -2079, -2015, 4258, -4225, 2114, 2017,
    -8452, 4161, 2079, 2146, 2, 4225, 8452, -2017,
    -4160, -63519, -2, -66, -6307, 10565, -96, -2176,
    4160, -10565, 66, 6307, 6371, 2176, 2082, -97,
    34, -63, 63, -34, -6371, 12678, -4257, -2082,
    -12678, 96, 4257, -6306, -2178, -8484, 14791, -2177,
    -14791, 6306, -4128, 8484, 4224, 8420, 97, 4128,
    4096, -4192, -98, 1984, -8420, -16904, 4192, -4096,
    16904, -10597, 2177, 23243, 10597, 2178, -4224, -1984,
    -6273, -23243, -6338, -12710, -56914, -2208, 6273, 19017,
    -4162, -19017, 98, -2111, 2111, 10533, -6337, -46518,
    -4289, 2208, -6305, 4162, -21130, 6338, -52954, -2050,
    21130, -14823, 12710, -10533, -130, 4289, -6274, 52954,
    6337, 46518, 1983, -1985, 25356, 56914, 14823, -4129,
    -4259, 6241, 4256, -6241, -25356, -12646, -129, 6305,
    4129, 2050, -4227, 6274, 12646, 3, -1983, -2115,
    -6369, -8321, 4259, 1985, 6369, -27469, 8321, -16936,
    27469, -4256, 4227, -8419, -131, 2147, -2147, -8386,
    -2179, 16936, -21162, -2083, 8419, 21162, -19049, -50841,
    50841, 8386, -29582, -128, 30, 14759, -6401, -161,
    -14759, 130, 6401, 4195, 19049, -4195, 2115, -10532,
    -3, 29582, 2046, -31695, -30, -6240, -4288, -33808,
    -6372, -99, -4291, -4097, 10532, -23275, -10434, 33808,
    10434, 31695, 4163, -2210, 16872, 4291, -16872, 23275,
    -10531, -8353, -25388, 2179, 8354, -2046, 25388, -6272,
    131, -8354, -4163, -163, 2083, 6272, 4130, -8451,
    6372, -4130, 27501, -31727, 4097, 6240, 18985, -4321,
    4288, 31727, -27501, -8387, 8353, -35921, 6340, 12514,
    35921, 4321, -6208, 8387, 128, 99, 14725, -18985,
    8451, -10433, 4292, -67, 129, 67, 60557, 29614,
    2210, 4, 6208, 38034, -2211, 4228, -8481, 10531,
    -38034, -6275, 10499, 35, -12514, -12482, -21098, -60557,
    4095, -35, 4196, 6209, 8322, -6340, 10466, -38431,
    8485, 8481, -2209, -4228, -14725, 10564, 10433, 21098,
    36, -10499, 38066, -8418, 622, 33840, 14724, 62,
    260, -23211, -10564, -4098, -14724, 23211, -14595, -42260,
    -4292, 8418, -29614, -2180, -12645, -4290, 10402, -33840,
    -10401, -42292, -4095, -195, 6304, 42260, 6275, 6336,
    -4260, -8352, 6404, 12579, -8417, -8485, 2211, -2244,
    40147, -2175, -6209, -12579, -162, 4064, -6304, 64352,
    -8322, 12482, 40179, -6336, -40147, -10466, -2242, -14627,
    -8385, -56393, 42292, -132, 44373, -44373, -2014, -25324,
    -35953, 4290, 12645, 16675, -2243, -38066, 38431, -50712,
    8517, -44206, 14627, 35953, -2084, -10402, 4098, -36,
    6437, 6405, -62, -4196, 10500, 2014, 163, -4,
    -10500, 2175, 8518, -6276, 14758, 46486, 2242, 8417,
    8289, 61178, -10467, -56423, -10400, -6242, -4064, -4323,
    2084, 25324, 6242, -6244, 10401, 48599, 10369, -193,
    -2116, 12547, -8517, -2078, -8289, -2148, -4131, 56393,
    12612, 48631, 2078, -58930, 50712, 14595, -2143, -8449,
    -10369, -6404, -16675, 6276, -8320, -2212, 2148, -14758,
    -4293, -6308, -10465, -12547, 4127, -4325, -12612, -1055,
    2116, -2275, -6405, 8385, 4164, -40179, 58930, -46486,
    16674, 8449, 162, -27437, 4260, -164, -160, 10467,
    -4127, -4164, -14594, -4159, 6308, 4159, -6243, 44405,
    -16643, 2212, -10598, -48631, 2018, 160, -196, 18918,
    2143, -4320, -29550, 8352, 2209, 2051, -2018, 132,
    -6373, -48599, -100, -16707, 10465, -44405, 0, 0,
    0,
};

const int32_t *qmg_delta_table_v15(void) {
    return delta_table_new;
}

int qmg_decode_v15_ani(const uint8_t *qmg, size_t qmg_size, size_t offset,
                       unsigned width, unsigned height, const uint16_t *prev,
                       uint16_t *dst) {
    const uint8_t *block = qmg + offset;
    uint32_t bs;
    if (qmg_block_size(block, &bs) != 0)
        return -1;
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
                            if (qmg_decode_4x4(&br, &side, delta_table_new,
                                               dst, dst, base, stride, off,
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
                        if (qmg_decode_4x4(&br, &side, delta_table_new, dst,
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
                        if (qmg_decode_4x4(&br, &side, delta_table_new, prev,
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
                            if (qmg_decode_4x4(&br, &side, delta_table_new,
                                               dst, dst, base, stride, off,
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

int qmg_decode_v15_a9ll(const uint8_t *qmg, size_t qmg_size, size_t offset,
                        unsigned width, unsigned height, uint16_t *dst) {
    if ((width & 3u) || (height & 3u))
        return -1;

    const uint8_t *block = qmg + offset;
    uint32_t bs;
    if (qmg_block_size(block, &bs) != 0 ||
        offset + (size_t)bs > qmg_size)
        return -1;
    uint16_t version = qmg_le16(block + 2);
    uint32_t c1 = qmg_le32(block + 24);
    uint32_t c2 = qmg_le32(block + 28);
    if (c1 < QMG_HEADER_SIZE || c1 > bs || c2 < c1 || c2 > bs)
        return -1;

    int32_t custom_table[513];
    const int32_t *table = delta_table_new;
    size_t side_offset = c2;
    if (version >= 12 && (block[5] & 0x10u)) {
        if ((uint64_t)c2 + 0x600u > bs)
            return -1;
        custom_table[0] = 0;
        for (unsigned i = 0; i < 512; i++) {
            int32_t v = (int32_t)qmg_le16(qmg + offset + (size_t)c2 + 512 +
                                          (size_t)i * 2);
            custom_table[i + 1] =
                qmg[offset + (size_t)c2 + i] == 1 ? v : -v;
        }
        table = custom_table;
        side_offset = (size_t)c2 + 0x600u;
    }

    struct qmg_bit_reader control = {block, (size_t)QMG_HEADER_SIZE * 8,
                                     (size_t)c1 * 8};
    struct qmg_bit_reader codes = {block, (size_t)c1 * 8, (size_t)c2 * 8};
    struct qmg_side_stream side = {qmg, offset + side_offset,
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
                        dst[p] = (uint16_t)(table[idx] + dst[p + off]);
                    }
                }
            }
        }
    }
    return 0;
}
