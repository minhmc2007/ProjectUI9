#!/bin/sh
# Build the arm64 native runtime binaries under build/native/bin/.
# This target is explicit only: make build and make test never invoke it.
set -eu

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
lock="$ROOT/toolchain.lock"
native_root="$ROOT/build/native"
bin_dir="$native_root/bin"
cache_dir="$native_root/cache"
src_dir="$native_root/src"
build_dir="$native_root/build"
prefix_dir="$native_root/prefix"

die() {
    echo "native: $*" >&2
    exit 1
}

lock_val() {
    awk -F= -v key="$1" '$1 == key { sub(/^[^=]*=/, ""); print; exit }' "$lock"
}

sha256_file() {
    sha256sum "$1" | awk '{print $1}'
}

[ -f "$lock" ] || die "missing toolchain.lock"

NATIVE_TARGET=$(lock_val native_target)
NATIVE_ARCH=$(lock_val native_arch)
NATIVE_API=$(lock_val native_api)
FFMPEG_VERSION=$(lock_val ffmpeg_version)
FFMPEG_URL=$(lock_val ffmpeg_url)
FFMPEG_SHA=$(lock_val ffmpeg_sha256)
for pair in \
    "native_target:$NATIVE_TARGET" \
    "native_arch:$NATIVE_ARCH" \
    "native_api:$NATIVE_API" \
    "ffmpeg_version:$FFMPEG_VERSION" \
    "ffmpeg_url:$FFMPEG_URL" \
    "ffmpeg_sha256:$FFMPEG_SHA"; do
    value=${pair#*:}
    key=${pair%%:*}
    [ -n "$value" ] || die "toolchain.lock is missing $key"
done
[ "${#FFMPEG_SHA}" -eq 64 ] || die "ffmpeg_sha256 must be a SHA-256 hex digest"

find_ndk() {
    for base in \
        "${ANDROID_NDK_HOME:-}" \
        "${ANDROID_NDK_ROOT:-}" \
        /root/android-ndk-r31-beta1 \
        /opt/android-ndk-r31-beta1 \
        /opt/android-ndk \
        "$native_root/ndk"; do
        [ -n "$base" ] && [ -d "$base/toolchains/llvm/prebuilt" ] || continue
        for prebuilt in "$base"/toolchains/llvm/prebuilt/*; do
            [ -d "$prebuilt/bin" ] || continue
            if [ -x "$prebuilt/bin/${NATIVE_TARGET}-clang" ]; then
                printf '%s\n' "$base"
                return 0
            fi
        done
    done
    return 1
}

find_prebuilt() {
    for base in "$@"; do
        [ -n "$base" ] && [ -d "$base/toolchains/llvm/prebuilt" ] || continue
        for candidate in "$base"/toolchains/llvm/prebuilt/*; do
            [ -d "$candidate/bin" ] || continue
            for api in $(seq "$NATIVE_API" -1 30); do
                if [ -x "$candidate/bin/${NATIVE_ARCH}-linux-android${api}-clang" ]; then
                    printf '%s\n' "$candidate"
                    return 0
                fi
            done
            if [ -x "$candidate/bin/${NATIVE_TARGET}-clang" ]; then
                printf '%s\n' "$candidate"
                return 0
            fi
        done
    done
    return 1
}
NDK_BASES=""
if [ -n "${ANDROID_NDK_HOME:-}" ]; then NDK_BASES="$NDK_BASES $ANDROID_NDK_HOME"; fi
if [ -n "${ANDROID_NDK_ROOT:-}" ]; then NDK_BASES="$NDK_BASES $ANDROID_NDK_ROOT"; fi
NDK_BASES="$NDK_BASES /root/android-ndk-r31-beta1 /opt/android-ndk-r31-beta1 /opt/android-ndk $native_root/ndk"
# shellcheck disable=SC2086
PREBUILT=$(find_prebuilt $NDK_BASES) || die "Android NDK with ${NATIVE_ARCH}-linux-android*-clang was not found (set ANDROID_NDK_HOME)"
CC=""
CXX=""
for api in $(seq "$NATIVE_API" -1 30); do
    if [ -x "$PREBUILT/bin/${NATIVE_ARCH}-linux-android${api}-clang" ]; then
        CC="$PREBUILT/bin/${NATIVE_ARCH}-linux-android${api}-clang"
        CXX="$PREBUILT/bin/${NATIVE_ARCH}-linux-android${api}-clang++"
        break
    fi
done
if [ -z "$CC" ] && [ -x "$PREBUILT/bin/${NATIVE_TARGET}-clang" ]; then
    CC="$PREBUILT/bin/${NATIVE_TARGET}-clang"
    CXX="$PREBUILT/bin/${NATIVE_TARGET}-clang++"
fi
[ -n "$CC" ] && [ -x "$CC" ] && [ -x "$CXX" ] || die "NDK prebuilt toolchain with ${NATIVE_ARCH}-linux-android*-clang was not found"
AR="$PREBUILT/bin/llvm-ar"
RANLIB="$PREBUILT/bin/llvm-ranlib"
STRIP="$PREBUILT/bin/llvm-strip"
for tool in "$CC" "$CXX" "$AR" "$RANLIB" "$STRIP"; do
    [ -x "$tool" ] || die "missing NDK tool: $tool"
done

mkdir -p "$bin_dir" "$cache_dir" "$src_dir" "$build_dir" "$prefix_dir"

# Build the vendored OpenQMG binary.
echo "native: building openqmg with $CC"
openqmg_src="$ROOT/third_party/openqmg"
openqmg_tmp="$bin_dir/openqmg.tmp.$$"
rm -f "$openqmg_tmp"
"$CC" -std=c99 -O2 -Wall -Wextra -Wpedantic -D_FILE_OFFSET_BITS=64 \
    -fPIE -pie -static \
    -Wl,-z,max-page-size=16384 \
    -o "$openqmg_tmp" \
    "$openqmg_src/src/openqmg.c" \
    "$openqmg_src/src/qmg_v11.c" \
    "$openqmg_src/src/qmg_v15.c"
"$STRIP" --strip-unneeded "$openqmg_tmp" 2>/dev/null || true
chmod 755 "$openqmg_tmp"
mv -f "$openqmg_tmp" "$bin_dir/openqmg"

# Fetch and verify pinned FFmpeg source, then build minimal static ffmpeg/ffprobe.
ffmpeg_tarball="$cache_dir/ffmpeg-$FFMPEG_VERSION.tar.xz"
if [ ! -f "$ffmpeg_tarball" ]; then
    tmp="$ffmpeg_tarball.tmp.$$"
    rm -f "$tmp"
    if command -v curl >/dev/null 2>&1; then
        curl -fL --retry 3 -o "$tmp" "$FFMPEG_URL" || die "failed to download $FFMPEG_URL"
    elif command -v wget >/dev/null 2>&1; then
        wget -O "$tmp" "$FFMPEG_URL" || die "failed to download $FFMPEG_URL"
    else
        die "curl or wget is required to fetch pinned FFmpeg source"
    fi
    mv -f "$tmp" "$ffmpeg_tarball"
fi
actual=$(sha256_file "$ffmpeg_tarball")
[ "$actual" = "$FFMPEG_SHA" ] || die "ffmpeg tarball checksum mismatch: expected $FFMPEG_SHA, got $actual"

ffmpeg_src="$src_dir/ffmpeg-$FFMPEG_VERSION"
if [ ! -x "$ffmpeg_src/configure" ]; then
    rm -rf "$ffmpeg_src"
    tar -xJf "$ffmpeg_tarball" -C "$src_dir" || die "failed to extract FFmpeg source"
fi
ffmpeg_build="$build_dir/ffmpeg-$FFMPEG_VERSION"
if [ ! -f "$ffmpeg_build/ffbuild/config.mak" ]; then
    rm -rf "$ffmpeg_build"
    mkdir -p "$ffmpeg_build"
    echo "native: configuring ffmpeg $FFMPEG_VERSION"
    (
        cd "$ffmpeg_build"
        "$ffmpeg_src/configure" \
            --prefix="$prefix_dir" \
            --target-os=android \
            --arch=aarch64 \
            --cpu=armv8-a \
            --enable-cross-compile \
            --cc="$CC" \
            --cxx="$CXX" \
            --ar="$AR" \
            --ranlib="$RANLIB" \
            --strip="$STRIP" \
            --sysroot="$PREBUILT/sysroot" \
            --enable-static \
            --disable-shared \
            --disable-ffplay \
            --disable-doc \
            --disable-debug \
            --disable-network \
            --disable-autodetect \
            --disable-everything \
            --enable-avcodec \
            --enable-avformat \
            --enable-avfilter \
            --enable-swscale \
            --enable-ffmpeg \
            --enable-ffprobe \
            --enable-zlib \
            --enable-protocol=file,pipe \
            --enable-demuxer=mov,matroska,avi,mpegts,mpegps,flv,gif,image2,image2pipe,image_jpeg_pipe,image_png_pipe,image_webp_pipe,image_gif_pipe,image_bmp_pipe,image_tiff_pipe,rawvideo,ogg \
            --enable-muxer=mp4,mov,image2,mjpeg,png,null,rawvideo \
            --enable-decoder=png,mjpeg,webp,gif,bmp,rawvideo,h264,hevc,av1,vp8,vp9,mpeg4,mpeg2video,mpeg1video,msmpeg4v3,theora,flv,tiff \
            --enable-encoder=mpeg4,mjpeg,png,rawvideo \
            --enable-parser=h264,hevc,mpeg4video,mpegvideo,vp8,vp9,av1 \
            --enable-filter=scale,crop,setsar,format \
            --enable-bsf=h264_mp4toannexb,hevc_mp4toannexb,extract_extradata \
            --extra-cflags="-fPIC -O2" \
            --extra-ldflags="-Wl,-z,max-page-size=16384" \
            --extra-libs="-lm -lz"
    ) || die "FFmpeg configure failed"
fi
echo "native: building ffmpeg/ffprobe"
make -C "$ffmpeg_build" -j"$(getconf _NPROCESSORS_ONLN 2>/dev/null || echo 2)" \
    ffmpeg ffprobe >/dev/null || die "FFmpeg build failed"
for tool in ffmpeg ffprobe; do
    tmp="$bin_dir/$tool.tmp.$$"
    cp "$ffmpeg_build/$tool" "$tmp"
    "$STRIP" --strip-unneeded "$tmp" 2>/dev/null || true
    chmod 755 "$tmp"
    mv -f "$tmp" "$bin_dir/$tool"
done

for tool in openqmg ffmpeg ffprobe; do
    [ -s "$bin_dir/$tool" ] || die "native binary missing after build: $tool"
    chmod 755 "$bin_dir/$tool"
done

# CLI integration tests only when the cross-built binaries can run on this host.
if [ -x "$bin_dir/openqmg" ] && "$bin_dir/openqmg" --help >/dev/null 2>&1 && \
   [ -x "$bin_dir/ffmpeg" ] && "$bin_dir/ffmpeg" -version >/dev/null 2>&1; then
    if [ -x "$ROOT/third_party/openqmg/tests/run-tests.sh" ]; then
        "$ROOT/third_party/openqmg/tests/run-tests.sh" "$bin_dir" || die "OpenQMG native tests failed"
    fi
fi

# Source-local C unit tests run with a host compiler when available (CI and
# native-capable hosts); they are never invoked by make test or make build.
HOST_CC=""
for candidate in "${HOST_CC:-}" clang gcc cc; do
    if [ -n "$candidate" ] && command -v "$candidate" >/dev/null 2>&1; then
        HOST_CC=$candidate
        break
    fi
done
if [ -n "$HOST_CC" ]; then
    test_dir="$native_root/tests"
    mkdir -p "$test_dir"
    "$HOST_CC" -std=c99 -O2 -Wall -Wextra -Wpedantic \
        -I "$openqmg_src/src" \
        -o "$test_dir/test_openqmg" \
        "$openqmg_src/tests/test_openqmg.c" \
        "$openqmg_src/src/qmg_v11.c" "$openqmg_src/src/qmg_v15.c" || die "OpenQMG unit test compile failed"
    "$test_dir/test_openqmg" || die "OpenQMG unit tests failed"
else
    echo "native: host C compiler unavailable; skipping OpenQMG C unit tests"
fi

echo "native: built $bin_dir/openqmg $bin_dir/ffmpeg $bin_dir/ffprobe"
