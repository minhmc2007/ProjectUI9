#!/bin/sh
# Stage the KernelSU module payload and produce a deterministic flashable zip.
set -eu

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
makefile="$ROOT/Makefile"
lock="$ROOT/toolchain.lock"
tc="$ROOT/build/toolchain"
stage="$ROOT/build/module"
dist="$ROOT/build/dist"

die() {
    echo "build: $*" >&2
    exit 1
}

lock_val() {
    awk -F= -v key="$1" '$1 == key { sub(/^[^=]*=/, ""); print; exit }' "$lock"
}

sha256_file() {
    sha256sum "$1" | awk '{print $1}'
}

[ -f "$makefile" ] || die "missing Makefile"
[ -f "$lock" ] || die "missing toolchain.lock"

MAJOR=$(sed -n 's/^PROJECT_VERSION_MAJOR[[:space:]]*:=[[:space:]]*\([0-9][0-9]*\).*/\1/p' "$makefile" | head -n 1)
MINOR=$(sed -n 's/^PROJECT_VERSION_MINOR[[:space:]]*:=[[:space:]]*\([0-9][0-9]*\).*/\1/p' "$makefile" | head -n 1)
[ -n "$MAJOR" ] || die "PROJECT_VERSION_MAJOR is missing or invalid in Makefile"
[ -n "$MINOR" ] || die "PROJECT_VERSION_MINOR is missing or invalid in Makefile"
[ "$MINOR" -le 999 ] || die "PROJECT_VERSION_MINOR must be 0..999 in Makefile"
VERSION="$MAJOR.$MINOR"
VERSION_CODE=$((MAJOR * 1000000 + MINOR * 1000))
[ "$VERSION_CODE" -le 2147483647 ] || die "derived versionCode $VERSION_CODE exceeds 32-bit integer range"
# Keep PROJECT_VERSION single-sourced from the root Makefile.
if [ -n "${PROJECT_VERSION:-}" ] && [ "$PROJECT_VERSION" != "$VERSION" ]; then
    die "PROJECT_VERSION environment ($PROJECT_VERSION) differs from Makefile ($VERSION)"
fi

JRE_SHA=$(lock_val jre_sha256)
APKTOOL_SHA=$(lock_val apktool_sha256)
SIGNER_SHA=$(lock_val signer_sha256)
AAPT2_BIN_SHA=$(lock_val aapt2_bin_sha256)
AAPT2LIBS_SHA=$(lock_val aapt2libs_sha256)
CONTRACT=$(lock_val contract)
for v in JRE_SHA APKTOOL_SHA SIGNER_SHA AAPT2_BIN_SHA AAPT2LIBS_SHA CONTRACT; do
    eval "value=\$$v"
    [ -n "$value" ] || die "toolchain.lock is missing $v"
done

[ -f "$tc/jre.tar.xz" ] || die "missing build/toolchain/jre.tar.xz (run make tools)"
[ -f "$tc/apktool.jar" ] || die "missing build/toolchain/apktool.jar (run make tools)"
[ -f "$tc/aapt2" ] || die "missing build/toolchain/aapt2 (run make tools)"
[ -f "$tc/aapt2libs.tar.gz" ] || die "missing build/toolchain/aapt2libs.tar.gz (run make tools)"
[ -f "$tc/signer.jar" ] || die "missing build/toolchain/signer.jar (run make tools)"
[ -f "$tc/smali.jar" ] || die "missing build/toolchain/smali.jar (run make tools)"
[ -f "$tc/baksmali.jar" ] || die "missing build/toolchain/baksmali.jar (run make tools)"
[ -f "$tc/helper.jar" ] || die "missing build/toolchain/helper.jar (run make tools)"
[ -f "$tc/jre_untag.so" ] || die "missing build/toolchain/jre_untag.so (run make tools)"
[ -f "$ROOT/keys/testkey.jks" ] || die "missing keys/testkey.jks"
[ -f "$ROOT/keys/testkey.der" ] || die "missing keys/testkey.der"
for native_bin in openqmg ffmpeg ffprobe; do
    if [ ! -f "$ROOT/build/native/bin/$native_bin" ] || [ ! -s "$ROOT/build/native/bin/$native_bin" ]; then
        die "missing build/native/bin/$native_bin (run make native)"
    fi
    [ -x "$ROOT/build/native/bin/$native_bin" ] || die "build/native/bin/$native_bin is not executable"
done

actual=$(sha256_file "$tc/jre.tar.xz")
[ "$actual" = "$JRE_SHA" ] || die "jre.tar.xz checksum mismatch: expected $JRE_SHA, got $actual"
actual=$(sha256_file "$tc/apktool.jar")
[ "$actual" = "$APKTOOL_SHA" ] || die "apktool.jar checksum mismatch: expected $APKTOOL_SHA, got $actual"
actual=$(sha256_file "$tc/signer.jar")
[ "$actual" = "$SIGNER_SHA" ] || die "signer.jar checksum mismatch: expected $SIGNER_SHA, got $actual"
actual=$(sha256_file "$tc/aapt2")
[ "$actual" = "$AAPT2_BIN_SHA" ] || die "aapt2 checksum mismatch: expected $AAPT2_BIN_SHA, got $actual"
actual=$(sha256_file "$tc/aapt2libs.tar.gz")
[ "$actual" = "$AAPT2LIBS_SHA" ] || die "aapt2libs.tar.gz checksum mismatch: expected $AAPT2LIBS_SHA, got $actual"

# Verify the framework signature patch embeds keys/testkey.der.
DER_HEX=$(od -An -tx1 -v "$ROOT/keys/testkey.der" | tr -d ' \n')
SIG_PATCH="$ROOT/module/patches/oneui9/framework-signature/0001-allow-custom-platform-signature.patch"
[ -f "$SIG_PATCH" ] || die "missing framework signature patch"
grep -q "$DER_HEX" "$SIG_PATCH" || die "framework signature patch does not embed keys/testkey.der"

rm -rf "$stage"
mkdir -p "$stage/lib" "$stage/patches" "$stage/tools" "$stage/runtime/bin" "$stage/runtime/lib"

# Skip module/module.prop.in and generate module.prop.
sed -e "s/@PROJECT_VERSION@/$VERSION/g" -e "s/@VERSION_CODE@/$VERSION_CODE/g" \
    "$ROOT/module/module.prop.in" > "$stage/module.prop"
grep -q '^author=Minhmc2077$' "$stage/module.prop" || die "module.prop author must be Minhmc2077"
grep -q "^version=$VERSION$" "$stage/module.prop" || die "module.prop version generation failed"
{
    printf 'ro.projectui.version=%s\n' "$VERSION"
    printf 'ro.surface_flinger.supports_background_blur=1\n'
    printf 'persist.sys.sf.disable_blurs=0\n'
} > "$stage/system.prop"

cp "$ROOT/module/customize.sh" "$stage/customize.sh"
cp "$ROOT/module/post-fs-data.sh" "$stage/post-fs-data.sh"
cp "$ROOT/module/service.sh" "$stage/service.sh"
cp "$ROOT/module/lib/"*.sh "$stage/lib/"
cp "$ROOT/module/runtime/lib/"*.sh "$stage/runtime/lib/"
cp -R "$ROOT/module/patches/." "$stage/patches/"
cp "$ROOT/build/native/bin/openqmg" "$stage/runtime/bin/openqmg"
cp "$ROOT/build/native/bin/ffmpeg" "$stage/runtime/bin/ffmpeg"
cp "$ROOT/build/native/bin/ffprobe" "$stage/runtime/bin/ffprobe"

cp "$tc/jre.tar.xz" "$stage/tools/jre.tar.xz"
cp "$tc/apktool.jar" "$stage/tools/apktool.jar"
cp "$tc/aapt2" "$stage/tools/aapt2"
cp "$tc/aapt2libs.tar.gz" "$stage/tools/aapt2libs.tar.gz"
cp "$tc/smali.jar" "$stage/tools/smali.jar"
cp "$tc/baksmali.jar" "$stage/tools/baksmali.jar"
cp "$tc/signer.jar" "$stage/tools/signer.jar"
cp "$tc/helper.jar" "$stage/tools/helper.jar"
cp "$tc/jre_untag.so" "$stage/tools/jre_untag.so"
cp "$ROOT/keys/testkey.jks" "$stage/tools/testkey.jks"
cp "$ROOT/keys/testkey.der" "$stage/tools/testkey.der"
cp "$ROOT/keys/testkey.x509.pem" "$stage/tools/testkey.x509.pem"
cp "$lock" "$stage/tools/toolchain.lock"

# Guard against accidentally staging vendor payloads or a prebuilt system tree.
[ ! -e "$stage/system" ] || die "staged module must not contain system/"
if find "$stage" -type f \( -name '*.apk' -o -name '*.odex' -o -name '*.vdex' -o -name '*.art' -o -name '*.dex' \) | grep -q .; then
    die "staged module contains disallowed vendor/binary payload"
fi
for jar in $(find "$stage" -type f -name '*.jar' -printf '%P\n' | LC_ALL=C sort); do
    case "$jar" in
        tools/apktool.jar|tools/smali.jar|tools/baksmali.jar|tools/signer.jar|tools/helper.jar) ;;
        *) die "staged module contains disallowed jar: $jar" ;;
    esac
done
if find "$stage" -type f -name '*.qmg' | grep -q .; then
    die "staged module contains generated qmg payload"
fi

# Existing liveblur file targets are legitimate manifest-declared binaries.
legacy_bin_rel=""
legacy_sources=$(awk '
    BEGIN { kind = ""; source = "" }
    /^\[/ {
        if (kind == "file" && source != "") print source
        kind = ""; source = ""
        next
    }
    /^kind=/ { sub(/^kind=/, ""); gsub(/\r$/, ""); kind = $0 }
    /^source=/ { sub(/^source=/, ""); gsub(/\r$/, ""); source = $0 }
    END { if (kind == "file" && source != "") print source }
' "$ROOT/module/patches/oneui9/manifest.conf")
for legacy_src in $legacy_sources; do
    case "$legacy_src" in
        liveblur/*) legacy_bin_rel="$legacy_bin_rel patches/oneui9/$legacy_src" ;;
        *) die "manifest file target source outside liveblur allowlist: $legacy_src" ;;
    esac
done

for runtime_name in $(find "$stage/runtime/bin" -mindepth 1 -maxdepth 1 -printf '%f\n' | LC_ALL=C sort); do
    case "$runtime_name" in
        openqmg|ffmpeg|ffprobe) ;;
        *) die "unexpected runtime/bin payload: $runtime_name" ;;
    esac
done

elf_scan="$ROOT/build/elf-scan.txt"
find "$stage" -type f -print | LC_ALL=C sort > "$elf_scan"
while IFS= read -r elf_file; do
    elf_magic=$(head -c 4 "$elf_file" 2>/dev/null | od -An -tx1 | tr -d ' \n')
    [ "$elf_magic" = "7f454c46" ] || continue
    elf_rel=${elf_file#"$stage/"}
    case "$elf_rel" in
        runtime/bin/openqmg|runtime/bin/ffmpeg|runtime/bin/ffprobe|tools/aapt2|tools/jre_untag.so)
            continue
            ;;
    esac
    elf_allowed=0
    for legacy_rel in $legacy_bin_rel; do
        if [ "$elf_rel" = "$legacy_rel" ]; then
            elf_allowed=1
            break
        fi
    done
    [ "$elf_allowed" = 1 ] || die "staged module contains unlisted ELF/binary payload: $elf_rel"
done < "$elf_scan"
rm -f "$elf_scan"

chmod 755 "$stage/customize.sh" "$stage/post-fs-data.sh" "$stage/service.sh" \
    "$stage/runtime/bin/"* "$stage/runtime/lib/"*.sh
find "$stage/lib" -type f -exec chmod 644 {} +
find "$stage/patches" -type f -exec chmod 644 {} +
find "$stage/tools" -type f -exec chmod 644 {} +
chmod 644 "$stage/module.prop" "$stage/system.prop"

# Normalize timestamps and zip metadata for reproducible output.
find "$stage" -exec touch -h -d '2009-01-01T00:00:00Z' {} +
mkdir -p "$dist"
ZIP="$dist/projectui-$VERSION.zip"
rm -f "$ZIP" "$ZIP.tmp"
(
    cd "$stage"
    find . -type f -printf '%P\n' | LC_ALL=C sort | zip -X -q -9 "$ZIP.tmp" -@
)
mv "$ZIP.tmp" "$ZIP"

size=$(wc -c < "$ZIP" | tr -d ' ')

# Verify final package contract.
listing=$(unzip -Z1 "$ZIP")
printf '%s\n' "$listing" | grep -qx 'module.prop' || die "zip missing module.prop"
printf '%s\n' "$listing" | grep -qx 'system.prop' || die "zip missing system.prop"
printf '%s\n' "$listing" | grep -qx 'customize.sh' || die "zip missing customize.sh"
printf '%s\n' "$listing" | grep -qx 'service.sh' || die "zip missing service.sh"
for req in runtime/bin/openqmg runtime/bin/ffmpeg runtime/bin/ffprobe \
    runtime/lib/bootanim-worker.sh lib/bootanim.sh service.sh post-fs-data.sh; do
    printf '%s\n' "$listing" | grep -qx "$req" || die "zip missing $req"
done
for zip_runtime in $(printf '%s\n' "$listing" | grep '^runtime/bin/' || true); do
    case "$zip_runtime" in
        runtime/bin/openqmg|runtime/bin/ffmpeg|runtime/bin/ffprobe) ;;
        *) die "zip contains unlisted runtime/bin payload: $zip_runtime" ;;
    esac
done
if printf '%s\n' "$listing" | grep -q '\.qmg$'; then
    die "zip contains generated qmg payload"
fi
if printf '%s\n' "$listing" | grep -q '^system/'; then
    die "zip must not contain system/"
fi
if printf '%s\n' "$listing" | grep -qE '\.(apk|odex|vdex|art|dex)$'; then
    die "zip contains disallowed vendor/binary payload"
fi
if unzip -p "$ZIP" system.prop | grep -qx "ro.projectui.version=$VERSION"; then
    :
else
    die "system.prop does not carry ro.projectui.version=$VERSION"
fi

echo "build: $ZIP"
echo "build: size=$size bytes sha256=$(sha256_file "$ZIP")"
