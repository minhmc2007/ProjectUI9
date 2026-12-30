/* Host-side unit tests for the OpenQMG helpers added for ProjectUI.
 * The CLI entry point is renamed so its static helpers can be tested directly.
 */
#define main openqmg_program_main
#include "../src/openqmg.c"
#undef main

static int failures;

#define CHECK(cond)                                                           \
    do {                                                                      \
        if (!(cond)) {                                                        \
            fprintf(stderr, "FAIL %s:%d: %s\n", __FILE__, __LINE__, #cond);   \
            failures++;                                                       \
        }                                                                     \
    } while (0)

static void test_put16(uint8_t *p, uint16_t v) {
    p[0] = (uint8_t)(v & 0xffu);
    p[1] = (uint8_t)((v >> 8) & 0xffu);
}

static void test_put32(uint8_t *p, uint32_t v) {
    p[0] = (uint8_t)(v & 0xffu);
    p[1] = (uint8_t)((v >> 8) & 0xffu);
    p[2] = (uint8_t)((v >> 16) & 0xffu);
    p[3] = (uint8_t)((v >> 24) & 0xffu);
}

static void make_header(uint8_t *h, uint16_t version, uint16_t width,
                        uint16_t height, uint16_t frames, uint16_t fps,
                        uint32_t block) {
    memset(h, 0, QMG_HEADER_SIZE);
    h[0] = 'Q';
    h[1] = 'M';
    test_put16(h + 2, version);
    test_put16(h + 6, width);
    test_put16(h + 8, height);
    test_put32(h + 12, block);
    test_put16(h + 16, frames);
    test_put16(h + 20, fps);
    test_put16(h + 22, 0x5a00u);
}

static void test_fps_helpers(void) {
    CHECK(decode_play_fps(0) == 30);
    CHECK(decode_play_fps(15) == 15);
    CHECK(decode_play_fps(65535) == 65535);

    /* Image conversion is always a one-frame still unless explicitly overridden. */
    CHECK(encode_fps_for(1, 0, 0, 60) == 1);
    CHECK(encode_fps_for(1, 1, 24, 60) == 24);
    CHECK(encode_fps_for(0, 1, 24, 60) == 24);
    CHECK(encode_fps_for(0, 0, 0, 60) == 60);
    CHECK(encode_fps_for(0, 0, 0, 0) == 1);
}

static void test_fit_and_preview_helpers(void) {
    char buf[160];
    CHECK(format_fit_filter(buf, sizeof buf, 1080, 2340) == 0);
    CHECK(strcmp(buf,
                 "scale=1080:2340:force_original_aspect_ratio=increase,"
                 "crop=1080:2340,setsar=1") == 0);
    CHECK(format_fit_filter(buf, 8, 1080, 2340) == -1);

    uint16_t w = 0, h = 0;
    CHECK(parse_preview_size("540x1170", &w, &h) == 0);
    CHECK(w == 540 && h == 1170);
    w = 0;
    h = 0;
    CHECK(parse_preview_size("720X1280", &w, &h) == 0);
    CHECK(w == 720 && h == 1280);
    CHECK(parse_preview_size("0x100", &w, &h) == -1);
    CHECK(parse_preview_size("100x0", &w, &h) == -1);
    CHECK(parse_preview_size("100x", &w, &h) == -1);
    CHECK(parse_preview_size("x100", &w, &h) == -1);
    CHECK(parse_preview_size("100", &w, &h) == -1);
    CHECK(parse_preview_size("100x65536", &w, &h) == -1);
    CHECK(parse_preview_size("100000x100", &w, &h) == -1);
}

static void test_output_helpers(void) {
    CHECK(ends_with_ci("boot.png", ".PNG"));
    CHECK(ends_with_ci("A.JPG", ".jpg"));
    CHECK(!ends_with_ci("png", ".png"));

    CHECK(is_still_image_output("main.png"));
    CHECK(is_still_image_output("main.JPG"));
    CHECK(is_still_image_output("loop.jpeg"));
    CHECK(!is_still_image_output("loop.mp4"));
    CHECK(!is_still_image_output("loop.png.tmp"));
    CHECK(!is_still_image_output(NULL));
}

static void test_arg_limits(void) {
    unsigned long v = 0;
    CHECK(parse_u16_arg("1", 120, &v) == 0 && v == 1);
    CHECK(parse_u16_arg("120", 120, &v) == 0 && v == 120);
    CHECK(parse_u16_arg("121", 120, &v) == -1);
    CHECK(parse_u16_arg("0", 120, &v) == -1);
    CHECK(parse_u16_arg("abc", 120, &v) == -1);
    CHECK(parse_u16_arg("30x", 120, &v) == -1);
    CHECK(parse_u16_arg("-1", 120, &v) == -1);
    CHECK(parse_u16_arg("", 120, &v) == -1);
}

static void test_qmg_info_and_blocks(void) {
    uint8_t hdr[QMG_HEADER_SIZE];
    make_header(hdr, 15, 1080, 2340, 1, 0, 8);
    struct qmg_info info;
    memset(&info, 0, sizeof info);
    CHECK(parse_qmg(hdr, sizeof hdr, &info) == 0);
    CHECK(info.version == 15);
    CHECK(info.width == 1080);
    CHECK(info.height == 2340);
    CHECK(info.frames == 1);
    CHECK(info.fps == 0);
    CHECK(info.flags == 0x5a00u);

    uint32_t block = 0;
    CHECK(qmg_block_size(hdr, &block) == 0 && block == QMG_HEADER_SIZE);
    hdr[4] = 0x80u;
    test_put16(hdr + 18, 2);
    CHECK(qmg_block_size(hdr, &block) == -1);
    hdr[4] = 0;
    test_put32(hdr + 12, 0x40000001u);
    CHECK(qmg_block_size(hdr, &block) == -1);

    make_header(hdr, 15, 1080, 2340, 1, 30, 8);
    CHECK(parse_qmg(hdr, sizeof hdr - 1, &info) == -1);
    hdr[0] = 'X';
    CHECK(parse_qmg(hdr, sizeof hdr, &info) == -1);
    hdr[0] = 'Q';
    test_put16(hdr + 6, 0);
    CHECK(parse_qmg(hdr, sizeof hdr, &info) == -1);

    uint8_t two[QMG_HEADER_SIZE * 2];
    make_header(two, 15, 720, 1280, 2, 24, 8);
    memcpy(two + QMG_HEADER_SIZE, two, QMG_HEADER_SIZE);
    CHECK(parse_qmg(two, sizeof two, &info) == 0);
    CHECK(info.frames == 2 && info.fps == 24);
    CHECK(parse_qmg(two, sizeof two - 1, &info) == -1);
    make_header(two, 15, 720, 1280, 1, 24, 8);
    CHECK(parse_qmg(two, sizeof two, &info) == -1);

    /* v11 uses a direct byte block size instead of v15's unit blocks. */
    make_header(hdr, 11, 720, 1280, 1, 15, 32);
    CHECK(parse_qmg(hdr, sizeof hdr, &info) == 0);
    CHECK(info.version == 11 && info.fps == 15);
}

static void test_pixel_export(void) {
    uint8_t white[4] = { 255, 255, 255, 255 };
    uint8_t red[4] = { 255, 0, 0, 255 };
    uint8_t green[4] = { 0, 255, 0, 255 };
    uint8_t blue[4] = { 0, 0, 255, 255 };
    CHECK(rgba_to_565(white) == 0xffffu);
    CHECK(rgba_to_565(red) == 0xf800u);
    CHECK(rgba_to_565(green) == 0x07e0u);
    CHECK(rgba_to_565(blue) == 0x001fu);

    uint16_t px[3] = { 0xf800u, 0x07e0u, 0x001fu };
    FILE *f = tmpfile();
    CHECK(f != NULL);
    if (f) {
        CHECK(emit_frame(f, px, 3) == 0);
        rewind(f);
        uint8_t out[12];
        CHECK(fread(out, 1, sizeof out, f) == sizeof out);
        CHECK(out[0] == 255 && out[1] == 0 && out[2] == 0 && out[3] == 255);
        CHECK(out[4] == 0 && out[5] == 255 && out[6] == 0 && out[7] == 255);
        CHECK(out[8] == 0 && out[9] == 0 && out[10] == 255 && out[11] == 255);
        fclose(f);
    }
}

int main(void) {
    test_fps_helpers();
    test_fit_and_preview_helpers();
    test_output_helpers();
    test_arg_limits();
    test_qmg_info_and_blocks();
    test_pixel_export();
    if (failures != 0) {
        fprintf(stderr, "openqmg unit tests: %d failure(s)\n", failures);
        return 1;
    }
    printf("openqmg unit tests: passed\n");
    return 0;
}
