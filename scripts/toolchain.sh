#!/bin/sh
# Fetch pinned downloads, build the Java helper, and build smali/baksmali from source.
set -eu

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
LOCK="$ROOT/toolchain.lock"
OUT="$ROOT/build/toolchain"

lock_val() {
    awk -F= -v key="$1" '$1 == key { sub(/^[^=]*=/, ""); print; exit }' "$LOCK"
}

die() {
    echo "toolchain: $*" >&2
    exit 1
}

[ -f "$LOCK" ] || die "missing $LOCK"
mkdir -p "$OUT"

CONTRACT=$(lock_val contract)
JRE_URL=$(lock_val jre_url)
JRE_SHA=$(lock_val jre_sha256)
APKTOOL_URL=$(lock_val apktool_url)
APKTOOL_SHA=$(lock_val apktool_sha256)
SIGNER_URL=$(lock_val signer_url)
SIGNER_SHA=$(lock_val signer_sha256)
AAPT2_URL=$(lock_val aapt2_url)
AAPT2_SHA=$(lock_val aapt2_sha256)
AAPT2_BIN_SHA=$(lock_val aapt2_bin_sha256)
AAPT2LIBS_URL=$(lock_val aapt2libs_url)
AAPT2LIBS_SHA=$(lock_val aapt2libs_sha256)
SMALI_URL=$(lock_val smali_url)
SMALI_COMMIT=$(lock_val smali_commit)
SMALI_VERSION=$(lock_val smali_version)
PROGUARD_VERSION=$(lock_val smali_proguard_version)

for v in CONTRACT JRE_URL JRE_SHA APKTOOL_URL APKTOOL_SHA SIGNER_URL SIGNER_SHA AAPT2_URL AAPT2_SHA AAPT2_BIN_SHA AAPT2LIBS_URL AAPT2LIBS_SHA SMALI_URL SMALI_COMMIT SMALI_VERSION PROGUARD_VERSION; do
    eval "value=\$$v"
    [ -n "$value" ] || die "toolchain.lock is missing $v"
done

sha256_file() {
    sha256sum "$1" | awk '{print $1}'
}

fetch() {
    url=$1
    sha=$2
    dest=$3
    if [ -f "$dest" ] && [ "$(sha256_file "$dest")" = "$sha" ]; then
        echo "toolchain: cached $(basename "$dest")"
        return 0
    fi
    tmp="$dest.part"
    rm -f "$tmp"
    echo "toolchain: downloading $(basename "$dest")"
    curl -fL --retry 3 --connect-timeout 20 -o "$tmp" "$url" || {
        rm -f "$tmp"
        die "download failed: $url"
    }
    actual=$(sha256_file "$tmp")
    if [ "$actual" != "$sha" ]; then
        rm -f "$tmp"
        die "checksum mismatch for $url: expected $sha, got $actual"
    fi
    mv "$tmp" "$dest"
}

fetch "$JRE_URL" "$JRE_SHA" "$OUT/jre.tar.xz"
fetch "$APKTOOL_URL" "$APKTOOL_SHA" "$OUT/apktool.jar"
fetch "$SIGNER_URL" "$SIGNER_SHA" "$OUT/signer.jar"
fetch "$AAPT2_URL" "$AAPT2_SHA" "$OUT/aapt2.deb"
fetch "$AAPT2LIBS_URL" "$AAPT2LIBS_SHA" "$OUT/aapt2libs.tar.gz"

if [ ! -f "$OUT/aapt2" ] || [ "$(sha256_file "$OUT/aapt2")" != "$AAPT2_BIN_SHA" ]; then
    echo "toolchain: extracting aapt2 from Termux package"
    AAPT2_TMP=$(mktemp -d "$OUT/aapt2-extract.XXXXXX")
    if ! ar p "$OUT/aapt2.deb" data.tar.xz | tar -xJf - -C "$AAPT2_TMP" ./data/data/com.termux/files/usr/bin/aapt2; then
        rm -rf "$AAPT2_TMP"
        die "failed to extract aapt2 from $OUT/aapt2.deb"
    fi
    cp "$AAPT2_TMP/data/data/com.termux/files/usr/bin/aapt2" "$OUT/aapt2.tmp"
    rm -rf "$AAPT2_TMP"
    actual=$(sha256_file "$OUT/aapt2.tmp")
    if [ "$actual" != "$AAPT2_BIN_SHA" ]; then
        rm -f "$OUT/aapt2.tmp"
        die "aapt2 binary checksum mismatch: expected $AAPT2_BIN_SHA, got $actual"
    fi
    chmod 755 "$OUT/aapt2.tmp"
    mv "$OUT/aapt2.tmp" "$OUT/aapt2"
fi

# Small Java helper used on device and by validation for ZIP/DEX manipulation.
HELPER_CLASSES="$OUT/helper-classes"
HELPER_JAR="$OUT/helper.jar"
rm -rf "$HELPER_CLASSES"
mkdir -p "$HELPER_CLASSES"
javac --release 8 -Xlint:-options -cp "$OUT/apktool.jar" -d "$HELPER_CLASSES" \
    "$ROOT/helper/Repack.java" "$ROOT/helper/SplitDex.java" "$ROOT/helper/PublicizeFramework.java"
find "$HELPER_CLASSES" -type f -exec touch -d '2009-01-01T00:00:00Z' {} +
rm -f "$HELPER_JAR.tmp"
(
    cd "$HELPER_CLASSES"
    find . -type f -printf '%P\n' | LC_ALL=C sort | zip -X -q -9 "$HELPER_JAR.tmp" -@
)
mv "$HELPER_JAR.tmp" "$HELPER_JAR"

# Preload shim that disables bionic heap pointer tagging before HotSpot starts.
JRE_UNTAG_SO="$OUT/jre_untag.so"
compile_untag() {
    "$@" -nostdlib -fPIC -shared \
        -Wl,--build-id=none -Wl,-s -Wl,-soname,libprojectui-jre-untag.so \
        -o "$JRE_UNTAG_SO.tmp" "$ROOT/helper/jre_untag.c"
}
rm -f "$JRE_UNTAG_SO.tmp"
if command -v clang >/dev/null 2>&1; then
    if compile_untag clang --target=aarch64-linux-gnu 2>/dev/null; then
        :
    elif compile_untag clang --target=aarch64-linux-gnu -fuse-ld=lld 2>/dev/null; then
        :
    elif command -v aarch64-linux-gnu-gcc >/dev/null 2>&1 && \
         compile_untag aarch64-linux-gnu-gcc 2>/dev/null; then
        :
    else
        rm -f "$JRE_UNTAG_SO.tmp"
        die "clang cannot link aarch64 shared object; install lld or binutils-aarch64-linux-gnu"
    fi
elif command -v aarch64-linux-gnu-gcc >/dev/null 2>&1; then
    compile_untag aarch64-linux-gnu-gcc || {
        rm -f "$JRE_UNTAG_SO.tmp"
        die "failed to build helper/jre_untag.c with aarch64-linux-gnu-gcc"
    }
else
    die "need clang or aarch64-linux-gnu-gcc to build helper/jre_untag.c"
fi
mv "$JRE_UNTAG_SO.tmp" "$JRE_UNTAG_SO"

# smali and baksmali are compiled from the pinned google/smali submodule.
SMALI_SRC="$ROOT/third_party/smali"
EXTRACTED="$OUT/smali-src"
for sub in third_party/smali third_party/baksmali; do
    if [ ! -f "$ROOT/$sub/gradlew" ]; then
        die "missing $sub submodule; run: git submodule update --init --recursive"
    fi
    ACTUAL_COMMIT=$(git -C "$ROOT/$sub" rev-parse HEAD 2>/dev/null || true)
    if [ "$ACTUAL_COMMIT" != "$SMALI_COMMIT" ]; then
        die "$sub is at ${ACTUAL_COMMIT:-unknown}, expected $SMALI_COMMIT"
    fi
done

if [ ! -f "$OUT/smali.jar" ] || [ ! -f "$OUT/baksmali.jar" ] || [ "${FORCE_SMALI_BUILD:-0}" = "1" ]; then
    echo "toolchain: building smali/baksmali from submodule $SMALI_COMMIT"
    rm -rf "$EXTRACTED"
    mkdir -p "$EXTRACTED"
    tar -C "$SMALI_SRC" --exclude=.git -cf - . | tar -C "$EXTRACTED" -xf -
    sed -i "s/proguard-gradle:7\\.1\\.0/proguard-gradle:${PROGUARD_VERSION}/" "$EXTRACTED/build.gradle"
    if ! grep -q "proguard-gradle:${PROGUARD_VERSION}" "$EXTRACTED/build.gradle"; then
        die "unable to pin proguard-gradle ${PROGUARD_VERSION} in smali build"
    fi
    (
        cd "$EXTRACTED"
        ./gradlew --no-daemon :smali:proguard :baksmali:proguard
    )
    SMALI_JAR="$EXTRACTED/smali/build/libs/smali-${SMALI_VERSION}-small.jar"
    BAKSMALI_JAR="$EXTRACTED/baksmali/build/libs/baksmali-${SMALI_VERSION}-small.jar"
    [ -f "$SMALI_JAR" ] || die "smali build did not produce $SMALI_JAR"
    [ -f "$BAKSMALI_JAR" ] || die "baksmali build did not produce $BAKSMALI_JAR"
    cp "$SMALI_JAR" "$OUT/smali.jar"
    cp "$BAKSMALI_JAR" "$OUT/baksmali.jar"
else
    echo "toolchain: reusing built smali.jar and baksmali.jar"
fi

for f in jre.tar.xz apktool.jar signer.jar aapt2 aapt2libs.tar.gz helper.jar jre_untag.so smali.jar baksmali.jar; do
    [ -s "$OUT/$f" ] || die "missing toolchain output $OUT/$f"
done

echo "toolchain: ready ($CONTRACT)"
