#ifndef QMG_DECODE_H
#define QMG_DECODE_H

#include <stddef.h>
#include <stdint.h>

#define QMG_HEADER_SIZE 32u

struct qmg_bit_reader {
    const uint8_t *base;
    size_t bitpos;
    size_t limit;
};

struct qmg_side_stream {
    const uint8_t *data;
    size_t pos;
    size_t size;
};

uint16_t qmg_le16(const uint8_t *p);
uint32_t qmg_le32(const uint8_t *p);
int qmg_block_size(const uint8_t *hdr, uint32_t *out);
int qmg_br_bit(struct qmg_bit_reader *br, uint32_t *out);
int qmg_br_bits(struct qmg_bit_reader *br, unsigned n, uint32_t *out);
int qmg_side_u16(struct qmg_side_stream *s, uint16_t *out);
int qmg_fill_left(uint16_t *px, ptrdiff_t base, ptrdiff_t stride,
                  unsigned rows, unsigned cols);
int qmg_copy_rect(uint16_t *dst, const uint16_t *src, unsigned x,
                  unsigned y, int dx, int dy, unsigned stride,
                  unsigned width, unsigned height, ptrdiff_t total);
int qmg_decode_4x4(struct qmg_bit_reader *br, struct qmg_side_stream *side,
                   const int32_t *table, const uint16_t *src,
                   uint16_t *dst, ptrdiff_t base, ptrdiff_t stride,
                   ptrdiff_t off, ptrdiff_t total);

int qmg_decode_v11_a9ll(const uint8_t *qmg, size_t qmg_size, size_t offset,
                        unsigned width, unsigned height, uint16_t *dst);
int qmg_decode_v11_ani(const uint8_t *qmg, size_t qmg_size, size_t offset,
                       unsigned width, unsigned height, const uint16_t *prev,
                       uint16_t *dst);
int qmg_decode_v15_a9ll(const uint8_t *qmg, size_t qmg_size, size_t offset,
                        unsigned width, unsigned height, uint16_t *dst);
int qmg_decode_v15_ani(const uint8_t *qmg, size_t qmg_size, size_t offset,
                       unsigned width, unsigned height, const uint16_t *prev,
                       uint16_t *dst);

const int32_t *qmg_delta_table_v11(void);
const int32_t *qmg_delta_table_v15(void);

#endif
