#ifndef _WIN32
#define _POSIX_C_SOURCE 200809L
#endif
#include <ctype.h>
#include <errno.h>
#include <limits.h>
#include <signal.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#ifdef _WIN32
#include <fcntl.h>
#include <io.h>
#include <process.h>
#else
#include <sys/wait.h>
#include <unistd.h>
#endif

#include "qmg_decode.h"

#ifdef _WIN32
typedef intptr_t qmg_pid_t;
#else
typedef pid_t qmg_pid_t;
#endif

struct qmg_info {
    uint16_t version;
    uint16_t width;
    uint16_t height;
    uint16_t frames;
    uint16_t fps;
    uint16_t flags;
};
static uint16_t decode_play_fps(uint16_t metadata_fps);
static int is_still_image_output(const char *path);

uint16_t qmg_le16(const uint8_t *p) {
    return (uint16_t)(p[0] | (p[1] << 8));
}

uint32_t qmg_le32(const uint8_t *p) {
    return (uint32_t)p[0] | ((uint32_t)p[1] << 8) |
           ((uint32_t)p[2] << 16) | ((uint32_t)p[3] << 24);
}

int qmg_block_size(const uint8_t *hdr, uint32_t *out) {
    uint16_t version = qmg_le16(hdr + 2);
    int extended = (hdr[4] & 0x80u) != 0;
    uint16_t index = extended ? qmg_le16(hdr + 18) : 1;
    uint32_t block = (version == 12 || version == 13) ?
                     qmg_le16(hdr + 12) : qmg_le32(hdr + 12);
    if (version >= 12 && (!extended || index <= 1)) {
        if (block > UINT32_MAX / 4)
            return -1;
        block *= 4;
    }
    if (block < QMG_HEADER_SIZE)
        return -1;
    *out = block;
    return 0;
}

int qmg_br_bit(struct qmg_bit_reader *br, uint32_t *out) {
    if (br->bitpos >= br->limit)
        return -1;
    size_t p = br->bitpos++;
    *out = (uint32_t)((br->base[p >> 3] >> (7 - (p & 7))) & 1);
    return 0;
}

int qmg_br_bits(struct qmg_bit_reader *br, unsigned n, uint32_t *out) {
    uint32_t v = 0;
    for (unsigned i = 0; i < n; i++) {
        uint32_t b;
        if (qmg_br_bit(br, &b) != 0)
            return -1;
        v = (v << 1) | b;
    }
    *out = v;
    return 0;
}

int qmg_side_u16(struct qmg_side_stream *s, uint16_t *out) {
    if (s->pos + 2 > s->size)
        return -1;
    *out = qmg_le16(s->data + s->pos);
    s->pos += 2;
    return 0;
}

int qmg_fill_left(uint16_t *px, ptrdiff_t base, ptrdiff_t stride,
                     unsigned rows, unsigned cols) {
    if (base < 1)
        return -1;
    for (unsigned r = 0; r < rows; r++) {
        uint16_t v = px[base + (ptrdiff_t)r * stride - 1];
        for (unsigned c = 0; c < cols; c++)
            px[base + (ptrdiff_t)r * stride + c] = v;
    }
    return 0;
}

int qmg_copy_rect(uint16_t *dst, const uint16_t *src, unsigned x,
                     unsigned y, int dx, int dy, unsigned stride,
                     unsigned width, unsigned height, ptrdiff_t total) {
    for (unsigned r = 0; r < height; r++) {
        ptrdiff_t sy = (ptrdiff_t)(y + r) + dy;
        ptrdiff_t sx = (ptrdiff_t)x + dx;
        ptrdiff_t dp = (ptrdiff_t)(y + r) * stride + x;
        ptrdiff_t sp = sy * stride + sx;
        if (sy < 0 || sx < 0 || (unsigned)sx + width > stride ||
            dp < 0 || dp + (ptrdiff_t)width > total ||
            sp < 0 || sp + (ptrdiff_t)width > total)
            return -1;
        memcpy(dst + dp, src + sp, width * 2);
    }
    return 0;
}

int qmg_decode_4x4(struct qmg_bit_reader *br, struct qmg_side_stream *side,
                      const int32_t *table, const uint16_t *src,
                      uint16_t *dst, ptrdiff_t base, ptrdiff_t stride,
                      ptrdiff_t off, ptrdiff_t total) {
    for (unsigned i = 0; i < 16; i++) {
        ptrdiff_t p = base + (ptrdiff_t)(i >> 2) * stride + (i & 3);
        uint32_t flag;
        if (qmg_br_bit(br, &flag) != 0)
            return -1;
        if (flag) {
            if (p + off < 0 || p + off >= total)
                return -1;
            dst[p] = src[p + off];
            continue;
        }
        uint32_t code;
        if (qmg_br_bits(br, 3, &code) != 0)
            return -1;
        if (code == 7) {
            uint16_t v;
            if (qmg_side_u16(side, &v) != 0)
                return -1;
            dst[p] = v;
        } else {
            uint32_t bits;
            if (qmg_br_bits(br, code + 1, &bits) != 0)
                return -1;
            uint32_t idx = bits + (2u << code);
            if (p + off < 0 || p + off >= total)
                return -1;
            dst[p] = (uint16_t)(table[idx] + src[p + off]);
        }
    }
    return 0;
}

static uint8_t *read_file(const char *path, size_t *size_out) {
    FILE *f = fopen(path, "rb");
    if (!f) {
        fprintf(stderr, "openqmg: %s: %s\n", path, strerror(errno));
        return NULL;
    }
    if (fseek(f, 0, SEEK_END) != 0) {
        fclose(f);
        return NULL;
    }
    long len = ftell(f);
    if (len < 0 || fseek(f, 0, SEEK_SET) != 0) {
        fclose(f);
        return NULL;
    }
    uint8_t *data = malloc((size_t)len ? (size_t)len : 1);
    if (!data) {
        fclose(f);
        return NULL;
    }
    if ((size_t)len && fread(data, 1, (size_t)len, f) != (size_t)len) {
        free(data);
        fclose(f);
        return NULL;
    }
    fclose(f);
    *size_out = (size_t)len;
    return data;
}

static int parse_qmg(const uint8_t *data, size_t size, struct qmg_info *info) {
    if (size < QMG_HEADER_SIZE || data[0] != 'Q' || data[1] != 'M')
        return -1;

    info->version = qmg_le16(data + 2);
    info->width = qmg_le16(data + 6);
    info->height = qmg_le16(data + 8);
    info->frames = qmg_le16(data + 16);
    info->fps = qmg_le16(data + 20);
    info->flags = qmg_le16(data + 22);
    if (!info->width || !info->height || !info->frames)
        return -1;

    size_t offset = 0;
    for (uint16_t i = 0; i < info->frames; i++) {
        if (offset + QMG_HEADER_SIZE > size)
            return -1;
        if (data[offset] != 'Q' || data[offset + 1] != 'M')
            return -1;
        uint32_t block;
        if (qmg_block_size(data + offset, &block) != 0 ||
            (size_t)block > size - offset)
            return -1;
        offset += block;
    }
    return offset == size ? 0 : -1;
}

static int emit_frame(FILE *out, const uint16_t *px, size_t count) {
    uint8_t buf[16384];
    size_t done = 0;
    while (done < count) {
        size_t chunk = count - done;
        if (chunk > sizeof(buf) / 4)
            chunk = sizeof(buf) / 4;
        for (size_t i = 0; i < chunk; i++) {
            uint16_t v = px[done + i];
            uint32_t r = (v >> 11) & 0x1f;
            uint32_t g = (v >> 5) & 0x3f;
            uint32_t b = v & 0x1f;
            buf[i * 4 + 0] = (uint8_t)((r * 255 + 15) / 31);
            buf[i * 4 + 1] = (uint8_t)((g * 255 + 31) / 63);
            buf[i * 4 + 2] = (uint8_t)((b * 255 + 15) / 31);
            buf[i * 4 + 3] = 255;
        }
        if (fwrite(buf, 4, chunk, out) != chunk)
            return -1;
        done += chunk;
    }
    return 0;
}

static int ends_with_ci(const char *s, const char *suffix) {
    size_t n = strlen(s);
    size_t m = strlen(suffix);
    if (n < m)
        return 0;
    for (size_t i = 0; i < m; i++) {
        if (tolower((unsigned char)s[n - m + i]) !=
            tolower((unsigned char)suffix[i]))
            return 0;
    }
    return 1;
}

static int qmg_wait(qmg_pid_t pid, int *exit_code) {
#ifdef _WIN32
    int status = 0;
    if (_cwait(&status, pid, 0) < 0)
        return -1;
    *exit_code = status;
    return 0;
#else
    int status = 0;
    if (waitpid(pid, &status, 0) < 0)
        return -1;
    *exit_code = WIFEXITED(status) ? WEXITSTATUS(status) : -1;
    return 0;
#endif
}

static FILE *qmg_spawn_stdin(char *const argv[], qmg_pid_t *pid_out) {
#ifdef _WIN32
    int fds[2];
    if (_pipe(fds, 65536, _O_BINARY) != 0) {
        fprintf(stderr, "openqmg: pipe: %s\n", strerror(errno));
        return NULL;
    }
    int saved = _dup(_fileno(stdin));
    if (saved < 0) {
        fprintf(stderr, "openqmg: dup: %s\n", strerror(errno));
        _close(fds[0]);
        _close(fds[1]);
        return NULL;
    }
    if (_dup2(fds[0], _fileno(stdin)) < 0) {
        fprintf(stderr, "openqmg: dup2: %s\n", strerror(errno));
        _close(saved);
        _close(fds[0]);
        _close(fds[1]);
        return NULL;
    }
    _close(fds[0]);
    qmg_pid_t pid = _spawnvp(_P_NOWAIT, argv[0], (const char *const *)argv);
    int spawn_err = errno;
    _dup2(saved, _fileno(stdin));
    _close(saved);
    if (pid < 0) {
        _close(fds[1]);
        fprintf(stderr, "openqmg: %s: %s\n", argv[0], strerror(spawn_err));
        return NULL;
    }
    FILE *fp = _fdopen(fds[1], "wb");
    if (!fp) {
        int err = errno;
        _close(fds[1]);
        int exit_code;
        qmg_wait(pid, &exit_code);
        fprintf(stderr, "openqmg: fdopen: %s\n", strerror(err));
        return NULL;
    }
    *pid_out = pid;
    return fp;
#else
    int fds[2];
    if (pipe(fds) != 0) {
        fprintf(stderr, "openqmg: pipe: %s\n", strerror(errno));
        return NULL;
    }
    qmg_pid_t pid = fork();
    if (pid < 0) {
        fprintf(stderr, "openqmg: fork: %s\n", strerror(errno));
        close(fds[0]);
        close(fds[1]);
        return NULL;
    }
    if (pid == 0) {
        close(fds[1]);
        if (fds[0] != STDIN_FILENO) {
            if (dup2(fds[0], STDIN_FILENO) < 0)
                _exit(127);
            close(fds[0]);
        }
        execvp(argv[0], argv);
        fprintf(stderr, "openqmg: %s: %s\n", argv[0], strerror(errno));
        _exit(127);
    }
    close(fds[0]);
    FILE *fp = fdopen(fds[1], "wb");
    if (!fp) {
        int err = errno;
        close(fds[1]);
        int exit_code;
        qmg_wait(pid, &exit_code);
        fprintf(stderr, "openqmg: fdopen: %s\n", strerror(err));
        return NULL;
    }
    *pid_out = pid;
    return fp;
#endif
}

static FILE *qmg_spawn_stdout(char *const argv[], qmg_pid_t *pid_out) {
#ifdef _WIN32
    int fds[2];
    if (_pipe(fds, 65536, _O_BINARY) != 0) {
        fprintf(stderr, "openqmg: pipe: %s\n", strerror(errno));
        return NULL;
    }
    int saved = _dup(_fileno(stdout));
    if (saved < 0) {
        fprintf(stderr, "openqmg: dup: %s\n", strerror(errno));
        _close(fds[0]);
        _close(fds[1]);
        return NULL;
    }
    if (_dup2(fds[1], _fileno(stdout)) < 0) {
        fprintf(stderr, "openqmg: dup2: %s\n", strerror(errno));
        _close(saved);
        _close(fds[0]);
        _close(fds[1]);
        return NULL;
    }
    _close(fds[1]);
    qmg_pid_t pid = _spawnvp(_P_NOWAIT, argv[0], (const char *const *)argv);
    int spawn_err = errno;
    _dup2(saved, _fileno(stdout));
    _close(saved);
    if (pid < 0) {
        _close(fds[0]);
        fprintf(stderr, "openqmg: %s: %s\n", argv[0], strerror(spawn_err));
        return NULL;
    }
    FILE *fp = _fdopen(fds[0], "rb");
    if (!fp) {
        int err = errno;
        _close(fds[0]);
        int exit_code;
        qmg_wait(pid, &exit_code);
        fprintf(stderr, "openqmg: fdopen: %s\n", strerror(err));
        return NULL;
    }
    *pid_out = pid;
    return fp;
#else
    int fds[2];
    if (pipe(fds) != 0) {
        fprintf(stderr, "openqmg: pipe: %s\n", strerror(errno));
        return NULL;
    }
    qmg_pid_t pid = fork();
    if (pid < 0) {
        fprintf(stderr, "openqmg: fork: %s\n", strerror(errno));
        close(fds[0]);
        close(fds[1]);
        return NULL;
    }
    if (pid == 0) {
        close(fds[0]);
        if (fds[1] != STDOUT_FILENO) {
            if (dup2(fds[1], STDOUT_FILENO) < 0)
                _exit(127);
            close(fds[1]);
        }
        execvp(argv[0], argv);
        fprintf(stderr, "openqmg: %s: %s\n", argv[0], strerror(errno));
        _exit(127);
    }
    close(fds[1]);
    FILE *fp = fdopen(fds[0], "rb");
    if (!fp) {
        int err = errno;
        close(fds[0]);
        int exit_code;
        qmg_wait(pid, &exit_code);
        fprintf(stderr, "openqmg: fdopen: %s\n", strerror(err));
        return NULL;
    }
    *pid_out = pid;
    return fp;
#endif
}

enum video_codec {
    CODEC_H264,
    CODEC_H265,
};

static FILE *open_ffmpeg(const char *path, const struct qmg_info *info,
                         enum video_codec codec, int crf, int preview_set,
                         uint16_t preview_width, uint16_t preview_height,
                         int still_image, qmg_pid_t *pid_out) {
    char size[32];
    char fps[16];
    char crf_str[16];
    char filter[64];
    uint16_t play_fps = decode_play_fps(info->fps);
    snprintf(size, sizeof(size), "%ux%u", info->width, info->height);
    snprintf(fps, sizeof(fps), "%u", play_fps);
    snprintf(crf_str, sizeof(crf_str), "%d", crf);
    if (preview_set) {
        snprintf(filter, sizeof(filter), "scale=%u:%u:flags=lanczos",
                 preview_width, preview_height);
    }
    char *argv[48];
    int n = 0;
    argv[n++] = "ffmpeg";
    argv[n++] = "-y";
    argv[n++] = "-hide_banner";
    argv[n++] = "-loglevel";
    argv[n++] = "error";
    argv[n++] = "-f";
    argv[n++] = "rawvideo";
    argv[n++] = "-pix_fmt";
    argv[n++] = "rgba";
    argv[n++] = "-s";
    argv[n++] = size;
    argv[n++] = "-r";
    argv[n++] = fps;
    argv[n++] = "-i";
    argv[n++] = "pipe:0";
    if (preview_set) {
        argv[n++] = "-vf";
        argv[n++] = filter;
    }
    if (still_image) {
        argv[n++] = "-frames:v";
        argv[n++] = "1";
        argv[n++] = "-update";
        argv[n++] = "1";
        if (ends_with_ci(path, ".jpg") || ends_with_ci(path, ".jpeg")) {
            argv[n++] = "-c:v";
            argv[n++] = "mjpeg";
            argv[n++] = "-q:v";
            argv[n++] = "3";
        }
    } else {
        argv[n++] = "-an";
        argv[n++] = "-c:v";
        if (preview_set) {
            argv[n++] = "mpeg4";
            argv[n++] = "-q:v";
            argv[n++] = "4";
            argv[n++] = "-pix_fmt";
            argv[n++] = "yuv420p";
        } else if (codec == CODEC_H265) {
            argv[n++] = "libx265";
            argv[n++] = "-crf";
            argv[n++] = crf_str;
            argv[n++] = "-x265-params";
            argv[n++] = "log-level=error";
            argv[n++] = "-pix_fmt";
            argv[n++] = "yuv420p";
            argv[n++] = "-tag:v";
            argv[n++] = "hvc1";
        } else {
            argv[n++] = "libx264";
            argv[n++] = "-crf";
            argv[n++] = crf_str;
            argv[n++] = "-pix_fmt";
            argv[n++] = "yuv420p";
        }
        argv[n++] = "-movflags";
        argv[n++] = "+faststart";
    }
    argv[n++] = (char *)path;
    argv[n] = NULL;
    return qmg_spawn_stdin(argv, pid_out);
}

struct buffer {
    uint8_t *data;
    size_t len;
    size_t cap;
};

struct bit_writer {
    struct buffer *buf;
    size_t nbits;
};

static int buf_reserve(struct buffer *b, size_t extra) {
    if (b->len + extra <= b->cap)
        return 0;
    size_t cap = b->cap ? b->cap : 4096;
    while (cap < b->len + extra) {
        if (cap > SIZE_MAX / 2)
            return -1;
        cap *= 2;
    }
    uint8_t *p = realloc(b->data, cap);
    if (!p)
        return -1;
    b->data = p;
    b->cap = cap;
    return 0;
}

static int buf_put(struct buffer *b, const void *p, size_t n) {
    if (buf_reserve(b, n) != 0)
        return -1;
    memcpy(b->data + b->len, p, n);
    b->len += n;
    return 0;
}

static int buf_zero(struct buffer *b, size_t n) {
    if (buf_reserve(b, n) != 0)
        return -1;
    memset(b->data + b->len, 0, n);
    b->len += n;
    return 0;
}

static int buf_u16(struct buffer *b, uint16_t v) {
    uint8_t p[2] = { (uint8_t)v, (uint8_t)(v >> 8) };
    return buf_put(b, p, sizeof(p));
}

static int buf_align(struct buffer *b, size_t align) {
    size_t pad = (align - (b->len % align)) % align;
    return pad ? buf_zero(b, pad) : 0;
}

static int bw_bit(struct bit_writer *w, unsigned bit) {
    if ((w->nbits & 7) == 0) {
        if (buf_zero(w->buf, 1) != 0)
            return -1;
    }
    if (bit)
        w->buf->data[w->buf->len - 1] |= (uint8_t)(1u << (7 - (w->nbits & 7)));
    w->nbits++;
    return 0;
}

static int bw_bits(struct bit_writer *w, unsigned v, unsigned n) {
    for (unsigned i = n; i-- > 0;) {
        if (bw_bit(w, (v >> i) & 1) != 0)
            return -1;
    }
    return 0;
}

static void put16(uint8_t *p, uint16_t v) {
    p[0] = (uint8_t)v;
    p[1] = (uint8_t)(v >> 8);
}

static void put32(uint8_t *p, uint32_t v) {
    p[0] = (uint8_t)v;
    p[1] = (uint8_t)(v >> 8);
    p[2] = (uint8_t)(v >> 16);
    p[3] = (uint8_t)(v >> 24);
}

static int write_block(FILE *out, uint16_t version, uint16_t width,
                       uint16_t height, uint16_t frames, uint16_t index,
                       uint16_t fps, uint32_t c1, uint32_t c2,
                       const struct buffer *s1, const struct buffer *s2,
                       const struct buffer *s3) {
    uint64_t bs64 = 32u + (uint64_t)s1->len + s2->len + s3->len;
    if (bs64 > UINT32_MAX || bs64 > (uint64_t)width * height * 2u)
        return -1;

    uint32_t bs = (uint32_t)bs64;
    if (version >= 12 && index <= 1) {
        if (bs64 & 3u)
            return -1;
        bs = (uint32_t)(bs64 / 4u);
    }

    uint8_t hdr[32] = { 0 };
    hdr[0] = 'Q';
    hdr[1] = 'M';
    put16(hdr + 2, version);
    put32(hdr + 4, 0x80u | ((uint32_t)width << 16));
    if (version >= 12)
        hdr[11] = 0x20;
    put16(hdr + 8, height);
    put32(hdr + 12, bs);
    put16(hdr + 16, frames);
    put16(hdr + 18, index);
    put16(hdr + 20, fps);
    put32(hdr + 24, c1);
    put32(hdr + 28, c2);

    if (fwrite(hdr, 1, sizeof(hdr), out) != sizeof(hdr))
        return -1;
    if (s1->len && fwrite(s1->data, 1, s1->len, out) != s1->len)
        return -1;
    if (s2->len && fwrite(s2->data, 1, s2->len, out) != s2->len)
        return -1;
    if (s3->len && fwrite(s3->data, 1, s3->len, out) != s3->len)
        return -1;
    return 0;
}

struct delta_lookup {
    uint8_t idx[65536];
    uint8_t k[256];
    uint8_t bits[256];
};

static void delta_lookup_init(struct delta_lookup *dl, const int32_t *table) {
    memset(dl->idx, 0, sizeof(dl->idx));
    memset(dl->k, 0, sizeof(dl->k));
    memset(dl->bits, 0, sizeof(dl->bits));
    for (unsigned k = 0; k <= 6; k++) {
        unsigned base = 2u << k;
        unsigned count = 1u << (k + 1);
        for (unsigned b = 0; b < count; b++) {
            dl->k[base + b] = (uint8_t)k;
            dl->bits[base + b] = (uint8_t)b;
        }
    }
    for (unsigned idx = 2; idx <= 255; idx++) {
        uint16_t d = (uint16_t)table[idx];
        if (dl->idx[d] == 0)
            dl->idx[d] = (uint8_t)idx;
    }
}

static int fill_left_matches(const uint16_t *px, unsigned width,
                             unsigned x, unsigned y) {
    if (x == 0)
        return 0;
    for (unsigned r = 0; r < 4; r++) {
        uint16_t left = px[(size_t)(y + r) * width + x - 1];
        for (unsigned c = 0; c < 4; c++) {
            if (px[(size_t)(y + r) * width + x + c] != left)
                return 0;
        }
    }
    return 1;
}

static int sub_equal(const uint16_t *px, const uint16_t *prev,
                     unsigned width, unsigned x, unsigned y) {
    for (unsigned r = 0; r < 4; r++) {
        for (unsigned c = 0; c < 4; c++) {
            size_t p = (size_t)(y + r) * width + x + c;
            if (px[p] != prev[p])
                return 0;
        }
    }
    return 1;
}

static int macro_equal(const uint16_t *px, const uint16_t *prev,
                       unsigned width, unsigned x, unsigned y,
                       unsigned rows) {
    for (unsigned r = 0; r < rows; r++) {
        for (unsigned c = 0; c < 16; c++) {
            size_t p = (size_t)(y + r) * width + x + c;
            if (px[p] != prev[p])
                return 0;
        }
    }
    return 1;
}

static int tail_equal(const uint16_t *px, const uint16_t *prev,
                      unsigned width, unsigned full_width, unsigned y,
                      unsigned rows) {
    for (unsigned r = 0; r < rows; r++) {
        for (unsigned x = full_width; x < width; x++) {
            size_t p = (size_t)(y + r) * width + x;
            if (px[p] != prev[p])
                return 0;
        }
    }
    return 1;
}

static unsigned sub_pixel_cost(uint16_t val, uint16_t pred,
                               const struct delta_lookup *dl) {
    if (val == pred)
        return 1;
    uint8_t idx = dl->idx[(uint16_t)(val - pred)];
    if (idx != 0)
        return 1u + 3u + (unsigned)dl->k[idx] + 1u;
    return 20u;
}

static unsigned sub_pred_cost(const uint16_t *px, unsigned width,
                              unsigned x, unsigned y, ptrdiff_t off,
                              int valid, const struct delta_lookup *dl) {
    unsigned bits = 0;
    for (unsigned i = 0; i < 16; i++) {
        ptrdiff_t p = (ptrdiff_t)(y + (i >> 2)) * width + x + (i & 3);
        if (!valid) {
            bits += 20u;
        } else {
            bits += sub_pixel_cost(px[p], px[p + off], dl);
        }
    }
    return bits;
}

static unsigned sub_prev_cost(const uint16_t *px, const uint16_t *prev,
                              unsigned width, unsigned x, unsigned y,
                              const struct delta_lookup *dl) {
    unsigned bits = 0;
    for (unsigned i = 0; i < 16; i++) {
        ptrdiff_t p = (ptrdiff_t)(y + (i >> 2)) * width + x + (i & 3);
        bits += sub_pixel_cost(px[p], prev[p], dl);
    }
    return bits;
}

static unsigned frame0_pred_cost(const uint16_t *px, unsigned width,
                                 unsigned x, unsigned y, ptrdiff_t off,
                                 int valid, const struct delta_lookup *dl) {
    unsigned bits = 2u + 16u;
    if (!valid)
        return bits + 16u * 19u;
    for (unsigned i = 0; i < 16; i++) {
        ptrdiff_t p = (ptrdiff_t)(y + (i >> 2)) * width + x + (i & 3);
        uint16_t val = px[p];
        uint16_t pred = px[p + off];
        if (val == pred)
            continue;
        uint8_t idx = dl->idx[(uint16_t)(val - pred)];
        if (idx != 0)
            bits += 3u + (unsigned)dl->k[idx] + 1u;
        else
            bits += 3u + 16u;
    }
    return bits;
}

static int emit_frame0_pred(struct bit_writer *cw, struct bit_writer *kw,
                            struct buffer *side, const uint16_t *px,
                            unsigned width, unsigned x, unsigned y,
                            ptrdiff_t off, int valid, unsigned code,
                            const struct delta_lookup *dl) {
    if (bw_bits(cw, code, 2) != 0)
        return -1;
    uint16_t bitmap = 0;
    if (valid) {
        for (unsigned i = 0; i < 16; i++) {
            ptrdiff_t p = (ptrdiff_t)(y + (i >> 2)) * width + x + (i & 3);
            if (px[p] == px[p + off])
                bitmap |= (uint16_t)(1u << i);
        }
    }
    if (buf_u16(side, bitmap) != 0)
        return -1;
    for (unsigned i = 0; i < 16; i++) {
        ptrdiff_t p = (ptrdiff_t)(y + (i >> 2)) * width + x + (i & 3);
        uint16_t val = px[p];
        if (valid) {
            uint16_t pred = px[p + off];
            if (val == pred)
                continue;
            uint8_t idx = dl->idx[(uint16_t)(val - pred)];
            if (idx != 0) {
                uint8_t k = dl->k[idx];
                if (bw_bits(kw, k, 3) != 0 ||
                    bw_bits(cw, dl->bits[idx], (unsigned)k + 1u) != 0)
                    return -1;
                continue;
            }
        }
        if (bw_bits(kw, 7, 3) != 0 || buf_u16(side, val) != 0)
            return -1;
    }
    return 0;
}

static int emit_sub_pred(struct bit_writer *bw, struct buffer *literals,
                         const uint16_t *px, const uint16_t *ref,
                         unsigned width, unsigned x, unsigned y,
                         ptrdiff_t off, int valid,
                         const struct delta_lookup *dl) {
    for (unsigned i = 0; i < 16; i++) {
        ptrdiff_t p = (ptrdiff_t)(y + (i >> 2)) * width + x + (i & 3);
        uint16_t val = px[p];
        if (valid) {
            uint16_t pred = ref[p + off];
            if (val == pred) {
                if (bw_bit(bw, 1) != 0)
                    return -1;
                continue;
            }
            if (bw_bit(bw, 0) != 0)
                return -1;
            uint8_t idx = dl->idx[(uint16_t)(val - pred)];
            if (idx != 0) {
                uint8_t k = dl->k[idx];
                if (bw_bits(bw, k, 3) != 0 ||
                    bw_bits(bw, dl->bits[idx], (unsigned)k + 1u) != 0)
                    return -1;
                continue;
            }
            if (bw_bits(bw, 7, 3) != 0 || buf_u16(literals, val) != 0)
                return -1;
        } else {
            if (bw_bit(bw, 0) != 0 || bw_bits(bw, 7, 3) != 0 ||
                buf_u16(literals, val) != 0)
                return -1;
        }
    }
    return 0;
}

static unsigned choose_intra_sel(const uint16_t *px, unsigned width,
                                 unsigned x, unsigned y,
                                 const struct delta_lookup *dl,
                                 uint8_t *sel_out) {
    unsigned best = UINT_MAX;
    uint8_t best_sel = 0;
    for (unsigned sel = 0; sel < 4; sel++) {
        unsigned cost;
        if (sel == 3) {
            if (!fill_left_matches(px, width, x, y))
                continue;
            cost = 2u;
        } else if (sel == 0) {
            cost = 2u + sub_pred_cost(px, width, x, y, -1, x > 0, dl);
        } else if (sel == 1) {
            cost = 2u + sub_pred_cost(px, width, x, y,
                                      -(ptrdiff_t)width, y > 0, dl);
        } else {
            cost = 2u + sub_pred_cost(px, width, x, y,
                                      -(ptrdiff_t)width - 1,
                                      x > 0 && y > 0, dl);
        }
        if (cost < best) {
            best = cost;
            best_sel = (uint8_t)sel;
        }
    }
    *sel_out = best_sel;
    return best;
}

static unsigned choose_inter_code(const uint16_t *px, const uint16_t *prev,
                                  unsigned width, unsigned x, unsigned y,
                                  const struct delta_lookup *dl,
                                  uint8_t *code_out) {
    unsigned best = UINT_MAX;
    uint8_t best_code = 4;
    for (unsigned code = 0; code <= 5; code++) {
        unsigned cost;
        if (code == 0) {
            cost = 3u + sub_pred_cost(px, width, x, y, -1, x > 0, dl);
        } else if (code == 1) {
            cost = 3u + sub_pred_cost(px, width, x, y,
                                      -(ptrdiff_t)width, y > 0, dl);
        } else if (code == 2) {
            cost = 3u + sub_pred_cost(px, width, x, y,
                                      -(ptrdiff_t)width - 1,
                                      x > 0 && y > 0, dl);
        } else if (code == 3) {
            if (!fill_left_matches(px, width, x, y))
                continue;
            cost = 3u;
        } else if (code == 4) {
            cost = 3u + sub_prev_cost(px, prev, width, x, y, dl);
        } else {
            if (!sub_equal(px, prev, width, x, y))
                continue;
            cost = 3u;
        }
        if (cost < best) {
            best = cost;
            best_code = (uint8_t)code;
        }
    }
    *code_out = best_code;
    return best;
}

static int encode_frame0(FILE *out, uint16_t version, uint16_t width,
                         uint16_t height, uint16_t frames, uint16_t index,
                         uint16_t fps, const uint16_t *px) {
    struct buffer control = { 0 };
    struct buffer codes = { 0 };
    struct buffer side = { 0 };
    struct bit_writer cw = { &control, 0 };
    struct bit_writer kw = { &codes, 0 };
    struct delta_lookup dl;
    int rc = -1;

    delta_lookup_init(&dl, version == 11 ? qmg_delta_table_v11()
                                         : qmg_delta_table_v15());

    for (unsigned y = 0; y < height; y += 4) {
        for (unsigned x = 0; x < width; x += 4) {
            if (x > 0 && fill_left_matches(px, width, x, y)) {
                if (bw_bits(&cw, 3, 2) != 0)
                    goto done;
                continue;
            }

            unsigned best_bits = 2u + 16u + 16u * 19u;
            unsigned best_code = 0;
            ptrdiff_t best_off = 0;
            int best_valid = 0;
            if (x > 0) {
                unsigned cost = frame0_pred_cost(px, width, x, y, -1, 1, &dl);
                if (cost < best_bits) {
                    best_bits = cost;
                    best_code = 0;
                    best_off = -1;
                    best_valid = 1;
                }
            }
            if (y > 0) {
                ptrdiff_t off = -(ptrdiff_t)width;
                unsigned cost = frame0_pred_cost(px, width, x, y, off, 1, &dl);
                if (cost < best_bits) {
                    best_bits = cost;
                    best_code = 1;
                    best_off = off;
                    best_valid = 1;
                }
            }
            if (x > 0 && y > 0) {
                ptrdiff_t off = -(ptrdiff_t)width - 1;
                unsigned cost = frame0_pred_cost(px, width, x, y, off, 1, &dl);
                if (cost < best_bits) {
                    best_bits = cost;
                    best_code = 2;
                    best_off = off;
                    best_valid = 1;
                }
            }

            if (emit_frame0_pred(&cw, &kw, &side, px, width, x, y,
                                 best_off, best_valid, best_code, &dl) != 0)
                goto done;
        }
    }

    if (buf_align(&control, 4) != 0 || buf_align(&codes, 4) != 0 ||
        (version >= 12 && buf_align(&side, 4) != 0))
        goto done;

    uint32_t c1 = 32u + (uint32_t)control.len;
    uint32_t c2 = c1 + (uint32_t)codes.len;
    rc = write_block(out, version, width, height, frames, index, fps, c1,
                     c2, &control, &codes, &side);
done:
    free(control.data);
    free(codes.data);
    free(side.data);
    return rc;
}

static int encode_inter(FILE *out, uint16_t version, uint16_t width,
                        uint16_t height, uint16_t frames, uint16_t index,
                        uint16_t fps, const uint16_t *px,
                        const uint16_t *prev) {
    struct buffer bits = { 0 };
    struct buffer literals = { 0 };
    struct bit_writer bw = { &bits, 0 };
    struct delta_lookup dl;
    unsigned full_width = width & ~15u;
    unsigned tail_width = width - full_width;
    int rc = -1;

    delta_lookup_init(&dl, version == 11 ? qmg_delta_table_v11()
                                         : qmg_delta_table_v15());

    for (unsigned y0 = 0; y0 < height; y0 += 16) {
        unsigned rows = height - y0 < 16 ? height - y0 : 16;
        for (unsigned x0 = 0; x0 < full_width; x0 += 16) {
            if (macro_equal(px, prev, width, x0, y0, rows)) {
                if (bw_bit(&bw, 1) != 0 || bw_bit(&bw, 1) != 0)
                    goto done;
                continue;
            }

            uint8_t intra_sel[16];
            uint8_t inter_code[16];
            unsigned intra_total = 1u;
            unsigned inter_total = 3u;
            unsigned si = 0;
            for (unsigned sy = 0; sy < rows; sy += 4) {
                for (unsigned sx = 0; sx < 16; sx += 4) {
                    unsigned x = x0 + sx;
                    unsigned y = y0 + sy;
                    intra_total += choose_intra_sel(px, width, x, y, &dl,
                                                    &intra_sel[si]);
                    inter_total += choose_inter_code(px, prev, width, x, y,
                                                     &dl, &inter_code[si]);
                    si++;
                }
            }

            if (intra_total <= inter_total) {
                if (bw_bit(&bw, 0) != 0)
                    goto done;
                si = 0;
                for (unsigned sy = 0; sy < rows; sy += 4) {
                    for (unsigned sx = 0; sx < 16; sx += 4) {
                        unsigned x = x0 + sx;
                        unsigned y = y0 + sy;
                        uint8_t sel = intra_sel[si++];
                        if (bw_bits(&bw, sel, 2) != 0)
                            goto done;
                        if (sel == 3)
                            continue;
                        ptrdiff_t off = sel == 0 ? -1 :
                                        sel == 1 ? -(ptrdiff_t)width :
                                                   -(ptrdiff_t)width - 1;
                        int valid = sel == 0 ? x > 0 :
                                    sel == 1 ? y > 0 :
                                               (x > 0 && y > 0);
                        if (emit_sub_pred(&bw, &literals, px, px, width, x, y,
                                          off, valid, &dl) != 0)
                            goto done;
                    }
                }
            } else {
                if (bw_bit(&bw, 1) != 0 || bw_bit(&bw, 0) != 0 ||
                    bw_bit(&bw, 1) != 0)
                    goto done;
                si = 0;
                for (unsigned sy = 0; sy < rows; sy += 4) {
                    for (unsigned sx = 0; sx < 16; sx += 4) {
                        unsigned x = x0 + sx;
                        unsigned y = y0 + sy;
                        uint8_t code = inter_code[si++];
                        if (bw_bits(&bw, code, 3) != 0)
                            goto done;
                        if (code == 3 || code == 5)
                            continue;
                        if (code == 4) {
                            if (emit_sub_pred(&bw, &literals, px, prev,
                                              width, x, y, 0, 1, &dl) != 0)
                                goto done;
                        } else {
                            ptrdiff_t off = code == 0 ? -1 :
                                            code == 1 ? -(ptrdiff_t)width :
                                                        -(ptrdiff_t)width - 1;
                            int valid = code == 0 ? x > 0 :
                                        code == 1 ? y > 0 :
                                                    (x > 0 && y > 0);
                            if (emit_sub_pred(&bw, &literals, px, px, width,
                                              x, y, off, valid, &dl) != 0)
                                goto done;
                        }
                    }
                }
            }
        }

        if (tail_width) {
            if (tail_equal(px, prev, width, full_width, y0, rows)) {
                if (bw_bit(&bw, 1) != 0)
                    goto done;
            } else {
                if (bw_bit(&bw, 0) != 0)
                    goto done;
                for (unsigned sy = 0; sy < rows; sy += 4) {
                    for (unsigned sx = 0; sx < tail_width; sx += 4) {
                        unsigned x = full_width + sx;
                        unsigned y = y0 + sy;
                        uint8_t sel;
                        if (choose_intra_sel(px, width, x, y, &dl, &sel) ==
                            UINT_MAX)
                            goto done;
                        if (bw_bits(&bw, sel, 2) != 0)
                            goto done;
                        if (sel == 3)
                            continue;
                        ptrdiff_t off = sel == 0 ? -1 :
                                        sel == 1 ? -(ptrdiff_t)width :
                                                   -(ptrdiff_t)width - 1;
                        int valid = sel == 0 ? x > 0 :
                                    sel == 1 ? y > 0 :
                                               (x > 0 && y > 0);
                        if (emit_sub_pred(&bw, &literals, px, px, width, x, y,
                                          off, valid, &dl) != 0)
                            goto done;
                    }
                }
            }
        }
    }

    if (buf_align(&bits, 4) != 0 ||
        (version >= 12 && buf_align(&literals, 4) != 0))
        goto done;

    uint32_t c1 = 32u + (uint32_t)bits.len;
    rc = write_block(out, version, width, height, frames, index, fps, c1, 0,
                     &bits, &literals, &(struct buffer){ 0 });
done:
    free(bits.data);
    free(literals.data);
    return rc;
}

static uint16_t rgba_to_565(const uint8_t *p) {
    uint32_t r = ((uint32_t)p[0] * 31u + 127u) / 255u;
    uint32_t g = ((uint32_t)p[1] * 63u + 127u) / 255u;
    uint32_t b = ((uint32_t)p[2] * 31u + 127u) / 255u;
    return (uint16_t)((r << 11) | (g << 5) | b);
}


static int parse_u16_arg(const char *s, unsigned long max, unsigned long *out) {
    char *end = NULL;
    errno = 0;
    unsigned long v = strtoul(s, &end, 10);
    if (errno != 0 || !end || *end || v == 0 || v > max)
        return -1;
    *out = v;
    return 0;
}
static uint16_t decode_play_fps(uint16_t metadata_fps) {
    return metadata_fps ? metadata_fps : 30;
}
static uint16_t encode_fps_for(int image_mode, int fps_set,
                               uint16_t fps_override, uint16_t source_fps) {
    if (image_mode)
        return fps_set ? fps_override : 1;
    uint16_t fps = fps_set ? fps_override : source_fps;
    return fps ? fps : 1;
}
static int format_fit_filter(char *buf, size_t size, uint16_t width,
                             uint16_t height) {
    int n = snprintf(
        buf, size,
        "scale=%u:%u:force_original_aspect_ratio=increase,crop=%u:%u,setsar=1",
        width, height, width, height);
    return n > 0 && (size_t)n < size ? 0 : -1;
}
static int parse_preview_size(const char *arg, uint16_t *width,
                              uint16_t *height) {
    const char *sep = strchr(arg, 'x');
    if (!sep)
        sep = strchr(arg, 'X');
    if (!sep || sep == arg || !sep[1])
        return -1;
    char wbuf[16], hbuf[16];
    size_t wl = (size_t)(sep - arg);
    size_t hl = strlen(sep + 1);
    if (wl >= sizeof(wbuf) || hl >= sizeof(hbuf))
        return -1;
    memcpy(wbuf, arg, wl);
    wbuf[wl] = '\0';
    memcpy(hbuf, sep + 1, hl + 1);
    unsigned long w, h;
    if (parse_u16_arg(wbuf, 65535, &w) != 0 ||
        parse_u16_arg(hbuf, 65535, &h) != 0)
        return -1;
    *width = (uint16_t)w;
    *height = (uint16_t)h;
    return 0;
}
static int is_still_image_output(const char *path) {
    return path && (ends_with_ci(path, ".png") ||
                    ends_with_ci(path, ".jpg") ||
                    ends_with_ci(path, ".jpeg"));
}

static int probe_video(const char *path, uint16_t *width, uint16_t *height,
                       uint16_t *fps, int image_mode) {
    char *argv[] = {
        "ffprobe", "-v", "error", "-select_streams", "v:0",
        "-show_entries", "stream=width,height,r_frame_rate",
        "-of", "default=nw=1:nk=1", (char *)path, NULL,
    };
    qmg_pid_t pid;
    FILE *fp = qmg_spawn_stdout(argv, &pid);
    if (!fp)
        return -1;
    char lines[3][64] = { { 0 } };
    int got = 0;
    while (got < 3 && fgets(lines[got], sizeof lines[got], fp))
        got++;
    fclose(fp);
    int exit_code;
    if (qmg_wait(pid, &exit_code) != 0 || exit_code != 0 || got < 2)
        return -1;

    for (int i = 0; i < got; i++) {
        char *nl = strchr(lines[i], '\n');
        if (nl)
            *nl = '\0';
    }
    unsigned long w, h;
    if (parse_u16_arg(lines[0], 65535, &w) != 0 ||
        parse_u16_arg(lines[1], 65535, &h) != 0)
        return -1;
    unsigned long rounded_fps = 1;
    int fps_ok = 0;
    char *slash = got >= 3 ? strchr(lines[2], '/') : NULL;
    if (slash) {
        *slash = '\0';
        unsigned long num, den;
        if (parse_u16_arg(lines[2], 1000000, &num) == 0 &&
            parse_u16_arg(slash + 1, 1000000, &den) == 0) {
            unsigned long long rounded =
                ((unsigned long long)num + den / 2) / den;
            if (rounded >= 1 && rounded <= 65535) {
                rounded_fps = (unsigned long)rounded;
                fps_ok = 1;
            }
        }
    }
    if (!fps_ok && !image_mode)
        return -1;
    *width = (uint16_t)w;
    *height = (uint16_t)h;
    *fps = (uint16_t)rounded_fps;
    return 0;
}

static FILE *open_ffmpeg_input(const char *path, uint16_t width,
                               uint16_t height, uint16_t fps, int image_mode,
                               int fit_mode, qmg_pid_t *pid_out) {
    char size[32];
    char fps_str[16];
    char filter[256];
    snprintf(size, sizeof(size), "%ux%u", width, height);
    snprintf(fps_str, sizeof(fps_str), "%u", fps);
    if (format_fit_filter(filter, sizeof(filter), width, height) != 0)
        return NULL;
    char *argv[48];
    int n = 0;
    argv[n++] = "ffmpeg";
    argv[n++] = "-v";
    argv[n++] = "error";
    argv[n++] = "-i";
    argv[n++] = (char *)path;
    argv[n++] = "-an";
    if (image_mode) {
        argv[n++] = "-frames:v";
        argv[n++] = "1";
    }
    if (fit_mode) {
        argv[n++] = "-vf";
        argv[n++] = filter;
    } else {
        argv[n++] = "-s";
        argv[n++] = size;
    }
    argv[n++] = "-r";
    argv[n++] = fps_str;
    argv[n++] = "-f";
    argv[n++] = "rawvideo";
    argv[n++] = "-pix_fmt";
    argv[n++] = "rgba";
    argv[n++] = "pipe:1";
    argv[n] = NULL;
    return qmg_spawn_stdout(argv, pid_out);
}

static int encode_stream(FILE *in, const char *out_path, uint16_t version,
                         uint16_t width, uint16_t height, uint16_t fps) {
    FILE *out = fopen(out_path, "wb");
    if (!out) {
        fprintf(stderr, "openqmg: %s: %s\n", out_path, strerror(errno));
        return 1;
    }

    size_t pixels = (size_t)width * height;
    size_t frame_bytes = pixels * 4;
    uint8_t *rgba = malloc(frame_bytes);
    uint16_t *cur = malloc(pixels * sizeof(uint16_t));
    uint16_t *prev = malloc(pixels * sizeof(uint16_t));
    long *offsets = NULL;
    size_t offset_count = 0;
    size_t offset_cap = 0;
    uint32_t frame_count = 0;
    int rc = 1;

    if (!rgba || !cur || !prev) {
        fprintf(stderr, "openqmg: out of memory\n");
        goto done;
    }

    for (;;) {
        size_t got = fread(rgba, 1, frame_bytes, in);
        if (got == 0) {
            if (ferror(in)) {
                fprintf(stderr, "openqmg: read failed\n");
                goto done;
            }
            break;
        }
        if (got != frame_bytes) {
            fprintf(stderr, "openqmg: input ends in the middle of a frame\n");
            goto done;
        }
        if (frame_count == 65535) {
            fprintf(stderr, "openqmg: too many frames\n");
            goto done;
        }

        for (size_t i = 0; i < pixels; i++)
            cur[i] = rgba_to_565(rgba + i * 4);

        long off = ftell(out);
        if (off < 0) {
            fprintf(stderr, "openqmg: %s: %s\n", out_path, strerror(errno));
            goto done;
        }
        if (offset_count == offset_cap) {
            size_t cap = offset_cap ? offset_cap * 2 : 64;
            long *p = realloc(offsets, cap * sizeof(long));
            if (!p) {
                fprintf(stderr, "openqmg: out of memory\n");
                goto done;
            }
            offsets = p;
            offset_cap = cap;
        }
        offsets[offset_count++] = off;

        int err;
        if (frame_count == 0)
            err = encode_frame0(out, version, width, height, 0, 1, fps, cur);
        else
            err = encode_inter(out, version, width, height, 0,
                               (uint16_t)(frame_count + 1), fps, cur, prev);
        if (err != 0) {
            fprintf(stderr, "openqmg: failed to encode frame %u\n",
                    frame_count);
            goto done;
        }

        uint16_t *t = prev;
        prev = cur;
        cur = t;
        frame_count++;
    }

    if (frame_count == 0) {
        fprintf(stderr, "openqmg: no frames in input\n");
        goto done;
    }

    uint8_t count_bytes[2];
    put16(count_bytes, (uint16_t)frame_count);
    for (size_t i = 0; i < offset_count; i++) {
        if (fseek(out, offsets[i] + 16, SEEK_SET) != 0 ||
            fwrite(count_bytes, 1, 2, out) != 2) {
            fprintf(stderr, "openqmg: %s: %s\n", out_path, strerror(errno));
            goto done;
        }
    }
    if (fflush(out) != 0 || ferror(out)) {
        fprintf(stderr, "openqmg: %s: %s\n", out_path, strerror(errno));
        goto done;
    }
    rc = 0;

done:
    free(rgba);
    free(cur);
    free(prev);
    free(offsets);
    if (fclose(out) != 0)
        rc = 1;
    return rc;
}

struct cli_options {
    int info_only;
    enum video_codec codec;
    int crf;
    int codec_set;
    int crf_set;
    int width_set;
    int height_set;
    int fps_set;
    int image_mode;
    int fit_mode;
    int preview_set;
    uint16_t width;
    uint16_t height;
    uint16_t fps;
    uint16_t preview_width;
    uint16_t preview_height;
    uint16_t qmg_version;
    const char *input;
    const char *output;
};

static int check_encode_size(uint16_t version, uint16_t width,
                             uint16_t height) {
    if (version == 11) {
        if ((width & 3u) || (height & 15u)) {
            fprintf(stderr,
                    "openqmg: width must be a multiple of 4 and height a multiple of 16\n");
            return -1;
        }
    } else if ((width & 3u) || (height & 3u)) {
        fprintf(stderr, "openqmg: width and height must be multiples of 4\n");
        return -1;
    }
    return 0;
}

static int is_raw_input(const char *path) {
    return strcmp(path, "-") == 0 || ends_with_ci(path, ".rgba") ||
           ends_with_ci(path, ".raw");
}

static int run_encode_mode(const struct cli_options *opt) {
    if (opt->codec_set)
        fprintf(stderr,
                "openqmg: warning: --codec: This flag is for decode only.\n");
    if (opt->crf_set)
        fprintf(stderr,
                "openqmg: warning: --crf: This flag is for decode only.\n");
    if (opt->preview_set) {
        fprintf(stderr, "openqmg: --preview is for decode only\n");
        return 2;
    }

    uint16_t width, height, fps;
    if (is_raw_input(opt->input)) {
        if (!opt->width_set || !opt->height_set || !opt->fps_set) {
            fprintf(stderr,
                    "openqmg: raw RGBA input requires --width, --height, and --fps\n");
            return 2;
        }
        width = opt->width;
        height = opt->height;
        fps = opt->fps;
        if (check_encode_size(opt->qmg_version, width, height) != 0)
            return 2;
        FILE *in = stdin;
        if (strcmp(opt->input, "-") != 0) {
            in = fopen(opt->input, "rb");
            if (!in) {
                fprintf(stderr, "openqmg: %s: %s\n", opt->input,
                        strerror(errno));
                return 1;
            }
        }
        int rc = encode_stream(in, opt->output, opt->qmg_version, width,
                               height, fps);
        if (in != stdin && fclose(in) != 0 && rc == 0)
            rc = 1;
        return rc;
    }

    if (opt->width_set != opt->height_set) {
        fprintf(stderr, "openqmg: --width and --height must be supplied together\n");
        return 2;
    }

    uint16_t source_w = 0, source_h = 0, source_fps = 0;
    if (probe_video(opt->input, &source_w, &source_h, &source_fps,
                    opt->image_mode) != 0) {
        fprintf(stderr, "openqmg: %s: failed to probe media\n", opt->input);
        return 1;
    }
    width = opt->width_set ? opt->width : source_w;
    height = opt->height_set ? opt->height : source_h;
    fps = encode_fps_for(opt->image_mode, opt->fps_set, opt->fps, source_fps);
    if (check_encode_size(opt->qmg_version, width, height) != 0)
        return 2;

    qmg_pid_t child = -1;
    FILE *in = open_ffmpeg_input(opt->input, width, height, fps,
                                 opt->image_mode, opt->fit_mode, &child);
    if (!in)
        return 1;
    int rc = encode_stream(in, opt->output, opt->qmg_version, width, height,
                           fps);
    if (fclose(in) != 0 && rc == 0)
        rc = 1;
    int exit_code;
    if (qmg_wait(child, &exit_code) != 0) {
        fprintf(stderr, "openqmg: wait: %s\n", strerror(errno));
        rc = 1;
    } else if (exit_code != 0) {
        fprintf(stderr, "openqmg: ffmpeg failed\n");
        rc = 1;
    }
    return rc;
}

static int run_decode_mode(const struct cli_options *opt) {
    const char *path = opt->input;
    const char *output_path = opt->output;
    size_t qmg_size = 0;
    uint8_t *qmg = read_file(path, &qmg_size);
    if (!qmg)
        return 1;

    struct qmg_info info;
    if (parse_qmg(qmg, qmg_size, &info) != 0) {
        fprintf(stderr, "openqmg: %s: not a valid QMG file\n", path);
        free(qmg);
        return 1;
    }

    if (opt->info_only) {
        printf("file: %s\n", path);
        printf("size: %zu\n", qmg_size);
        printf("version: %u\n", info.version);
        printf("width: %u\n", info.width);
        printf("height: %u\n", info.height);
        printf("frames: %u\n", info.frames);
        printf("fps: %u\n", info.fps);
        printf("flags: 0x%04x\n", info.flags);
        free(qmg);
        return 0;
    }

    size_t pixels = (size_t)info.width * info.height;
    uint16_t *frame[2] = {
        malloc(pixels * sizeof(uint16_t)),
        malloc(pixels * sizeof(uint16_t)),
    };
    if (!frame[0] || !frame[1]) {
        fprintf(stderr, "openqmg: out of memory\n");
        free(frame[0]);
        free(frame[1]);
        free(qmg);
        return 1;
    }

    int still_image = is_still_image_output(output_path);
    if (opt->preview_set &&
        (!output_path || (!ends_with_ci(output_path, ".mp4") &&
                          !still_image))) {
        fprintf(stderr, "openqmg: --preview requires .mp4, .png, or .jpg output\n");
        free(frame[0]);
        free(frame[1]);
        free(qmg);
        return 2;
    }
    FILE *out = stdout;
    qmg_pid_t child = -1;
    int close_out = 0;
    if (output_path && strcmp(output_path, "-") != 0) {
        if (ends_with_ci(output_path, ".mp4") || still_image) {
            out = open_ffmpeg(output_path, &info, opt->codec, opt->crf,
                              opt->preview_set, opt->preview_width,
                              opt->preview_height, still_image, &child);
            if (!out) {
                free(frame[0]);
                free(frame[1]);
                free(qmg);
                return 1;
            }
            close_out = 1;
        } else if (ends_with_ci(output_path, ".rgba") ||
                   ends_with_ci(output_path, ".raw")) {
            out = fopen(output_path, "wb");
            if (!out) {
                fprintf(stderr, "openqmg: %s: %s\n", output_path,
                        strerror(errno));
                free(frame[0]);
                free(frame[1]);
                free(qmg);
                return 1;
            }
            close_out = 1;
        } else {
            fprintf(stderr, "openqmg: unsupported output format: %s\n",
                    output_path);
            free(frame[0]);
            free(frame[1]);
            free(qmg);
            return 2;
        }
    }

    size_t offset = 0;
    int rc = 0;
    for (uint16_t i = 0; i < info.frames; i++) {
        uint32_t bs;
        uint16_t *dst = frame[i & 1];
        int err;
        if (qmg_block_size(qmg + offset, &bs) != 0) {
            fprintf(stderr, "openqmg: failed to decode frame %u\n", i);
            rc = 1;
            break;
        }
        if (info.version == 11) {
            if (i == 0)
                err = qmg_decode_v11_a9ll(qmg, qmg_size, offset, info.width,
                                          info.height, dst);
            else
                err = qmg_decode_v11_ani(qmg, qmg_size, offset, info.width,
                                         info.height, frame[(i - 1) & 1],
                                         dst);
        } else {
            if (i == 0)
                err = qmg_decode_v15_a9ll(qmg, qmg_size, offset, info.width,
                                          info.height, dst);
            else
                err = qmg_decode_v15_ani(qmg, qmg_size, offset, info.width,
                                         info.height, frame[(i - 1) & 1],
                                         dst);
        }
        if (err != 0) {
            fprintf(stderr, "openqmg: failed to decode frame %u\n", i);
            rc = 1;
            break;
        }
        if (emit_frame(out, dst, pixels) != 0) {
            if (out != stdout || errno != EPIPE) {
                if (child < 0)
                    fprintf(stderr, "openqmg: write failed\n");
                rc = 1;
            }
            break;
        }
        offset += bs;
        if (still_image)
            break;
    }

    free(frame[0]);
    free(frame[1]);
    free(qmg);

    if (close_out && fclose(out) != 0 && rc == 0) {
        fprintf(stderr, "openqmg: write failed\n");
        rc = 1;
    }
    if (child > 0) {
        int exit_code;
        if (qmg_wait(child, &exit_code) != 0) {
            fprintf(stderr, "openqmg: wait: %s\n", strerror(errno));
            rc = 1;
        } else if (exit_code != 0) {
            fprintf(stderr, "openqmg: ffmpeg failed\n");
            rc = 1;
        }
    }
    return rc;
}

static void usage(const char *argv0) {
    fprintf(stderr,
            "usage: %s [OPTIONS] INPUT OUTPUT\n"
            "       %s [OPTIONS] INPUT.qmg\n"
            "\n"
            "Converts between Samsung QMG animations and raw RGBA/H.264/H.265 video.\n"
            "\n"
            "decode:\n"
            "  %s input.qmg output.mp4   H.264/H.265 via ffmpeg\n"
            "  %s input.qmg output.rgba  raw RGBA8888\n"
            "  %s input.qmg              raw RGBA8888 on stdout\n"
            "\n"
            "encode:\n"
            "  %s input.mp4 output.qmg   video via ffmpeg\n"
            "  %s --width W --height H --fps F input.rgba output.qmg\n"
            "  %s --image --fit --width W --height H input.jpg output.qmg\n"
            "  %s --preview WxH input.qmg output.mp4\n"
            "  %s --preview WxH input.qmg output.png\n"
            "\n"
            "options:\n"
            "  --info             Show QMG info\n"
            "  --codec h264|h265  Decode .mp4 codec (default h264)\n"
            "  --crf N            Decode .mp4 compression 0..51 (default 23)\n"
            "  --width N          Raw input or target media width\n"
            "  --height N         Raw input or target media height\n"
            "  --fps N            Raw input or media FPS override\n"
            "  --image            Treat media input as a single-frame image\n"
            "  --fit              Zoom-fill media to target width/height\n"
            "  --preview WxH      Decode to preview-sized mp4/png/jpg\n"
            "  --qmg-version N    QMG output version 11|15 (default 15)\n",
            argv0, argv0, argv0, argv0, argv0, argv0, argv0, argv0, argv0);
}

int main(int argc, char **argv) {
#ifdef _WIN32
    _setmode(_fileno(stdin), _O_BINARY);
    _setmode(_fileno(stdout), _O_BINARY);
#else
    signal(SIGPIPE, SIG_IGN);
#endif

    struct cli_options opt = {
        .codec = CODEC_H264,
        .crf = 23,
        .qmg_version = 15,
    };
    for (int i = 1; i < argc; i++) {
        if (strcmp(argv[i], "--info") == 0 || strcmp(argv[i], "-i") == 0) {
            opt.info_only = 1;
        } else if (strcmp(argv[i], "--image") == 0) {
            opt.image_mode = 1;
        } else if (strcmp(argv[i], "--fit") == 0) {
            opt.fit_mode = 1;
        } else if (strcmp(argv[i], "--preview") == 0) {
            if (++i >= argc) {
                usage(argv[0]);
                return 2;
            }
            uint16_t pw, ph;
            if (parse_preview_size(argv[i], &pw, &ph) != 0) {
                fprintf(stderr, "openqmg: invalid preview size: %s\n",
                        argv[i]);
                return 2;
            }
            opt.preview_width = pw;
            opt.preview_height = ph;
            opt.preview_set = 1;
        } else if (strcmp(argv[i], "--help") == 0 ||
                   strcmp(argv[i], "-h") == 0) {
            usage(argv[0]);
            return 0;
        } else if (strcmp(argv[i], "--codec") == 0 ||
                   strcmp(argv[i], "-c") == 0) {
            if (++i >= argc) {
                usage(argv[0]);
                return 2;
            }
            if (strcmp(argv[i], "h264") == 0 ||
                strcmp(argv[i], "libx264") == 0) {
                opt.codec = CODEC_H264;
            } else if (strcmp(argv[i], "h265") == 0 ||
                       strcmp(argv[i], "hevc") == 0 ||
                       strcmp(argv[i], "libx265") == 0) {
                opt.codec = CODEC_H265;
            } else {
                fprintf(stderr, "openqmg: unknown codec: %s\n", argv[i]);
                return 2;
            }
            opt.codec_set = 1;
        } else if (strcmp(argv[i], "--crf") == 0 ||
                   strcmp(argv[i], "--compression") == 0) {
            if (++i >= argc) {
                usage(argv[0]);
                return 2;
            }
            char *end = NULL;
            errno = 0;
            long v = strtol(argv[i], &end, 10);
            if (errno != 0 || !end || *end || v < 0 || v > 51) {
                fprintf(stderr, "openqmg: invalid CRF: %s\n", argv[i]);
                return 2;
            }
            opt.crf = (int)v;
            opt.crf_set = 1;
        } else if (strcmp(argv[i], "--width") == 0) {
            if (++i >= argc) {
                usage(argv[0]);
                return 2;
            }
            unsigned long v;
            if (parse_u16_arg(argv[i], 65535, &v) != 0) {
                fprintf(stderr, "openqmg: invalid width: %s\n", argv[i]);
                return 2;
            }
            opt.width = (uint16_t)v;
            opt.width_set = 1;
        } else if (strcmp(argv[i], "--height") == 0) {
            if (++i >= argc) {
                usage(argv[0]);
                return 2;
            }
            unsigned long v;
            if (parse_u16_arg(argv[i], 65535, &v) != 0) {
                fprintf(stderr, "openqmg: invalid height: %s\n", argv[i]);
                return 2;
            }
            opt.height = (uint16_t)v;
            opt.height_set = 1;
        } else if (strcmp(argv[i], "--fps") == 0) {
            if (++i >= argc) {
                usage(argv[0]);
                return 2;
            }
            unsigned long v;
            if (parse_u16_arg(argv[i], 65535, &v) != 0) {
                fprintf(stderr, "openqmg: invalid fps: %s\n", argv[i]);
                return 2;
            }
            opt.fps = (uint16_t)v;
            opt.fps_set = 1;
        } else if (strcmp(argv[i], "--qmg-version") == 0) {
            if (++i >= argc) {
                usage(argv[0]);
                return 2;
            }
            unsigned long v;
            if (parse_u16_arg(argv[i], 65535, &v) != 0 ||
                (v != 11 && v != 15)) {
                fprintf(stderr, "openqmg: invalid QMG version: %s\n",
                        argv[i]);
                return 2;
            }
            opt.qmg_version = (uint16_t)v;
        } else if (!opt.input) {
            opt.input = argv[i];
        } else if (!opt.output) {
            opt.output = argv[i];
        } else {
            usage(argv[0]);
            return 2;
        }
    }
    if (!opt.input) {
        usage(argv[0]);
        return 2;
    }
    if (!opt.info_only && opt.output && ends_with_ci(opt.output, ".qmg"))
        return run_encode_mode(&opt);
    return run_decode_mode(&opt);
}
