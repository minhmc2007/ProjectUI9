#!/bin/sh
# Pull manifest targets from a connected device and verify every patch applies.
# Usage: make validate [ANDROID_SERIAL=<serial>] [PATCHSET=<id>] [KEEP=1]
set -u

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
LOCK="$ROOT/toolchain.lock"
VALIDATION_ROOT="$ROOT/build/validation"
SERIAL="${ANDROID_SERIAL:-}"
PATCHSET="${PATCHSET:-}"
KEEP="${KEEP:-0}"
EXIT_CODE=0
REMOTE_STOCK=""
REMOTE_DIR=""
WORKSPACE=""
ACTIVE_REMOTE=0

die_setup() {
    echo "validate: $*" >&2
    exit 2
}

# shellcheck disable=SC1091
. "$ROOT/module/lib/common.sh"
# shellcheck disable=SC1091
. "$ROOT/module/lib/manifest.sh"
# shellcheck disable=SC1091
. "$ROOT/module/lib/workspace.sh"
# shellcheck disable=SC1091
. "$ROOT/module/lib/toolchain.sh"
# shellcheck disable=SC1091
. "$ROOT/module/lib/decode.sh"
# shellcheck disable=SC1091
. "$ROOT/module/lib/apply.sh"

lock_val() {
    awk -F= -v key="$1" '$1 == key { sub(/^[^=]*=/, ""); print; exit }' "$LOCK"
}

adb_cmd() {
    if [ -n "$SERIAL" ]; then
        adb -s "$SERIAL" "$@"
    else
        adb "$@"
    fi
}

adb_su() {
    adb_cmd shell "su -c '$1'" 2>/dev/null
}

cleanup() {
    if [ "$ACTIVE_REMOTE" = 1 ]; then
        adb_su "umount $REMOTE_DIR" >/dev/null 2>&1 || true
        adb_su "rmdir $REMOTE_DIR" >/dev/null 2>&1 || true
        if [ -n "${REMOTE_PARENT:-}" ]; then
            adb_su "rmdir $REMOTE_PARENT" >/dev/null 2>&1 || true
        fi
        ACTIVE_REMOTE=0
    fi
    if [ "$KEEP" != "1" ] && [ -n "$WORKSPACE" ] && [ -d "$WORKSPACE" ]; then
        rm -rf "$WORKSPACE"
    fi
}
trap 'cleanup' 0
trap 'cleanup; exit 130' INT TERM HUP

setup_device() {
    command -v adb >/dev/null 2>&1 || die_setup "adb is not installed or not on PATH"
    [ -f "$LOCK" ] || die_setup "missing toolchain.lock"
    if [ -z "$SERIAL" ]; then
        serials=$(adb devices 2>/dev/null | awk '$2 == "device" {print $1}')
        count=$(printf '%s\n' "$serials" | awk 'NF {n++} END {print n+0}')
        if [ "$count" -eq 0 ]; then
            die_setup "no authorized adb device found"
        fi
        if [ "$count" -gt 1 ]; then
            die_setup "multiple adb devices found; set ANDROID_SERIAL"
        fi
        SERIAL=$serials
    fi
    state=$(adb -s "$SERIAL" get-state 2>/dev/null || true)
    [ "$state" = "device" ] || die_setup "adb device $SERIAL is not ready (state=${state:-unknown})"
}

normalize_oneui() {
    raw=$1
    case "$raw" in
        ''|*[!0-9]*) return 1 ;;
    esac
    [ "$raw" -gt 0 ] 2>/dev/null || return 1
    if [ "$raw" -ge 10000 ]; then
        printf '%s\n' "$((raw / 10000))"
    else
        printf '%s\n' "$raw"
    fi
}

device_profile() {
    DEVICE_MANUFACTURER=$(adb -s "$SERIAL" shell getprop ro.product.manufacturer 2>/dev/null | tr -d '\r' | head -n 1)
    DEVICE_MODEL=$(adb -s "$SERIAL" shell getprop ro.product.model 2>/dev/null | tr -d '\r' | head -n 1)
    DEVICE_FINGERPRINT=$(adb -s "$SERIAL" shell getprop ro.build.fingerprint 2>/dev/null | tr -d '\r' | head -n 1)
    raw_oneui=$(adb -s "$SERIAL" shell getprop ro.build.version.oneui 2>/dev/null | tr -d '\r' | head -n 1)
    abi=$(adb -s "$SERIAL" shell getprop ro.product.cpu.abi 2>/dev/null | tr -d '\r' | head -n 1)
    case "$DEVICE_MANUFACTURER" in
        *[Ss]amsung*) ;;
        *) die_setup "connected device is not Samsung: ${DEVICE_MANUFACTURER:-unknown}" ;;
    esac
    case "$abi" in
        arm64*) ;;
        *) die_setup "connected device is not arm64: ${abi:-unknown}" ;;
    esac
    DEVICE_ONEUI=$(normalize_oneui "$raw_oneui") || die_setup "connected device has no usable One UI version: ${raw_oneui:-unknown}"
    DEVICE_ARCH=arm64
}

remote_mount_setup() {
    mounts=$(adb_cmd shell "su -c 'cat /proc/mounts'" 2>/dev/null | tr -d '\r' || true)
    line=$(printf '%s\n' "$mounts" | awk '$2 == "/" && $1 ~ /^\/dev\// { print $1 "\t" $3; exit }')
    if [ -z "$line" ]; then
        echo "validate: warning: cannot identify root block device; pulling live paths" >&2
        return 0
    fi
    dev=$(printf '%s' "$line" | cut -f1)
    fstype=$(printf '%s' "$line" | cut -f2)
    REMOTE_PARENT="/data/local/tmp/projectui-validate-$$"
    REMOTE_DIR="$REMOTE_PARENT/stock"
    if ! adb_su "mkdir -p $REMOTE_DIR" >/dev/null 2>&1; then
        echo "validate: warning: su is unavailable; pulling live paths" >&2
        REMOTE_PARENT=""
        REMOTE_DIR=""
        return 0
    fi
    if adb_su "mount -t $fstype -o ro $dev $REMOTE_DIR" >/dev/null 2>&1 || \
       adb_su "mount -o ro $dev $REMOTE_DIR" >/dev/null 2>&1; then
        REMOTE_STOCK=$REMOTE_DIR
        ACTIVE_REMOTE=1
        echo "validate: reading genuine stock files from $dev ($fstype)" >&2
    else
        echo "validate: warning: cannot mount $dev read-only; pulling live paths" >&2
        adb_su "rmdir $REMOTE_DIR" >/dev/null 2>&1 || true
        adb_su "rmdir $REMOTE_PARENT" >/dev/null 2>&1 || true
        REMOTE_PARENT=""
        REMOTE_DIR=""
    fi
}

pull_remote() {
    pr_remote=$1
    pr_dest=$2
    mkdir -p "$(dirname -- "$pr_dest")" || return 1
    if ! adb_cmd pull "$pr_remote" "$pr_dest" >/dev/null 2>&1; then
        return 1
    fi
    [ -s "$pr_dest" ] || return 1
    return 0
}

pull_target() {
    pt_path=$1
    pt_dest=$2
    if [ -n "$REMOTE_STOCK" ]; then
        pull_remote "$REMOTE_STOCK$pt_path" "$pt_dest"
    else
        pull_remote "$pt_path" "$pt_dest"
    fi
}

pull_frameworks() {
    fw_dir="$WORKSPACE/framework"
    mkdir -p "$fw_dir"
    if ! pull_target /system/framework/framework-res.apk "$fw_dir/1.apk"; then
        die_setup "unable to pull /system/framework/framework-res.apk"
    fi
    for tw in /system/framework/twframework-res.apk /system/system_ext/framework/twframework-res.apk; do
        if pull_target "$tw" "$fw_dir/2.apk"; then
            break
        fi
        rm -f "$fw_dir/2.apk"
    done
}

select_manifests() {
    if [ -n "$PATCHSET" ]; then
        manifest="$ROOT/module/patches/$PATCHSET/manifest.conf"
        [ -f "$manifest" ] || die_setup "patch set not found: $PATCHSET"
        printf '%s\n' "$manifest"
        return 0
    fi
    found=0
    for manifest in "$ROOT"/module/patches/*/manifest.conf; do
        [ -f "$manifest" ] || continue
        found=1
        printf '%s\n' "$manifest"
    done
    [ "$found" -eq 1 ] || die_setup "no patch set manifests found"
}

target_pull_path() {
    tp_path=$1
    printf '%s\n' "$tp_path"
}

validate_one_manifest() {
    vm_manifest=$1
    vm_dir=$(dirname -- "$vm_manifest")
    vm_id=$(basename -- "$vm_dir")
    vm_profile=$(manifest_profile_matches "$vm_manifest" "$DEVICE_MODEL" "$DEVICE_ARCH" "$DEVICE_ONEUI" "$DEVICE_FINGERPRINT")
    vm_count=$(printf '%s\n' "$vm_profile" | awk 'NF {n++} END {print n+0}')
    if [ "$vm_count" -eq 0 ]; then
        echo "CONFLICT $vm_id unsupported-profile model=$DEVICE_MODEL oneui=$DEVICE_ONEUI arch=$DEVICE_ARCH fingerprint=$DEVICE_FINGERPRINT" >&2
        return 1
    fi
    if [ "$vm_count" -gt 1 ]; then
        echo "CONFLICT $vm_id multiple-matching-profiles" >&2
        return 1
    fi
    if ! manifest_runtime_check "$vm_manifest" "$vm_dir" "$TOOLCHAIN_CONTRACT"; then
        echo "CONFLICT $vm_id invalid-manifest: $LAST_ERROR_REASON" >&2
        return 1
    fi
    echo "validate: $vm_id profile=$vm_profile" >&2

    for vt_id in $(manifest_sections "$vm_manifest" target); do
        vt_kind=$(manifest_get "$vm_manifest" "target $vt_id" kind)
        vt_path=$(manifest_get "$vm_manifest" "target $vt_id" path)
        vt_expected=$(manifest_get "$vm_manifest" "target $vt_id" "sha256.$vm_profile")
        vt_dir="$WORKSPACE/targets/$vm_id/$vt_id"
        vt_pulled="$vt_dir/$(basename -- "$vt_path")"
        mkdir -p "$vt_dir/decoded" "$vt_dir/pulled"
        if ! pull_target "$vt_path" "$vt_pulled"; then
            echo "CONFLICT $vt_id pull-failed $vt_path" >&2
            EXIT_CODE=2
            continue
        fi
        vt_actual=$(sha256_file "$vt_pulled")
        if [ "$vt_actual" != "$vt_expected" ]; then
            echo "CONFLICT $vt_id fingerprint expected=$vt_expected actual=$vt_actual" >&2
            EXIT_CODE=1
            continue
        fi
        if ! decode_target "$vm_id-$vt_id-decode" "$vt_kind" "$vt_pulled" "$vt_dir/decoded" "$WORKSPACE/framework"; then
            echo "CONFLICT $vt_id decode-failed: $LAST_ERROR_REASON" >&2
            EXIT_CODE=1
            continue
        fi
        vt_ok=1
        vt_idx=0
        manifest_values "$vm_manifest" "target $vt_id" patch > "$vt_dir/patches"
        while IFS= read -r vt_rel; do
            [ -n "$vt_rel" ] || continue
            vt_idx=$((vt_idx + 1))
            vt_scope=""
            if [ "$vt_kind" = "apk" ]; then
                vt_scope=$(patch_scope_from_rel "$vt_rel")
            fi
            if ! apply_patch_file "$vm_id-$vt_id-apply-$vt_idx" "$vt_dir/decoded" "$vm_dir/$vt_rel" "$vt_dir/touched" "$vt_scope"; then
                echo "CONFLICT $vt_id $vt_rel ${LAST_CONFLICT_LOCATION:-$LAST_ERROR_REASON}" >&2
                vt_ok=0
                EXIT_CODE=1
                break
            fi
        done < "$vt_dir/patches"
        if [ "$vt_ok" = 1 ]; then
            echo "PASS $vt_id"
        fi
    done
    return 0
}

main() {
    setup_device
    TOOLCHAIN_CONTRACT=$(lock_val contract)
    [ -n "$TOOLCHAIN_CONTRACT" ] || die_setup "toolchain.lock has no contract"
    device_profile
    echo "validate: device=$DEVICE_MODEL oneui=$DEVICE_ONEUI arch=$DEVICE_ARCH fingerprint=$DEVICE_FINGERPRINT" >&2

    run_id=$(date -u +%Y%m%dT%H%M%SZ)-$$
    WORKSPACE="$VALIDATION_ROOT/$run_id"
    mkdir -p "$WORKSPACE/logs" "$WORKSPACE/plan" "$WORKSPACE/framework" || die_setup "cannot create validation workspace"
    if ! toolchain_init_host "$ROOT"; then
        die_setup "host toolchain unavailable: $LAST_ERROR_REASON (run make tools)"
    fi
    remote_mount_setup
    pull_frameworks

    manifests=$(select_manifests)
    for manifest in $manifests; do
        if ! "$ROOT/scripts/lint-manifest.sh" "$manifest"; then
            echo "validate: manifest lint failed: $manifest" >&2
            exit 2
        fi
    done

    for manifest in $manifests; do
        validate_one_manifest "$manifest" || {
            [ "$EXIT_CODE" -eq 2 ] || EXIT_CODE=1
        }
    done

    if [ "$EXIT_CODE" -eq 0 ]; then
        echo "validate: PASS"
    else
        echo "validate: FAIL"
    fi
    if [ "$KEEP" = "1" ]; then
        echo "validate: workspace kept at $WORKSPACE" >&2
    fi
    exit "$EXIT_CODE"
}

main "$@"
