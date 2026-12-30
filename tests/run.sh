#!/bin/sh
# Offline shell tests: manifest parsing, profile selection, device preflight,
# patch application, and repository data invariants.
set -u

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
TMP=$(mktemp -d "${TMPDIR:-/tmp}/projectui-tests-XXXXXX") || exit 1
trap 'rm -rf "$TMP"' 0
trap 'exit 130' INT TERM HUP

PASS=0
FAIL=0

ok() {
    PASS=$((PASS + 1))
    printf 'ok - %s\n' "$1"
}

bad() {
    FAIL=$((FAIL + 1))
    printf 'FAIL - %s\n' "$1" >&2
}

check() {
    check_name=$1
    shift
    if "$@"; then
        ok "$check_name"
    else
        bad "$check_name"
    fi
}

check_contains() {
    check_name=$1
    check_haystack=$2
    check_needle=$3
    case "$check_haystack" in
        *"$check_needle"*) ok "$check_name" ;;
        *) bad "$check_name (missing: $check_needle)" ;;
    esac
}

WORKSPACE="$TMP/workspace"
mkdir -p "$WORKSPACE/logs" "$WORKSPACE/plan"
INSTALL_TRACE=""

. "$ROOT/module/lib/common.sh"
. "$ROOT/module/lib/workspace.sh"
. "$ROOT/module/lib/device.sh"
. "$ROOT/module/lib/manifest.sh"
. "$ROOT/module/lib/apply.sh"
. "$ROOT/module/lib/stock.sh"
. "$ROOT/module/lib/log.sh"
. "$ROOT/module/lib/stage.sh"
. "$ROOT/module/lib/reuse.sh"
. "$ROOT/module/lib/target.sh"
. "$ROOT/module/lib/rebuild.sh"

LOCK="$ROOT/toolchain.lock"
CONTRACT=$(awk -F= '$1 == "contract" { sub(/^[^=]*=/, ""); print; exit }' "$LOCK")

set_error log-test "sample failure"
check "set_error records failure stage" [ "$FAILURE_STAGE" = "log-test" ]
check "set_error records failure reason" [ "$FAILURE_REASON" = "sample failure" ]

# Manifest parsing and selection.
out=$(manifest_get "$ROOT/tests/manifest/valid/patchset-a/manifest.conf" patchset id)
check "manifest_get reads patchset id" [ "$out" = "patchset-a" ]

out=$(manifest_values "$ROOT/tests/manifest/valid/patchset-a/manifest.conf" "target fixture-target" patch | tr '\n' ' ')
check "manifest_values preserves repeated patch order" [ "$out" = "patches/0001-fixture.patch patches/0002-fixture.patch " ]

out=$(manifest_sections "$ROOT/tests/manifest/valid/patchset-a/manifest.conf" profile)
check "manifest_sections lists profiles" [ "$out" = "fixture-profile" ]

out=$(manifest_sections "$ROOT/tests/manifest/valid/patchset-a/manifest.conf" target)
check_contains "manifest_sections lists targets" "$out" "fixture-target"

out=$(manifest_profile_matches "$ROOT/tests/manifest/valid/patchset-a/manifest.conf" \
    SM-TEST arm64 9 test/fixture/fp)
check "manifest_profile_matches selects matching profile" [ "$out" = "fixture-profile" ]

out=$(manifest_profile_matches "$ROOT/tests/manifest/valid/patchset-a/manifest.conf" \
    SM-TEST arm64 9 test/other/fp)
check "manifest_profile_matches rejects mismatched fingerprint" [ -z "$out" ]

out="$TMP/patchsets.out"
if manifest_select_patchsets "$ROOT/tests/manifest/valid" SM-TEST arm64 9 test/fixture/fp \
    "$CONTRACT" "$out"; then
    ok "manifest_select_patchsets accepts matching patch set"
else
    bad "manifest_select_patchsets accepts matching patch set: $LAST_ERROR_REASON"
fi
out_text=$(cat "$out" 2>/dev/null || true)
check_contains "selected patch set id recorded" "$out_text" "patchset-a|1|fixture-profile|"
if printf '%s' "$out_text" | grep -q 'patchset-b'; then
    bad "non-matching patch set excluded"
else
    ok "non-matching patch set excluded"
fi
out_targets=$(cat "$out.targets" 2>/dev/null || true)
check_contains "selected target enumerated" "$out_targets" "|fixture-target|/system/etc/fixture.xml|patchset-a"
check_contains "file target enumerated" "$out_targets" "|fixture-file|/system/bin/fixture|patchset-a"
if printf '%s' "$out_targets" | grep -q 'other-target'; then
    bad "target from unselected patch set excluded"
else
    ok "target from unselected patch set excluded"
fi

if manifest_select_patchsets "$ROOT/tests/manifest/conflict" SM-TEST arm64 9 test/fixture/fp \
    "$CONTRACT" "$TMP/conflict.out" >/dev/null 2>&1; then
    bad "duplicate target path across patch sets rejected"
else
    ok "duplicate target path across patch sets rejected"
fi
check_contains "conflict report names duplicate path" "$LAST_ERROR_REASON" "fixture.xml"
check_contains "conflict detail file populated" "$(cat "$TMP/conflict.out.conflict" 2>/dev/null || true)" "declared more than once"

if manifest_select_patchsets "$ROOT/tests/manifest/valid" SM-NOPE arm64 9 fp \
    "$CONTRACT" "$TMP/unsupported.out" >/dev/null 2>&1; then
    bad "unsupported profile rejected"
else
    ok "unsupported profile rejected"
fi
check_contains "unsupported profile reason" "$LAST_ERROR_REASON" "unsupported firmware"

# Manifest linting.
if "$ROOT/scripts/lint-manifest.sh" \
    "$ROOT/tests/manifest/valid/patchset-a/manifest.conf" \
    "$ROOT/tests/manifest/valid/patchset-b/manifest.conf" >/dev/null 2>&1; then
    ok "lint-manifest accepts valid fixtures"
else
    bad "lint-manifest accepts valid fixtures"
fi
if "$ROOT/scripts/lint-manifest.sh" \
    "$ROOT/tests/manifest/valid/patchset-a/manifest.conf" \
    "$ROOT/tests/manifest/invalid/patchset-bad/manifest.conf" >/dev/null 2>&1; then
    bad "lint-manifest rejects missing patch reference"
else
    ok "lint-manifest rejects missing patch reference"
fi

# Device preflight with fake props.
FAKE_MM="$TMP/metamodule"
mkdir -p "$FAKE_MM"
printf 'id=meta-test\n' > "$FAKE_MM/module.prop"
export PATH="$ROOT/tests/device/bin:$PATH"
export PROJECTUI_METAMODULE_PATH="$FAKE_MM"
export KSU=true
export ARCH=arm64

export FAKE_PROPS_FILE="$ROOT/tests/device/sm-a556e.prop"
if device_detect; then
    ok "device_detect accepts Samsung arm64 One UI"
else
    bad "device_detect accepts Samsung arm64 One UI: $LAST_ERROR_REASON"
fi
check "device model detected" [ "$DEVICE_MODEL" = "SM-A556E" ]
check "One UI normalized from 90000 to 9" [ "$DEVICE_ONEUI" = "9" ]
check "architecture detected as arm64" [ "$DEVICE_ARCH" = "arm64" ]
check_contains "metamodule path recorded" "$METAMODULE_PATH" "$FAKE_MM"

export FAKE_PROPS_FILE="$ROOT/tests/device/non-samsung.prop"
if device_detect; then
    bad "device_detect rejects non-Samsung"
else
    ok "device_detect rejects non-Samsung"
fi
check_contains "non-Samsung reason" "$LAST_ERROR_REASON" "not Samsung"

export FAKE_PROPS_FILE="$ROOT/tests/device/arm32.prop"
if device_detect; then
    bad "device_detect rejects non-arm64"
else
    ok "device_detect rejects non-arm64"
fi
check_contains "arm32 reason" "$LAST_ERROR_REASON" "arm64 is required"

export FAKE_PROPS_FILE="$ROOT/tests/device/sm-a556e.prop"
PROJECTUI_METAMODULE_PATH="$TMP/no-metamodule"
if device_detect; then
    bad "device_detect rejects missing metamodule"
else
    ok "device_detect rejects missing metamodule"
fi
check_contains "missing metamodule reason" "$LAST_ERROR_REASON" "no active KernelSU metamodule"
PROJECTUI_METAMODULE_PATH="$FAKE_MM"

check "normalize_oneui maps 90000 to 9" [ "$(normalize_oneui 90000)" = "9" ]
check "normalize_oneui maps 10000 to 1" [ "$(normalize_oneui 10000)" = "1" ]
if normalize_oneui "" >/dev/null 2>&1; then
    bad "normalize_oneui rejects empty"
else
    ok "normalize_oneui rejects empty"
fi

# Patch application order and conflict detection.
PATCH_TARGET="$TMP/patched"
mkdir -p "$PATCH_TARGET"
printf 'old\n' > "$PATCH_TARGET/fixture.xml"
: > "$TMP/touched"
if apply_patch_file apply-1 "$PATCH_TARGET" \
    "$ROOT/tests/manifest/valid/patchset-a/patches/0001-fixture.patch" "$TMP/touched"; then
    ok "first patch applies"
else
    bad "first patch applies: $LAST_ERROR_REASON"
fi
if apply_patch_file apply-2 "$PATCH_TARGET" \
    "$ROOT/tests/manifest/valid/patchset-a/patches/0002-fixture.patch" "$TMP/touched"; then
    ok "second ordered patch applies"
else
    bad "second ordered patch applies: $LAST_ERROR_REASON"
fi
check "patches produced expected content" [ "$(cat "$PATCH_TARGET/fixture.xml")" = "newer" ]
check "patch touched paths recorded" [ "$(cat "$TMP/touched")" = "fixture.xml
fixture.xml" ]

if apply_patch_file apply-3 "$PATCH_TARGET" \
    "$ROOT/tests/manifest/valid/patchset-a/patches/0001-fixture.patch" "$TMP/touched" >/dev/null 2>&1; then
    bad "conflicting patch rejected"
else
    ok "conflicting patch rejected"
fi
if [ -n "$LAST_CONFLICT_LOCATION" ]; then
    ok "conflict location recorded"
else
    bad "conflict location recorded"
fi

# Patch header traversal guard.
printf -- '--- a/../escape.xml\n+++ b/../escape.xml\n@@ -1 +1 @@\n-old\n+new\n' > "$TMP/evil.patch"
if apply_patch_file apply-evil "$PATCH_TARGET" "$TMP/evil.patch" "$TMP/touched" >/dev/null 2>&1; then
    bad "unsafe patch header rejected"
else
    ok "unsafe patch header rejected"
fi
check_contains "unsafe header reason" "$LAST_ERROR_REASON" "unsafe patch header"

# New-file patch creation creates parent directories before dry-run.
printf -- '--- /dev/null\n+++ b/res/layout/new_card.xml\n@@ -0,0 +1,2 @@\n+<LinearLayout />\n+<!-- card -->\n' > "$TMP/new-file.patch"
NEW_TARGET="$TMP/new-target"
mkdir -p "$NEW_TARGET"
: > "$TMP/new-touched"
if apply_patch_file apply-new "$NEW_TARGET" "$TMP/new-file.patch" "$TMP/new-touched" res; then
    ok "new-file patch creates parent directories and file"
else
    bad "new-file patch creates parent directories and file: $LAST_ERROR_REASON"
fi
check "new-file patch content written" [ "$(cat "$NEW_TARGET/res/layout/new_card.xml" 2>/dev/null)" = "<LinearLayout />
<!-- card -->" ]
check "new-file patch touched path recorded" [ "$(cat "$TMP/new-touched")" = "res/layout/new_card.xml" ]

# Stock partition resolution stays inside read-only block mounts.
STOCK_FIX="$TMP/stock"
mkdir -p "$STOCK_FIX/root/system/system_ext/priv-app/Test" \
    "$STOCK_FIX/root/system/framework" "$STOCK_FIX/product/priv-app/Test" \
    "$STOCK_FIX/vendor/etc" "$STOCK_FIX/odm/etc" "$STOCK_FIX/system_ext/priv-app/Test"
printf 'root\n' > "$STOCK_FIX/root/system/system_ext/priv-app/Test/Test.apk"
printf 'framework\n' > "$STOCK_FIX/root/system/framework/framework-res.apk"
printf 'product\n' > "$STOCK_FIX/product/priv-app/Test/Test.apk"
printf 'vendor\n' > "$STOCK_FIX/vendor/etc/test.xml"
printf 'odm\n' > "$STOCK_FIX/odm/etc/test.xml"
printf 'system_ext\n' > "$STOCK_FIX/system_ext/priv-app/Test/Test.apk"
ln -s /system/system_ext "$STOCK_FIX/root/system_ext"
ln -s /product "$STOCK_FIX/root/system/product"
ln -s /vendor "$STOCK_FIX/root/system/vendor"
STOCK_MOUNT_TABLE="$STOCK_FIX/mounts"
printf '%s|%s\n' "/" "$STOCK_FIX/root" \
    "/product" "$STOCK_FIX/product" \
    "/vendor" "$STOCK_FIX/vendor" \
    "/odm" "$STOCK_FIX/odm" > "$STOCK_MOUNT_TABLE"
STOCK_MOUNT_ACTIVE=1
check "stock_resolve follows /system_ext into stock root" \
    [ "$(stock_resolve /system_ext/priv-app/Test/Test.apk)" = "$STOCK_FIX/root/system/system_ext/priv-app/Test/Test.apk" ]
check "stock_resolve reads system partition mount" \
    [ "$(stock_resolve /system/framework/framework-res.apk)" = "$STOCK_FIX/root/system/framework/framework-res.apk" ]
check "stock_resolve follows /system/product to product mount" \
    [ "$(stock_resolve /system/product/priv-app/Test/Test.apk)" = "$STOCK_FIX/product/priv-app/Test/Test.apk" ]
check "stock_resolve reads product partition mount" \
    [ "$(stock_resolve /product/priv-app/Test/Test.apk)" = "$STOCK_FIX/product/priv-app/Test/Test.apk" ]
check "stock_resolve reads vendor partition mount" \
    [ "$(stock_resolve /vendor/etc/test.xml)" = "$STOCK_FIX/vendor/etc/test.xml" ]
check "stock_resolve reads odm partition mount" \
    [ "$(stock_resolve /odm/etc/test.xml)" = "$STOCK_FIX/odm/etc/test.xml" ]
printf '%s|%s\n' "/system_ext" "$STOCK_FIX/system_ext" >> "$STOCK_MOUNT_TABLE"
check "stock_resolve prefers dedicated system_ext partition mount" \
    [ "$(stock_resolve /system_ext/priv-app/Test/Test.apk)" = "$STOCK_FIX/system_ext/priv-app/Test/Test.apk" ]
if stock_resolve /system/missing.apk >/dev/null 2>&1; then
    bad "stock_resolve rejects missing stock files"
else
    ok "stock_resolve rejects missing stock files"
fi
STOCK_MOUNT_ACTIVE=0
check "stock_resolve uses live path without stock mounts" \
    [ "$(stock_resolve /system/framework/framework-res.apk)" = "/system/framework/framework-res.apk" ]

# APK patch scopes.
check "patch_scope_from_rel reads res scope" [ "$(patch_scope_from_rel settings-about/res/0001.patch)" = "res" ]
check "patch_scope_from_rel reads smali scope" [ "$(patch_scope_from_rel settings-about/smali/0001.patch)" = "smali" ]
if patch_scope_from_rel settings-about/other/0001.patch >/dev/null 2>&1; then
    bad "patch_scope_from_rel rejects other scope"
else
    ok "patch_scope_from_rel rejects other scope"
fi
printf -- '--- a/smali/foo.smali\n+++ b/smali/foo.smali\n@@ -1 +1 @@\n-old\n+new\n' > "$TMP/scope.patch"
if apply_patch_file apply-scope "$NEW_TARGET" "$TMP/scope.patch" "$TMP/new-touched" res >/dev/null 2>&1; then
    bad "APK patch scope mismatch rejected"
else
    ok "APK patch scope mismatch rejected"
fi
check_contains "APK scope mismatch location" "$LAST_CONFLICT_LOCATION" "outside res scope"

APK_FIXTURES="$TMP/apk-fixtures"
mkdir -p "$APK_FIXTURES/apk-valid/src/res" "$APK_FIXTURES/apk-valid/src/smali" \
    "$APK_FIXTURES/apk-bad-prefix/src/other" "$APK_FIXTURES/apk-bad-scope/src/res"
printf -- '--- a/res/layout/foo.xml\n+++ b/res/layout/foo.xml\n@@ -1 +1 @@\n-old\n+new\n' \
    > "$APK_FIXTURES/apk-valid/src/res/0001-fixture.patch"
printf -- '--- a/smali/foo.smali\n+++ b/smali/foo.smali\n@@ -1 +1 @@\n-old\n+new\n' \
    > "$APK_FIXTURES/apk-valid/src/smali/0001-fixture.patch"
printf -- '--- a/other/foo.txt\n+++ b/other/foo.txt\n@@ -1 +1 @@\n-old\n+new\n' \
    > "$APK_FIXTURES/apk-bad-prefix/src/other/0001-fixture.patch"
printf -- '--- a/smali/foo.smali\n+++ b/smali/foo.smali\n@@ -1 +1 @@\n-old\n+new\n' \
    > "$APK_FIXTURES/apk-bad-scope/src/res/0001-fixture.patch"
cat > "$APK_FIXTURES/apk-valid/manifest.conf" <<'EOF'
[patchset]
id=apk-valid
version=1
description=APK scope valid fixture
toolchain=oneui9-2026-12

[profile fixture-profile]
model=SM-TEST
arch=arm64
oneui=9
fingerprint=test/fixture/fp

[target apk-target]
kind=apk
path=/system/priv-app/Fixture/Fixture.apk
sha256.fixture-profile=0000000000000000000000000000000000000000000000000000000000000000
patched-sha256.fixture-profile=5555555555555555555555555555555555555555555555555555555555555555
patch=src/res/0001-fixture.patch
patch=src/smali/0001-fixture.patch
EOF
cat > "$APK_FIXTURES/apk-bad-prefix/manifest.conf" <<'EOF'
[patchset]
id=apk-bad-prefix
version=1
description=APK scope bad prefix fixture
toolchain=oneui9-2026-12

[profile fixture-profile]
model=SM-TEST
arch=arm64
oneui=9
fingerprint=test/fixture/fp

[target apk-target]
kind=apk
path=/system/priv-app/Fixture/Fixture.apk
sha256.fixture-profile=0000000000000000000000000000000000000000000000000000000000000000
patched-sha256.fixture-profile=5555555555555555555555555555555555555555555555555555555555555555
patch=src/other/0001-fixture.patch
EOF
cat > "$APK_FIXTURES/apk-bad-scope/manifest.conf" <<'EOF'
[patchset]
id=apk-bad-scope
version=1
description=APK scope header mismatch fixture
toolchain=oneui9-2026-12

[profile fixture-profile]
model=SM-TEST
arch=arm64
oneui=9
fingerprint=test/fixture/fp

[target apk-target]
kind=apk
path=/system/priv-app/Fixture/Fixture.apk
sha256.fixture-profile=0000000000000000000000000000000000000000000000000000000000000000
patched-sha256.fixture-profile=5555555555555555555555555555555555555555555555555555555555555555
patch=src/res/0001-fixture.patch
EOF
if "$ROOT/scripts/lint-manifest.sh" "$APK_FIXTURES/apk-valid/manifest.conf" >/dev/null 2>&1; then
    ok "lint-manifest accepts scoped APK patches"
else
    bad "lint-manifest accepts scoped APK patches"
fi
if "$ROOT/scripts/lint-manifest.sh" "$APK_FIXTURES/apk-bad-prefix/manifest.conf" >/dev/null 2>&1; then
    bad "lint-manifest rejects APK patch outside res/smali prefix"
else
    ok "lint-manifest rejects APK patch outside res/smali prefix"
fi
if "$ROOT/scripts/lint-manifest.sh" "$APK_FIXTURES/apk-bad-scope/manifest.conf" >/dev/null 2>&1; then
    bad "lint-manifest rejects APK patch header outside scope"
else
    ok "lint-manifest rejects APK patch header outside scope"
fi
if manifest_runtime_check "$APK_FIXTURES/apk-bad-prefix/manifest.conf" \
    "$APK_FIXTURES/apk-bad-prefix" "$CONTRACT" >/dev/null 2>&1; then
    bad "manifest_runtime_check rejects APK patch outside res/smali prefix"
else
    ok "manifest_runtime_check rejects APK patch outside res/smali prefix"
fi


# Expected patched fingerprint metadata validation.
FP_CASES="$TMP/fp-manifest-cases"
mkdir -p "$FP_CASES"
fp_case_make() {
    fcm_name=$1
    rm -rf "$FP_CASES/$fcm_name"
    mkdir -p "$FP_CASES/$fcm_name"
    cp -R "$ROOT/tests/manifest/valid/patchset-a" "$FP_CASES/$fcm_name/patchset-a"
    FP_M="$FP_CASES/$fcm_name/patchset-a/manifest.conf"
    FP_D="$FP_CASES/$fcm_name/patchset-a"
}
fp_case_reject() {
    fcr_name=$1
    if "$ROOT/scripts/lint-manifest.sh" "$FP_M" >/dev/null 2>&1; then
        bad "lint rejects $fcr_name"
    else
        ok "lint rejects $fcr_name"
    fi
    if manifest_runtime_check "$FP_M" "$FP_D" "$CONTRACT" >/dev/null 2>&1; then
        bad "runtime rejects $fcr_name"
    else
        ok "runtime rejects $fcr_name"
    fi
}

fp_case_make valid
if "$ROOT/scripts/lint-manifest.sh" "$FP_M" >/dev/null 2>&1 && \
   manifest_runtime_check "$FP_M" "$FP_D" "$CONTRACT" >/dev/null 2>&1; then
    ok "valid fixture with patched fingerprints passes lint and runtime"
else
    bad "valid fixture with patched fingerprints passes lint and runtime"
fi

fp_case_make missing
awk '!/^patched-sha256\.fixture-profile=/' "$FP_M" > "$FP_M.tmp" && mv "$FP_M.tmp" "$FP_M"
fp_case_reject "missing patched-sha256 key"

fp_case_make short
awk '/^patched-sha256\.fixture-profile=/ { print "patched-sha256.fixture-profile=deadbeef"; next } { print }' \
    "$FP_M" > "$FP_M.tmp" && mv "$FP_M.tmp" "$FP_M"
fp_case_reject "malformed short patched-sha256 value"

fp_case_make uppercase
awk '/^patched-sha256\.fixture-profile=/ { print "patched-sha256.fixture-profile=AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA"; next } { print }' \
    "$FP_M" > "$FP_M.tmp" && mv "$FP_M.tmp" "$FP_M"
fp_case_reject "uppercase patched-sha256 value"

fp_case_make duplicate
printf 'patched-sha256.fixture-profile=5555555555555555555555555555555555555555555555555555555555555555\n' >> "$FP_M"
fp_case_reject "duplicate patched-sha256 key"

fp_case_make unknown-profile
printf 'patched-sha256.ghost-profile=5555555555555555555555555555555555555555555555555555555555555555\n' >> "$FP_M"
fp_case_reject "unknown profile patched-sha256 key"

fp_case_make xml-key
awk '
/^\[target fixture-file\]/ { in_file = 1 }
/^\[target fixture-target\]/ { in_xml = 1 }
in_xml && /^sha256\.fixture-profile=/ {
    print
    print "patched-sha256.fixture-profile=5555555555555555555555555555555555555555555555555555555555555555"
    next
}
{ print }
' "$FP_M" > "$FP_M.tmp" && mv "$FP_M.tmp" "$FP_M"
fp_case_reject "patched-sha256 key on xml target"

fp_case_make malformed-key
printf 'patched-sha256=5555555555555555555555555555555555555555555555555555555555555555\n' >> "$FP_M"
fp_case_reject "malformed patched-sha256 key"

# Fingerprint generator offline CLI and write behavior.
FP_STUB_BIN="$TMP/fp-stub-bin"
mkdir -p "$FP_STUB_BIN"
cat > "$FP_STUB_BIN/adb" <<'EOF'
#!/bin/sh
case "$*" in
    devices) printf 'List of devices attached\n127.0.0.1:1\tdevice\n' ;;
    *"get-state"*) printf 'device\n' ;;
    *"ro.product.manufacturer"*) printf 'Samsung\n' ;;
    *"ro.product.model"*) printf 'SM-A556E\n' ;;
    *"ro.build.fingerprint"*) printf 'samsung/a55xnsxx/a55x:17/fp:user/release-keys\n' ;;
    *"ro.build.version.oneui"*) printf '90000\n' ;;
    *"ro.product.cpu.abi"*) printf 'arm64-v8a\n' ;;
    *) exit 1 ;;
esac
EOF
cat > "$FP_STUB_BIN/uname" <<'EOF'
#!/bin/sh
if [ "$1" = "-m" ]; then echo x86_64; else echo Linux; fi
EOF
chmod 755 "$FP_STUB_BIN/adb" "$FP_STUB_BIN/uname"
if fp_err=$(cd "$ROOT" && ANDROID_SERIAL=127.0.0.1:1 PATH="$FP_STUB_BIN:$PATH" \
    "$ROOT/scripts/fingerprints.sh" 2>&1 >/dev/null); then
    bad "fingerprints refuses non-arm64 host"
else
    fp_rc=$?
    check "fingerprints non-arm64 host exit code" [ "$fp_rc" = 2 ]
    check_contains "fingerprints non-arm64 host reason" "$fp_err" "requires arm64"
fi

FP_LIB="$TMP/fp-lib"
mkdir -p "$FP_LIB/scripts"
ln -s "$ROOT/module" "$FP_LIB/module"
ln -s "$ROOT/toolchain.lock" "$FP_LIB/toolchain.lock"
ln -s "$ROOT/scripts/lint-manifest.sh" "$FP_LIB/scripts/lint-manifest.sh"
sed '/^main "\$@"$/d' "$ROOT/scripts/fingerprints.sh" > "$FP_LIB/scripts/fingerprints.sh"

FP_CASE="$TMP/fp-case"
rm -rf "$FP_CASE"
mkdir -p "$FP_CASE"
cp -R "$ROOT/tests/manifest/valid/patchset-a" "$FP_CASE/patchset-a"
FP_MANIFEST="$FP_CASE/patchset-a/manifest.conf"
FP_NEW_HASH=7777777777777777777777777777777777777777777777777777777777777777
FP_WS="$TMP/fp-workspace"
rm -rf "$FP_WS"
mkdir -p "$FP_WS/logs" "$FP_WS/plan" "$FP_WS/targets" "$FP_WS/tools" "$FP_WS/framework"
# Unsupported device profile is refused before any pull/build.
FP_PROF_WS="$TMP/fp-profile-ws"
mkdir -p "$FP_PROF_WS/plan"
if fp_prof_err=$(
    KEEP=0
    . "$FP_LIB/scripts/fingerprints.sh"
    KEEP=0
    WORKSPACE="$FP_PROF_WS"
    TOOLCHAIN_CONTRACT=$(lock_val contract)
    DEVICE_MODEL=SM-WRONG
    DEVICE_ARCH=arm64
    DEVICE_ONEUI=9
    DEVICE_FINGERPRINT=test/wrong/fp
    select_profiles "$FP_MANIFEST" 2>&1 >/dev/null
); then
    bad "fingerprints refuses unsupported profile"
else
    fp_prof_rc=$?
    check "fingerprints unsupported profile exit code" [ "$fp_prof_rc" = 2 ]
    check_contains "fingerprints unsupported profile reason" "$fp_prof_err" "unsupported profile"
fi

printf '%s|%s\n' "$FP_MANIFEST" fixture-profile > "$FP_WS/selected"
printf '%s|%s|%s|%s\n' "$FP_MANIFEST" fixture-profile fixture-file "$FP_NEW_HASH" > "$FP_WS/results"
if (
    KEEP=1
    . "$FP_LIB/scripts/fingerprints.sh"
    KEEP=1
    WORKSPACE="$FP_WS"
    TMP_MANIFESTS=""
    report_results > "$FP_CASE/report.out"
    write_fingerprints
) >/dev/null 2>&1; then
    ok "fingerprints write_fingerprints updates manifest"
else
    bad "fingerprints write_fingerprints updates manifest"
fi
check_contains "fingerprint report line has target id" "$(cat "$FP_CASE/report.out" 2>/dev/null)" "fixture-file"
check_contains "fingerprint report line has profile" "$(cat "$FP_CASE/report.out" 2>/dev/null)" "fixture-profile"
check_contains "fingerprint report line has key/value" "$(cat "$FP_CASE/report.out" 2>/dev/null)" "patched-sha256.fixture-profile=$FP_NEW_HASH"
check_contains "fingerprint report line has manifest path" "$(cat "$FP_CASE/report.out" 2>/dev/null)" "$FP_MANIFEST"
if grep -q "^patched-sha256.fixture-profile=$FP_NEW_HASH$" "$FP_MANIFEST"; then
    ok "manifest patched fingerprint rewritten"
else
    bad "manifest patched fingerprint rewritten"
fi
if grep -q '^patched-sha256' "$FP_CASE/patchset-a/manifest.conf" && \
   grep -q '^#\|^\[patchset\]\|^\[target fixture-target\]' "$FP_MANIFEST" && \
   ! awk '/^\[target fixture-target\]/,/^\[target fixture-file\]/' "$FP_MANIFEST" | grep -q '^patched-sha256'; then
    ok "fingerprint rewrite preserves comments order and xml exclusion"
else
    bad "fingerprint rewrite preserves comments order and xml exclusion"
fi
if find "$FP_CASE/patchset-a" -name '*.tmp.*' -o -name '*.bak.*' | grep -q .; then
    bad "fingerprint rewrite leaves no temp files"
else
    ok "fingerprint rewrite leaves no temp files"
fi

# Atomic failure: invalid XML patched key makes lint fail after rewrite.
FP_BAD="$TMP/fp-bad"
rm -rf "$FP_BAD"
mkdir -p "$FP_BAD"
cp -R "$ROOT/tests/manifest/valid/patchset-a" "$FP_BAD/patchset-a"
FP_BAD_M="$FP_BAD/patchset-a/manifest.conf"
awk '
/^\[target fixture-target\]/ { in_xml = 1 }
/^\[target fixture-file\]/ { in_xml = 0 }
in_xml && /^sha256\.fixture-profile=/ {
    print
    print "patched-sha256.fixture-profile=6666666666666666666666666666666666666666666666666666666666666666"
    next
}
{ print }
' "$FP_BAD_M" > "$FP_BAD_M.tmp" && mv "$FP_BAD_M.tmp" "$FP_BAD_M"
cp -p "$FP_BAD_M" "$FP_BAD/orig"
FP_BAD_WS="$TMP/fp-bad-ws"
rm -rf "$FP_BAD_WS"
mkdir -p "$FP_BAD_WS/logs" "$FP_BAD_WS/plan" "$FP_BAD_WS/targets" "$FP_BAD_WS/tools" "$FP_BAD_WS/framework"
printf '%s|%s\n' "$FP_BAD_M" fixture-profile > "$FP_BAD_WS/selected"
printf '%s|%s|%s|%s\n' "$FP_BAD_M" fixture-profile fixture-file "$FP_NEW_HASH" > "$FP_BAD_WS/results"
if (
    KEEP=1
    . "$FP_LIB/scripts/fingerprints.sh"
    KEEP=1
    WORKSPACE="$FP_BAD_WS"
    TMP_MANIFESTS=""
    write_fingerprints
) >/dev/null 2>&1; then
    bad "fingerprints write fails on invalid updated manifest"
else
    ok "fingerprints write fails on invalid updated manifest"
fi
if cmp -s "$FP_BAD/orig" "$FP_BAD_M"; then
    ok "fingerprints write leaves manifest unchanged on failure"
else
    bad "fingerprints write leaves manifest unchanged on failure"
fi
if find "$FP_BAD/patchset-a" -name '*.tmp.*' -o -name '*.bak.*' | grep -q .; then
    bad "fingerprints failed write cleans temp files"
else
    ok "fingerprints failed write cleans temp files"
fi

# build_fingerprints skips XML targets and prints eligible targets only.
FP_SKIP_WS="$TMP/fp-skip-ws"
rm -rf "$FP_SKIP_WS"
mkdir -p "$FP_SKIP_WS/logs" "$FP_SKIP_WS/plan" "$FP_SKIP_WS/targets" "$FP_SKIP_WS/tools" "$FP_SKIP_WS/framework"
printf '%s|%s\n' "$FP_MANIFEST" fixture-profile > "$FP_SKIP_WS/selected"
: > "$FP_SKIP_WS/results"
if (
    . "$FP_LIB/scripts/fingerprints.sh"
    WORKSPACE="$FP_SKIP_WS"
    target_build_output() {
        mkdir -p "$(dirname -- "$7")"
        printf 'stub-%s-output\n' "$5" > "$7"
    }
    build_fingerprints
    report_results
) > "$TMP/fp-skip.out" 2>/dev/null; then
    ok "fingerprints build skips xml targets"
else
    bad "fingerprints build skips xml targets"
fi
check_contains "fingerprints output includes eligible file target" "$(cat "$TMP/fp-skip.out")" "fixture-file fixture-profile patched-sha256.fixture-profile="
if grep -q 'fixture-target' "$TMP/fp-skip.out"; then
    bad "fingerprints output excludes xml target"
else
    ok "fingerprints output excludes xml target"
fi

# Cleanup removes workspace and remote stock mounts when KEEP is unset.
FP_CLEAN_WS="$TMP/fp-cleanup-ws"
mkdir -p "$FP_CLEAN_WS/logs"
FP_REMOTE_TABLE="$TMP/fp-remote.table"
printf '/|/data/local/tmp/projectui-fp/m1\n' > "$FP_REMOTE_TABLE"
: > "$TMP/fp-adb-cleanup.log"
if (
    KEEP=0
    . "$FP_LIB/scripts/fingerprints.sh"
    KEEP=0
    WORKSPACE="$FP_CLEAN_WS"
    REMOTE_PARENT="/data/local/tmp/projectui-fp"
    REMOTE_TABLE="$FP_REMOTE_TABLE"
    ACTIVE_REMOTE=1
    adb_su() { printf '%s\n' "$*" >> "$TMP/fp-adb-cleanup.log"; }
    cleanup
) >/dev/null 2>&1; then
    ok "fingerprints cleanup runs"
else
    bad "fingerprints cleanup runs"
fi
if [ ! -d "$FP_CLEAN_WS" ]; then
    ok "fingerprints cleanup removes workspace"
else
    bad "fingerprints cleanup removes workspace"
fi
check_contains "fingerprints cleanup unmounts remote stock view" "$(cat "$TMP/fp-adb-cleanup.log")" "umount /data/local/tmp/projectui-fp/m1"
check_contains "fingerprints cleanup removes remote parent" "$(cat "$TMP/fp-adb-cleanup.log")" "rmdir /data/local/tmp/projectui-fp"

# Target pipeline fixtures: live root and genuine-stock fixture view.
TARGET_FIX="$TMP/target-fixtures"
TEST_STOCK_ROOT="$TARGET_FIX/stock"
TEST_STOCK_TABLE="$TARGET_FIX/stock.table"
TEST_LIVE_ROOT="$TARGET_FIX/live"
TARGET_BASE_MANIFEST="$ROOT/tests/manifest/valid/patchset-a/manifest.conf"
mkdir -p "$TEST_STOCK_ROOT/system/bin" "$TEST_STOCK_ROOT/system/etc" "$TEST_LIVE_ROOT/system/bin"
printf 'stock-fixture-bytes\n' > "$TEST_STOCK_ROOT/system/bin/fixture"
printf 'stock-xml-bytes\n' > "$TEST_STOCK_ROOT/system/etc/fixture.xml"
printf '%s|%s\n' "/" "$TEST_STOCK_ROOT" > "$TEST_STOCK_TABLE"
TEST_STOCK_HASH=$(sha256_file "$TEST_STOCK_ROOT/system/bin/fixture")
TEST_XML_STOCK_HASH=$(sha256_file "$TEST_STOCK_ROOT/system/etc/fixture.xml")
TEST_SOURCE_CONTENT=$(cat "$ROOT/tests/manifest/valid/patchset-a/files/fixture.bin")

TEST_STOCK_INIT_COUNT=0
TEST_TOOLCHAIN_COUNT=0
TEST_FRAMEWORK_COUNT=0
TEST_DECODE_COUNT=0
TEST_REBUILD_COUNT=0
TEST_APPLY_COUNT=0
stock_mount_init() {
    TEST_STOCK_INIT_COUNT=$((TEST_STOCK_INIT_COUNT + 1))
    STOCK_MOUNT_ACTIVE=1
    STOCK_MOUNT_TABLE="$TEST_STOCK_TABLE"
    STOCK_MOUNT=""
    return 0
}
toolchain_init_install() {
    TEST_TOOLCHAIN_COUNT=$((TEST_TOOLCHAIN_COUNT + 1))
    return 0
}
decode_framework_install() {
    TEST_FRAMEWORK_COUNT=$((TEST_FRAMEWORK_COUNT + 1))
    mkdir -p "$1"
    return 0
}
decode_target() {
    TEST_DECODE_COUNT=$((TEST_DECODE_COUNT + 1))
    TEST_DECODE_STOCK=$3
    mkdir -p "$4"
    return 0
}
apply_patch_file() {
    TEST_APPLY_COUNT=$((TEST_APPLY_COUNT + 1))
    return 0
}
rebuild_target() {
    TEST_REBUILD_COUNT=$((TEST_REBUILD_COUNT + 1))
    printf 'rebuilt-from-stock\n' > "$6"
    return 0
}
mknod() {
    mkfifo "$1" 2>/dev/null || return 1
    chmod 000 "$1" 2>/dev/null || true
}

target_case_manifest() {
    tcm_name=$1
    tcm_stock_hash=$2
    tcm_patched_hash=$3
    tcm_dir="$TARGET_FIX/$tcm_name/patchset-a"
    rm -rf "$TARGET_FIX/$tcm_name"
    mkdir -p "$TARGET_FIX/$tcm_name"
    cp -R "$ROOT/tests/manifest/valid/patchset-a" "$tcm_dir"
    TCM_MANIFEST="$tcm_dir/manifest.conf"
    TCM_DIR="$tcm_dir"
    awk -v sh="$tcm_stock_hash" -v ph="$tcm_patched_hash" -v xh="$TEST_XML_STOCK_HASH" '
        /^\[target fixture-target\]/ { in_xml = 1; in_file = 0 }
        /^\[target fixture-file\]/ { in_xml = 0; in_file = 1 }
        in_xml && /^sha256\.fixture-profile=/ { print "sha256.fixture-profile=" xh; next }
        in_file && /^sha256\.fixture-profile=/ { print "sha256.fixture-profile=" sh; next }
        in_file && /^patched-sha256\.fixture-profile=/ { print "patched-sha256.fixture-profile=" ph; next }
        in_file && /^mode=/ { print; print "remove=/system/bin/fixture.odex"; next }
        { print }
    ' "$TARGET_BASE_MANIFEST" > "$TCM_MANIFEST.tmp"
    mv "$TCM_MANIFEST.tmp" "$TCM_MANIFEST"
}
target_reset() {
    WORKSPACE="$TMP/target-run-$1"
    rm -rf "$WORKSPACE"
    mkdir -p "$WORKSPACE/logs" "$WORKSPACE/plan" "$WORKSPACE/targets"
    INSTALL_TRACE="$WORKSPACE/trace"
    : > "$INSTALL_TRACE"
    STOCK_SETUP_READY=0
    TOOLCHAIN_SETUP_READY=0
    FRAMEWORK_SETUP_READY=0
    STOCK_MOUNT_ACTIVE=0
    STOCK_MOUNT_TABLE="$TEST_STOCK_TABLE"
    STOCK_MOUNT=""
    TEST_STOCK_INIT_COUNT=0
    TEST_TOOLCHAIN_COUNT=0
    TEST_FRAMEWORK_COUNT=0
    TEST_DECODE_COUNT=0
    TEST_REBUILD_COUNT=0
    TEST_APPLY_COUNT=0
    TEST_DECODE_STOCK=""
    REUSE_LIVE_ROOT=""
    REUSE_CANDIDATE_RESULT=""
}

# T010: reused eligible target skips all build/setup work and preserves staging.
printf 'live-reused-fixture\n' > "$TEST_LIVE_ROOT/system/bin/fixture"
TEST_LIVE_HASH=$(sha256_file "$TEST_LIVE_ROOT/system/bin/fixture")
target_case_manifest reuse "$TEST_STOCK_HASH" "$TEST_LIVE_HASH"
target_reset reuse
REUSE_LIVE_ROOT="$TEST_LIVE_ROOT"
if target_process fixture-file "$TCM_MANIFEST" fixture-profile "$TCM_DIR"; then
    ok "reused eligible target processes successfully"
else
    bad "reused eligible target processes successfully: $LAST_ERROR_REASON"
fi
check "reused live bytes copied as output" [ "$(cat "$WORKSPACE/targets/fixture-file/out/fixture")" = "live-reused-fixture" ]
check "reused target has no stock setup" [ "$TEST_STOCK_INIT_COUNT" = 0 ]
check "reused target has no toolchain setup" [ "$TEST_TOOLCHAIN_COUNT" = 0 ]
check "reused target has no framework setup" [ "$TEST_FRAMEWORK_COUNT" = 0 ]
check "reused target has no decode work" [ "$TEST_DECODE_COUNT" = 0 ]
check "reused target has no rebuild work" [ "$TEST_REBUILD_COUNT" = 0 ]
check "reused target label is up to date" [ "$(cat "$WORKSPACE/plan/stage/fixture-file.label" 2>/dev/null)" = "up-to-date" ]
check "reused target records expected fingerprint" [ "$(cat "$WORKSPACE/plan/stage/fixture-file.reused" 2>/dev/null)" = "$TEST_LIVE_HASH" ]
check "reused target records candidate match" [ "$(cat "$WORKSPACE/plan/stage/fixture-file.candidate" 2>/dev/null)" = "matched" ]
if stage_prepare "$WORKSPACE/staging" && stage_verify_reused "$WORKSPACE/staging"; then
    ok "reused staging prepares and verifies"
else
    bad "reused staging prepares and verifies: $LAST_ERROR_REASON"
fi
check "reused staged file content preserved" [ "$(cat "$WORKSPACE/staging/system/bin/fixture")" = "live-reused-fixture" ]
check "reused staged file preserves mode" [ "$(stat -c '%a' "$WORKSPACE/staging/system/bin/fixture")" = "755" ]
check "reused target stages removal whiteout" [ -e "$WORKSPACE/staging/system/bin/fixture.odex" ]
check "reused target whiteout mode is 000" [ "$(stat -c '%a' "$WORKSPACE/staging/system/bin/fixture.odex")" = "0" ]
TEST_MODULE="$TMP/target-module"
rm -rf "$TEST_MODULE"
mkdir -p "$TEST_MODULE"
if stage_commit "$WORKSPACE/staging" "$TEST_MODULE"; then
    ok "reused staged tree commits"
else
    bad "reused staged tree commits: $LAST_ERROR_REASON"
fi
check "reused committed file keeps content" [ "$(cat "$TEST_MODULE/system/bin/fixture")" = "live-reused-fixture" ]
check "reused committed file keeps mode" [ "$(stat -c '%a' "$TEST_MODULE/system/bin/fixture")" = "755" ]
check "reused committed tree keeps whiteout" [ -e "$TEST_MODULE/system/bin/fixture.odex" ]
TEST_LABELS=$(target_labels_emit 2>/dev/null)
check_contains "reused label emitted distinctly" "$TEST_LABELS" "- Up to date: fixture-file"
if printf '%s\n' "$TEST_LABELS" | grep -q -- '- Patched: fixture-file\|- Mounted: fixture-file'; then
    bad "reused label not emitted as patched or mounted"
else
    ok "reused label not emitted as patched or mounted"
fi

# T015: live candidate misses fall back to genuine stock without failing install.
target_case_manifest fallback "$TEST_STOCK_HASH" "4444444444444444444444444444444444444444444444444444444444444444"
for fb_case in missing symlink non-regular empty mismatch; do
    target_reset "fallback-$fb_case"
    LOVE="$TEST_LIVE_ROOT/system/bin/fixture"
    rm -rf "$LOVE"
    case "$fb_case" in
        missing) ;;
        symlink)
            printf 'symlink-target\n' > "$TARGET_FIX/symlink-target"
            ln -s /symlink-target "$LOVE"
            ;;
        non-regular) mkdir -p "$LOVE" ;;
        empty) : > "$LOVE" ;;
        mismatch) printf 'live-different-from-expected\n' > "$LOVE" ;;
    esac
    REUSE_LIVE_ROOT="$TEST_LIVE_ROOT"
    if target_process fixture-file "$TCM_MANIFEST" fixture-profile "$TCM_DIR"; then
        ok "fallback $fb_case processes successfully"
    else
        bad "fallback $fb_case processes successfully: $LAST_ERROR_REASON"
    fi
    check "fallback $fb_case copies patch set output" [ "$(cat "$WORKSPACE/targets/fixture-file/out/fixture")" = "$TEST_SOURCE_CONTENT" ]
    check "fallback $fb_case labels mounted" [ "$(cat "$WORKSPACE/plan/stage/fixture-file.label" 2>/dev/null)" = "mounted" ]
    if [ -e "$WORKSPACE/plan/stage/fixture-file.reused" ]; then
        bad "fallback $fb_case has no reused marker"
    else
        ok "fallback $fb_case has no reused marker"
    fi
    case "$(cat "$WORKSPACE/plan/stage/fixture-file.candidate" 2>/dev/null)" in
        miss:*) ok "fallback $fb_case logs candidate miss" ;;
        *) bad "fallback $fb_case logs candidate miss" ;;
    esac
    if [ ! -e "$WORKSPACE/targets/fixture-file/decoded" ] && \
       [ ! -e "$WORKSPACE/targets/fixture-file/stock" ]; then
        ok "fallback $fb_case prunes target build tree"
    else
        bad "fallback $fb_case leaves target build tree"
    fi
    check "fallback $fb_case initializes stock view once" [ "$TEST_STOCK_INIT_COUNT" = 1 ]
    check "fallback $fb_case skips toolchain" [ "$TEST_TOOLCHAIN_COUNT" = 0 ]
    check "fallback $fb_case skips framework" [ "$TEST_FRAMEWORK_COUNT" = 0 ]
done
if [ "$(id -u)" -ne 0 ]; then
    target_reset fallback-unreadable
    printf 'unreadable\n' > "$TEST_LIVE_ROOT/system/bin/fixture"
    chmod 000 "$TEST_LIVE_ROOT/system/bin/fixture"
    REUSE_LIVE_ROOT="$TEST_LIVE_ROOT"
    if target_process fixture-file "$TCM_MANIFEST" fixture-profile "$TCM_DIR"; then
        ok "fallback unreadable processes successfully"
    else
        bad "fallback unreadable processes successfully: $LAST_ERROR_REASON"
    fi
    check "fallback unreadable labels mounted" [ "$(cat "$WORKSPACE/plan/stage/fixture-file.label" 2>/dev/null)" = "mounted" ]
    chmod 644 "$TEST_LIVE_ROOT/system/bin/fixture"
    rm -f "$TEST_LIVE_ROOT/system/bin/fixture"
fi
rm -rf "$TEST_LIVE_ROOT/system/bin/fixture"

# Stock fingerprint mismatch aborts with failure log and stages nothing.
target_case_manifest stock-mismatch "0000000000000000000000000000000000000000000000000000000000000000" "4444444444444444444444444444444444444444444444444444444444444444"
target_reset stock-mismatch
REUSE_LIVE_ROOT="$TEST_LIVE_ROOT"
if target_process fixture-file "$TCM_MANIFEST" fixture-profile "$TCM_DIR" >/dev/null 2>&1; then
    bad "stock fingerprint mismatch aborts target"
else
    ok "stock fingerprint mismatch aborts target"
fi
check_contains "stock mismatch reason recorded" "$LAST_ERROR_REASON" "fingerprint mismatch"
if [ -e "$WORKSPACE/plan/stage/fixture-file.path" ] || [ -e "$WORKSPACE/plan/stage/fixture-file.label" ]; then
    bad "stock fingerprint mismatch stages nothing"
else
    ok "stock fingerprint mismatch stages nothing"
fi
LOG_FILE="$TMP/stock-mismatch.log"
write_install_log
check_contains "stock mismatch failure log records reason" "$(cat "$LOG_FILE" 2>/dev/null)" "fingerprint mismatch"
LOG_FILE=""

# Staged reused-copy mismatch is discarded and rebuilt from stock.
printf 'live-reused-fixture\n' > "$TEST_LIVE_ROOT/system/bin/fixture"
target_case_manifest staged-mismatch "$TEST_STOCK_HASH" "$TEST_LIVE_HASH"
target_reset staged-mismatch
REUSE_LIVE_ROOT="$TEST_LIVE_ROOT"
if target_process fixture-file "$TCM_MANIFEST" fixture-profile "$TCM_DIR" && \
   stage_prepare "$WORKSPACE/staging"; then
    ok "staged mismatch fixture starts from reused target"
else
    bad "staged mismatch fixture starts from reused target: $LAST_ERROR_REASON"
fi
printf 'tampered-staged-bytes\n' > "$WORKSPACE/staging/system/bin/fixture"
if stage_verify_reused "$WORKSPACE/staging"; then
    ok "staged mismatch repair rebuilds reused target"
else
    bad "staged mismatch repair rebuilds reused target: $LAST_ERROR_REASON"
fi
check "staged mismatch repair restores stock build output" [ "$(cat "$WORKSPACE/staging/system/bin/fixture")" = "$TEST_SOURCE_CONTENT" ]
check "staged mismatch repair clears reused marker" [ ! -e "$WORKSPACE/plan/stage/fixture-file.reused" ]
check "staged mismatch repair label becomes mounted" [ "$(cat "$WORKSPACE/plan/stage/fixture-file.label" 2>/dev/null)" = "mounted" ]
check "staged mismatch repair keeps mode" [ "$(stat -c '%a' "$WORKSPACE/staging/system/bin/fixture")" = "755" ]
check "staged mismatch repair keeps whiteout" [ -e "$WORKSPACE/staging/system/bin/fixture.odex" ]
TEST_LABELS=$(target_labels_emit 2>/dev/null)
check_contains "staged mismatch repair emits mounted label" "$TEST_LABELS" "- Mounted: fixture-file"
if printf '%s\n' "$TEST_LABELS" | grep -q 'Up to date: fixture-file'; then
    bad "staged mismatch repair removes up-to-date label"
else
    ok "staged mismatch repair removes up-to-date label"
fi
check "staged mismatch file fallback initializes stock view" [ "$TEST_STOCK_INIT_COUNT" = 1 ]
check "staged mismatch file fallback skips toolchain and framework" [ "$TEST_TOOLCHAIN_COUNT:$TEST_FRAMEWORK_COUNT" = "0:0" ]

# Staged mismatch with failing fallback aborts and leaves prior module untouched.
target_case_manifest staged-fail "0000000000000000000000000000000000000000000000000000000000000000" "$TEST_LIVE_HASH"
target_reset staged-fail
REUSE_LIVE_ROOT="$TEST_LIVE_ROOT"
if target_process fixture-file "$TCM_MANIFEST" fixture-profile "$TCM_DIR" && \
   stage_prepare "$WORKSPACE/staging"; then
    ok "staged fallback failure starts from reused target"
else
    bad "staged fallback failure starts from reused target: $LAST_ERROR_REASON"
fi
printf 'tampered-staged-bytes\n' > "$WORKSPACE/staging/system/bin/fixture"
TEST_MODULE="$TMP/target-module-prior"
rm -rf "$TEST_MODULE"
mkdir -p "$TEST_MODULE/system/bin"
printf 'prior-module-bytes\n' > "$TEST_MODULE/system/bin/fixture"
if stage_verify_reused "$WORKSPACE/staging" >/dev/null 2>&1; then
    bad "staged fallback failure aborts"
else
    ok "staged fallback failure aborts"
fi
check_contains "staged fallback failure reason" "$LAST_ERROR_REASON" "fingerprint mismatch"
check "staged fallback failure leaves prior module untouched" [ "$(cat "$TEST_MODULE/system/bin/fixture")" = "prior-module-bytes" ]
if [ -e "$WORKSPACE/plan/stage/fixture-file.reused" ]; then
    bad "staged fallback failure clears reused marker"
else
    ok "staged fallback failure clears reused marker"
fi

# T018: XML always runs the existing flow and never reuses.
rm -f "$TEST_LIVE_ROOT/system/bin/fixture"
target_case_manifest xml-flow "$TEST_STOCK_HASH" "4444444444444444444444444444444444444444444444444444444444444444"
target_reset xml-flow
if target_process fixture-target "$TCM_MANIFEST" fixture-profile "$TCM_DIR"; then
    ok "xml target processes through existing flow"
else
    bad "xml target processes through existing flow: $LAST_ERROR_REASON"
fi
check "xml target uses stock view" [ "$TEST_STOCK_INIT_COUNT" = 1 ]
check "xml target decodes from resolved stock path directly" \
    [ "$TEST_DECODE_STOCK" = "$TEST_STOCK_ROOT/system/etc/fixture.xml" ]
if [ ! -e "$WORKSPACE/targets/fixture-target/stock" ]; then
    ok "xml target avoids duplicating stock file"
else
    bad "xml target leaves duplicated stock file"
fi
check "xml target decodes and rebuilds" [ "$TEST_DECODE_COUNT:$TEST_REBUILD_COUNT" = "1:1" ]
check "xml target skips toolchain and framework" [ "$TEST_TOOLCHAIN_COUNT:$TEST_FRAMEWORK_COUNT" = "0:0" ]
check "xml target label is patched" [ "$(cat "$WORKSPACE/plan/stage/fixture-target.label" 2>/dev/null)" = "patched" ]
if [ -e "$WORKSPACE/plan/stage/fixture-target.reused" ]; then
    bad "xml target has no reused marker"
else
    ok "xml target has no reused marker"
fi
TEST_LABELS=$(target_labels_emit 2>/dev/null)
check_contains "xml target emits patched label" "$TEST_LABELS" "- Patched: fixture-target"

# Installer labels are distinct for all target outcomes.
target_reset labels
mkdir -p "$WORKSPACE/plan/stage"
printf 'one\n' > "$WORKSPACE/plan/stage/order"
for lid in label-up label-apk label-file; do printf 'x\n' > "$WORKSPACE/plan/stage/$lid.path"; done
printf 'up-to-date\n' > "$WORKSPACE/plan/stage/label-up.label"
printf 'patched\n' > "$WORKSPACE/plan/stage/label-apk.label"
printf 'mounted\n' > "$WORKSPACE/plan/stage/label-file.label"
printf 'label-up\nlabel-apk\nlabel-file\n' > "$WORKSPACE/plan/stage/order"
TEST_LABELS=$(target_labels_emit 2>/dev/null)
check_contains "labels emit up-to-date" "$TEST_LABELS" "- Up to date: label-up"
check_contains "labels emit patched" "$TEST_LABELS" "- Patched: label-apk"
check_contains "labels emit mounted" "$TEST_LABELS" "- Mounted: label-file"
REUSE_LIVE_ROOT=""


# Regression: runtime validation checks stock sha256 metadata.
fp_case_make missing-stock
awk '
/^\[target / { cur = $0 }
cur == "[target fixture-file]" && /^sha256\.fixture-profile=/ { next }
{ print }
' "$FP_M" > "$FP_M.tmp" && mv "$FP_M.tmp" "$FP_M"
fp_case_reject "missing stock sha256 key"

fp_case_make short-stock
awk '
/^\[target / { cur = $0 }
cur == "[target fixture-file]" && /^sha256\.fixture-profile=/ {
    print "sha256.fixture-profile=deadbeef"
    next
}
{ print }
' "$FP_M" > "$FP_M.tmp" && mv "$FP_M.tmp" "$FP_M"
fp_case_reject "malformed short stock sha256 value"

fp_case_make uppercase-stock
awk '
/^\[target / { cur = $0 }
cur == "[target fixture-file]" && /^sha256\.fixture-profile=/ {
    print "sha256.fixture-profile=222222222222222222222222222222222222222222222222222222222222222A"
    next
}
{ print }
' "$FP_M" > "$FP_M.tmp" && mv "$FP_M.tmp" "$FP_M"
fp_case_reject "uppercase stock sha256 value"

fp_case_make duplicate-stock
printf 'sha256.fixture-profile=2222222222222222222222222222222222222222222222222222222222222222\n' >> "$FP_M"
fp_case_reject "duplicate stock sha256 key"

fp_case_make unknown-stock-profile
printf 'sha256.ghost-profile=2222222222222222222222222222222222222222222222222222222222222222\n' >> "$FP_M"
fp_case_reject "unknown profile stock sha256 key"

fp_case_make malformed-stock-key
printf 'sha256=2222222222222222222222222222222222222222222222222222222222222222\n' >> "$FP_M"
fp_case_reject "malformed stock sha256 key"

# Regression: lint validates indented patch, source, and kind keys.
LINT_IND="$TMP/lint-indented"
rm -rf "$LINT_IND"
mkdir -p "$LINT_IND"
cp -R "$APK_FIXTURES/apk-bad-scope" "$LINT_IND/indented-kind"
awk '
/^id=/ { print "id=indented-kind"; next }
/^kind=apk$/ { print "  kind=apk"; next }
/^patch=/ { print "  patch=" substr($0, 7); next }
{ print }
' "$LINT_IND/indented-kind/manifest.conf" > "$LINT_IND/indented-kind/manifest.conf.tmp" && \
    mv "$LINT_IND/indented-kind/manifest.conf.tmp" "$LINT_IND/indented-kind/manifest.conf"
if "$ROOT/scripts/lint-manifest.sh" "$LINT_IND/indented-kind/manifest.conf" >/dev/null 2>&1; then
    bad "lint rejects indented APK kind bypassing scope check"
else
    ok "lint rejects indented APK kind bypassing scope check"
fi
cp -R "$APK_FIXTURES/apk-valid" "$LINT_IND/indented-patch"
awk '
/^id=/ { print "id=indented-patch"; next }
/^patch=src\/smali\/0001-fixture.patch$/ { print "  patch=src/smali/9999-missing.patch"; next }
{ print }
' "$LINT_IND/indented-patch/manifest.conf" > "$LINT_IND/indented-patch/manifest.conf.tmp" && \
    mv "$LINT_IND/indented-patch/manifest.conf.tmp" "$LINT_IND/indented-patch/manifest.conf"
if "$ROOT/scripts/lint-manifest.sh" "$LINT_IND/indented-patch/manifest.conf" >/dev/null 2>&1; then
    bad "lint rejects indented missing patch reference"
else
    ok "lint rejects indented missing patch reference"
fi
mkdir -p "$LINT_IND/indented-source"
cp -R "$ROOT/tests/manifest/valid/patchset-a" "$LINT_IND/indented-source/patchset-a"
awk '
/^source=files\/fixture.bin$/ { print "  source=files/missing.bin"; next }
{ print }
' "$LINT_IND/indented-source/patchset-a/manifest.conf" > "$LINT_IND/indented-source/patchset-a/manifest.conf.tmp" && \
    mv "$LINT_IND/indented-source/patchset-a/manifest.conf.tmp" "$LINT_IND/indented-source/patchset-a/manifest.conf"
if "$ROOT/scripts/lint-manifest.sh" "$LINT_IND/indented-source/patchset-a/manifest.conf" >/dev/null 2>&1; then
    bad "lint rejects indented missing source reference"
else
    ok "lint rejects indented missing source reference"
fi

# Regression: section headers with surrounding whitespace are handled consistently.
SECTION_SPACE="$TMP/section-space"
rm -rf "$SECTION_SPACE"
mkdir -p "$SECTION_SPACE"
cp -R "$ROOT/tests/manifest/valid/patchset-a" "$SECTION_SPACE/patchset-a"
SM_MANIFEST="$SECTION_SPACE/patchset-a/manifest.conf"
awk '
/^\[profile fixture-profile\]$/ { print "[profile fixture-profile] "; next }
/^\[target fixture-file\]$/ { print "  [target fixture-file]  "; next }
{ print }
' "$SM_MANIFEST" > "$SM_MANIFEST.tmp" && mv "$SM_MANIFEST.tmp" "$SM_MANIFEST"
if "$ROOT/scripts/lint-manifest.sh" "$SM_MANIFEST" >/dev/null 2>&1; then
    ok "lint accepts section headers with surrounding whitespace"
else
    bad "lint accepts section headers with surrounding whitespace"
fi
check_contains "manifest_sections enumerates spaced target header" \
    "$(manifest_sections "$SM_MANIFEST" target)" "fixture-file"
if manifest_runtime_check "$SM_MANIFEST" "$SECTION_SPACE/patchset-a" "$CONTRACT" >/dev/null 2>&1; then
    ok "runtime accepts section headers with surrounding whitespace"
else
    bad "runtime accepts section headers with surrounding whitespace: $LAST_ERROR_REASON"
fi
SM_NEW_HASH=8888888888888888888888888888888888888888888888888888888888888888
SECTION_WS="$TMP/section-space/ws"
mkdir -p "$SECTION_WS"
printf '%s|%s\n' "$SM_MANIFEST" fixture-profile > "$SECTION_WS/selected"
printf '%s|%s|%s|%s\n' "$SM_MANIFEST" fixture-profile fixture-file "$SM_NEW_HASH" > "$SECTION_WS/results"
if (
    KEEP=1
    . "$FP_LIB/scripts/fingerprints.sh"
    KEEP=1
    WORKSPACE="$SECTION_WS"
    TMP_MANIFESTS=""
    write_fingerprints
) >/dev/null 2>&1; then
    ok "fingerprint rewrite accepts spaced target header"
else
    bad "fingerprint rewrite accepts spaced target header"
fi
if grep -q "^patched-sha256.fixture-profile=$SM_NEW_HASH$" "$SM_MANIFEST" && \
   grep -q '^  \[target fixture-file\]  $' "$SM_MANIFEST"; then
    ok "fingerprint rewrite updates and preserves spaced header"
else
    bad "fingerprint rewrite updates and preserves spaced header"
fi

# Regression: manifest selection rejects overlapping target paths.
OVERLAP_DIR="$TMP/overlap-paths"
rm -rf "$OVERLAP_DIR"
mkdir -p "$OVERLAP_DIR"
cp -R "$ROOT/tests/manifest/valid/patchset-a" "$OVERLAP_DIR/patchset-a"
cat >> "$OVERLAP_DIR/patchset-a/manifest.conf" <<'EOF'

[target fixture-child]
kind=file
path=/system/bin/fixture/child
sha256.fixture-profile=2222222222222222222222222222222222222222222222222222222222222222
patched-sha256.fixture-profile=4444444444444444444444444444444444444444444444444444444444444444
source=files/fixture.bin
EOF
if "$ROOT/scripts/lint-manifest.sh" "$OVERLAP_DIR/patchset-a/manifest.conf" >/dev/null 2>&1; then
    bad "lint rejects overlapping target paths"
else
    ok "lint rejects overlapping target paths"
fi
if manifest_select_patchsets "$OVERLAP_DIR" SM-TEST arm64 9 test/fixture/fp \
    "$CONTRACT" "$TMP/overlap.out" >/dev/null 2>&1; then
    bad "manifest selection rejects overlapping target paths"
else
    ok "manifest selection rejects overlapping target paths"
fi
check_contains "overlap conflict reason" "$LAST_ERROR_REASON" "overlaps"

# Regression: fingerprint writes roll back all manifests on a failed replace.
FP_RB="$TMP/fp-rollback"
rm -rf "$FP_RB"
mkdir -p "$FP_RB/ws"
cp -R "$ROOT/tests/manifest/valid/patchset-a" "$FP_RB/patchset-a"
cp -R "$ROOT/tests/manifest/valid/patchset-a" "$FP_RB/patchset-b"
awk '/^id=/ { print "id=patchset-b"; next } { print }' \
    "$FP_RB/patchset-b/manifest.conf" > "$FP_RB/patchset-b/manifest.conf.tmp" && \
    mv "$FP_RB/patchset-b/manifest.conf.tmp" "$FP_RB/patchset-b/manifest.conf"
FP_RB_A="$FP_RB/patchset-a/manifest.conf"
FP_RB_B="$FP_RB/patchset-b/manifest.conf"
cp -p "$FP_RB_A" "$FP_RB/orig-a"
cp -p "$FP_RB_B" "$FP_RB/orig-b"
printf '%s|%s\n' "$FP_RB_A" fixture-profile "$FP_RB_B" fixture-profile > "$FP_RB/ws/selected"
printf '%s|%s|%s|%s\n' "$FP_RB_A" fixture-profile fixture-file 9999999999999999999999999999999999999999999999999999999999999999 > "$FP_RB/ws/results"
printf '%s|%s|%s|%s\n' "$FP_RB_B" fixture-profile fixture-file aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa >> "$FP_RB/ws/results"
if (
    KEEP=1
    . "$FP_LIB/scripts/fingerprints.sh"
    KEEP=1
    WORKSPACE="$FP_RB/ws"
    TMP_MANIFESTS=""
    mv() {
        case "$2" in
            "$FP_RB_B")
                case "$1" in
                    *.tmp.*) return 1 ;;
                esac
                ;;
        esac
        command mv "$@"
    }
    write_fingerprints
) >/dev/null 2>&1; then
    bad "fingerprint write fails when second manifest replace fails"
else
    ok "fingerprint write fails when second manifest replace fails"
fi
if cmp -s "$FP_RB_A" "$FP_RB/orig-a" && cmp -s "$FP_RB_B" "$FP_RB/orig-b"; then
    ok "fingerprint failed replace rolls back all manifests"
else
    bad "fingerprint failed replace rolls back all manifests"
fi
if find "$FP_RB" -name '*.tmp.*' -o -name '*.bak.*' | grep -q .; then
    bad "fingerprint failed replace cleans temp and backup files"
else
    ok "fingerprint failed replace cleans temp and backup files"
fi

# Regression: cleanup during an active fingerprint write restores backups.
FP_SIG="$TMP/fp-signal"
rm -rf "$FP_SIG"
mkdir -p "$FP_SIG"
cp -R "$ROOT/tests/manifest/valid/patchset-a" "$FP_SIG/patchset-a"
FP_SIG_M="$FP_SIG/patchset-a/manifest.conf"
cp -p "$FP_SIG_M" "$FP_SIG/orig"
(
    KEEP=1
    . "$FP_LIB/scripts/fingerprints.sh"
    KEEP=1
    WORKSPACE=""
    TMP_MANIFESTS=""
    cp -p "$FP_SIG_M" "$FP_SIG_M.bak.$$"
    printf 'corrupted-in-progress\n' > "$FP_SIG_M"
    WRITE_MANIFESTS="$FP_SIG_M"
    WRITE_ACTIVE=1
    cleanup
) >/dev/null 2>&1 || true
if cmp -s "$FP_SIG_M" "$FP_SIG/orig"; then
    ok "fingerprint cleanup rolls back active write"
else
    bad "fingerprint cleanup rolls back active write"
fi
if find "$FP_SIG" -name '*.bak.*' | grep -q .; then
    bad "fingerprint cleanup removes restored backup"
else
    ok "fingerprint cleanup removes restored backup"
fi

# Regression: failed fingerprint rollback retains the backup file.
FP_RBF="$TMP/fp-rollback-fail"
rm -rf "$FP_RBF"
mkdir -p "$FP_RBF"
cp -R "$ROOT/tests/manifest/valid/patchset-a" "$FP_RBF/patchset-a"
FP_RBF_M="$FP_RBF/patchset-a/manifest.conf"
cp -p "$FP_RBF_M" "$FP_RBF/orig"
(
    KEEP=1
    . "$FP_LIB/scripts/fingerprints.sh"
    KEEP=1
    WORKSPACE=""
    TMP_MANIFESTS=""
    cp -p "$FP_RBF_M" "$FP_RBF_M.bak.$$"
    printf 'corrupted-in-progress\n' > "$FP_RBF_M"
    WRITE_MANIFESTS="$FP_RBF_M"
    WRITE_ACTIVE=1
    mv() { return 1; }
    cleanup
) >/dev/null 2>&1 || true
if find "$FP_RBF" -name '*.bak.*' | grep -q .; then
    ok "fingerprint failed rollback retains backup"
else
    bad "fingerprint failed rollback retains backup"
fi

# Regression: failed system commit restores prior module tree.
STAGE_SRC="$TMP/stage-regression-src"
stage_make_src() {
    rm -rf "$STAGE_SRC"
    mkdir -p "$STAGE_SRC/system/bin"
    printf 'new-system-bytes\n' > "$STAGE_SRC/system/bin/fixture"
}
stage_make_src
STAGE_MOD="$TMP/stage-regression-module"
rm -rf "$STAGE_MOD"
mkdir -p "$STAGE_MOD/system/bin"
printf 'prior-system-bytes\n' > "$STAGE_MOD/system/bin/fixture"
printf 'description=old\n' > "$STAGE_MOD/module.prop"
if (
    mv() {
        case "$2" in
            "$STAGE_MOD/system")
                case "$1" in
                    *.new.*) return 1 ;;
                esac
                ;;
        esac
        command mv "$@"
    }
    stage_commit "$STAGE_SRC" "$STAGE_MOD"
) >/dev/null 2>&1; then
    bad "stage_commit fails when new system move fails"
else
    ok "stage_commit fails when new system move fails"
fi
check "stage_commit failure restores prior system tree" \
    [ "$(cat "$STAGE_MOD/system/bin/fixture" 2>/dev/null)" = "prior-system-bytes" ]
if find "$STAGE_MOD" -maxdepth 1 \( -name 'system.new.*' -o -name 'system.old.*' \) | grep -q .; then
    bad "stage_commit failure leaves no temp system trees"
else
    ok "stage_commit failure leaves no temp system trees"
fi

# Regression: failed module.prop replace rolls back the new system tree.
stage_make_src
STAGE_PROP_MOD="$TMP/stage-regression-prop-module"
STAGE_PROP_NEW="$TMP/stage-regression-module.prop.new"
rm -rf "$STAGE_PROP_MOD"
mkdir -p "$STAGE_PROP_MOD/system/bin"
printf 'prior-prop-system-bytes\n' > "$STAGE_PROP_MOD/system/bin/fixture"
printf 'description=old\n' > "$STAGE_PROP_MOD/module.prop"
printf 'description=new\n' > "$STAGE_PROP_NEW"
if (
    mv() {
        case "$2" in
            "$STAGE_PROP_MOD/module.prop") return 1 ;;
        esac
        command mv "$@"
    }
    stage_commit "$STAGE_SRC" "$STAGE_PROP_MOD" "$STAGE_PROP_NEW"
) >/dev/null 2>&1; then
    bad "stage_commit fails when module.prop replace fails"
else
    ok "stage_commit fails when module.prop replace fails"
fi
check "module.prop failure restores prior system tree" \
    [ "$(cat "$STAGE_PROP_MOD/system/bin/fixture" 2>/dev/null)" = "prior-prop-system-bytes" ]
check "module.prop failure preserves prior module.prop" \
    [ "$(cat "$STAGE_PROP_MOD/module.prop" 2>/dev/null)" = "description=old" ]
if [ -e "$STAGE_PROP_NEW" ]; then
    bad "module.prop failure removes prepared temp"
else
    ok "module.prop failure removes prepared temp"
fi
if find "$STAGE_PROP_MOD" -maxdepth 1 \( -name 'system.new.*' -o -name 'system.old.*' \) | grep -q .; then
    bad "module.prop failure leaves no temp system trees"
else
    ok "module.prop failure leaves no temp system trees"
fi

# Regression: successful commit swaps system and module.prop together.
stage_make_src
STAGE_OK_MOD="$TMP/stage-regression-ok-module"
STAGE_OK_PROP="$TMP/stage-regression-ok.prop.new"
rm -rf "$STAGE_OK_MOD"
mkdir -p "$STAGE_OK_MOD/system/bin"
printf 'old-system-bytes\n' > "$STAGE_OK_MOD/system/bin/fixture"
printf 'description=old\n' > "$STAGE_OK_MOD/module.prop"
printf 'description=new\n' > "$STAGE_OK_PROP"
if stage_commit "$STAGE_SRC" "$STAGE_OK_MOD" "$STAGE_OK_PROP" >/dev/null 2>&1; then
    ok "stage_commit commits system with prepared module.prop"
else
    bad "stage_commit commits system with prepared module.prop: $LAST_ERROR_REASON"
fi
check "stage_commit prop content committed" \
    [ "$(cat "$STAGE_OK_MOD/module.prop" 2>/dev/null)" = "description=new" ]
check "stage_commit system content committed" \
    [ "$(cat "$STAGE_OK_MOD/system/bin/fixture" 2>/dev/null)" = "new-system-bytes" ]
if find "$STAGE_OK_MOD" -maxdepth 1 \( -name 'system.new.*' -o -name 'system.old.*' \) | grep -q .; then
    bad "stage_commit prop success leaves no temp system trees"
else
    ok "stage_commit prop success leaves no temp system trees"
fi
if [ ! -e "$STAGE_SRC/system" ]; then
    ok "stage_commit moves staged system tree instead of copying"
else
    bad "stage_commit leaves staged system tree behind"
fi

# Signing moves the signed APK into place and removes the signer scratch dir.
SIGN_TEST="$TMP/sign-move"
rm -rf "$SIGN_TEST"
mkdir -p "$SIGN_TEST/logs"
saved_workspace=$WORKSPACE
WORKSPACE="$SIGN_TEST"
JAVA_CMD="$SIGN_TEST/fake-java"
cat > "$JAVA_CMD" <<'EOF'
#!/bin/sh
out=""
src=""
prev=""
for arg in "$@"; do
    if [ "$prev" = "-o" ]; then out=$arg; fi
    if [ "$prev" = "-a" ]; then src=$arg; fi
    prev=$arg
done
mkdir -p "$out"
cp "$src" "$out/unsigned-signed.apk"
printf 'idsig\n' > "$out/unsigned-signed.apk.idsig"
EOF
chmod 755 "$JAVA_CMD"
JAVA_OPTS_SIGNER=""
SIGNER_JAR="$SIGN_TEST/signer.jar"
KEYSTORE="$SIGN_TEST/testkey.jks"
SIGN_KEY_ALIAS=projectui
SIGN_KEY_PASS=projectui
printf 'unsigned-apk-bytes\n' > "$SIGN_TEST/unsigned.apk"
if sign_apk test-sign "$SIGN_TEST/unsigned.apk" "$SIGN_TEST/sign-out" "$SIGN_TEST/final.apk"; then
    ok "sign_apk moves signed APK"
else
    bad "sign_apk moves signed APK: $LAST_ERROR_REASON"
fi
check "sign_apk output content preserved" \
    [ "$(cat "$SIGN_TEST/final.apk" 2>/dev/null)" = "unsigned-apk-bytes" ]
if [ ! -e "$SIGN_TEST/tmp/test-sign-signed" ]; then
    ok "sign_apk removes signer scratch directory"
else
    bad "sign_apk leaves signer scratch directory"
fi
WORKSPACE=$saved_workspace

# Regression: staged repair replaces a directory placed at the target path.
printf 'live-reused-fixture\n' > "$TEST_LIVE_ROOT/system/bin/fixture"
target_case_manifest staged-dir "$TEST_STOCK_HASH" "$TEST_LIVE_HASH"
target_reset staged-dir
REUSE_LIVE_ROOT="$TEST_LIVE_ROOT"
if target_process fixture-file "$TCM_MANIFEST" fixture-profile "$TCM_DIR" && \
   stage_prepare "$WORKSPACE/staging"; then
    ok "staged directory fixture starts from reused target"
else
    bad "staged directory fixture starts from reused target: $LAST_ERROR_REASON"
fi
rm -f "$WORKSPACE/staging/system/bin/fixture"
mkdir -p "$WORKSPACE/staging/system/bin/fixture"
printf 'directory-tamper\n' > "$WORKSPACE/staging/system/bin/fixture/child"
if stage_verify_reused "$WORKSPACE/staging"; then
    ok "staged repair replaces directory at target path"
else
    bad "staged repair replaces directory at target path: $LAST_ERROR_REASON"
fi
if [ -f "$WORKSPACE/staging/system/bin/fixture" ] && [ ! -d "$WORKSPACE/staging/system/bin/fixture" ]; then
    ok "staged repair leaves regular file at target path"
else
    bad "staged repair leaves regular file at target path"
fi
check "staged directory repair restores fallback content" \
    [ "$(cat "$WORKSPACE/staging/system/bin/fixture" 2>/dev/null)" = "$TEST_SOURCE_CONTENT" ]
check "staged directory repair keeps mode" \
    [ "$(stat -c '%a' "$WORKSPACE/staging/system/bin/fixture")" = "755" ]

# Regression: manifest read failures abort staging and patch collection.
STAGE_ERR_WS="$TMP/stage-read-error"
rm -rf "$STAGE_ERR_WS"
mkdir -p "$STAGE_ERR_WS/logs" "$STAGE_ERR_WS/plan/stage" "$STAGE_ERR_WS/targets"
printf 'dummy\n' > "$STAGE_ERR_WS/output"
if (
    WORKSPACE="$STAGE_ERR_WS"
    manifest_values() { return 1; }
    target_plan_prepare fixture-file "$TCM_MANIFEST" fixture-profile "$TCM_DIR" \
        file /system/bin/fixture "$STAGE_ERR_WS/output"
) >/dev/null 2>&1; then
    bad "target_plan_prepare fails when remove list write fails"
else
    ok "target_plan_prepare fails when remove list write fails"
fi
if (
    WORKSPACE="$STAGE_ERR_WS"
    manifest_values() { return 1; }
    target_build_output fixture-target "$TCM_MANIFEST" fixture-profile "$TCM_DIR" \
        xml "$TEST_STOCK_ROOT/system/etc/fixture.xml" "$STAGE_ERR_WS/output" "$STAGE_ERR_WS/work"
) >/dev/null 2>&1; then
    bad "target_build_output fails when patch list write fails"
else
    ok "target_build_output fails when patch list write fails"
fi

# Workspace selection prefers an explicit disk-backed base and cleans up.
WS_BASE_TEST="$TMP/workspace-base"
mkdir -p "$WS_BASE_TEST"
ws_selected=$(PROJECTUI_WORKSPACE_BASE="$WS_BASE_TEST" workspace_base_select)
check "workspace base honors explicit directory" [ "$ws_selected" = "$WS_BASE_TEST" ]
saved_workspace=$WORKSPACE
if workspace_init "$WS_BASE_TEST"; then
    ok "workspace initializes under selected base"
else
    bad "workspace initializes under selected base: $LAST_ERROR_REASON"
fi
case "$WORKSPACE" in
    "$WS_BASE_TEST"/projectui-*) ok "workspace created under selected base" ;;
    *) bad "workspace created under selected base: $WORKSPACE" ;;
esac
ws_created=$WORKSPACE
workspace_cleanup
if [ ! -e "$ws_created" ]; then
    ok "workspace cleanup removes created workspace"
else
    bad "workspace cleanup leaves created workspace"
fi
WORKSPACE=$saved_workspace

# Repository data invariants.
DER_HEX=$(od -An -tx1 -v "$ROOT/keys/testkey.der" | tr -d ' \n')
if grep -q "$DER_HEX" \
    "$ROOT/module/patches/oneui9/framework-signature/0001-allow-custom-platform-signature.patch"; then
    ok "framework patch embeds keys/testkey.der"
else
    bad "framework patch embeds keys/testkey.der"
fi
if grep -q 'ro.projectui.version' \
    "$ROOT/module/patches/oneui9/settings-about/smali/0001-add-projectui-version-preference.patch"; then
    ok "Settings patch reads ro.projectui.version"
else
    bad "Settings patch reads ro.projectui.version"
fi
if grep -q 'UN1CA' \
    "$ROOT/module/patches/oneui9/framework-signature/0001-allow-custom-platform-signature.patch"; then
    ok "framework patch credits UN1CA"
else
    bad "framework patch credits UN1CA"
fi
if "$ROOT/scripts/lint-manifest.sh" >/dev/null 2>&1; then
    ok "repository manifests pass lint"
else
    bad "repository manifests pass lint"
fi

. "$ROOT/tests/fixtures/bootanim/tests.sh"
printf '\n%d passed, %d failed\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
