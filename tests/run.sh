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
. "$ROOT/module/lib/device.sh"
. "$ROOT/module/lib/manifest.sh"
. "$ROOT/module/lib/apply.sh"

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

printf '\n%d passed, %d failed\n' "$PASS" "$FAIL"
[ "$FAIL" -eq 0 ]
