#!/bin/sh
# Generate expected patched fingerprints from genuine stock firmware.
# Usage: make fingerprints [ANDROID_SERIAL=<serial>] [WRITE=1] [PATCHSET=<id>]
set -u

ROOT=$(CDPATH= cd -- "$(dirname -- "$0")/.." && pwd)
LOCK="$ROOT/toolchain.lock"
GENERATED_ROOT="$ROOT/build/fingerprints"
SERIAL="${ANDROID_SERIAL:-}"
WRITE="${WRITE:-0}"
PATCHSET="${PATCHSET:-}"
KEEP="${KEEP:-0}"

REMOTE_PARENT=""
REMOTE_TABLE=""
WORKSPACE=""
TMP_MANIFESTS=""
ACTIVE_REMOTE=0
NEED_STOCK=0
NEED_TOOLCHAIN=0
NEED_FRAMEWORK=0
WRITE_ACTIVE=0
WRITE_MANIFESTS=""
WRITE_ROLLBACK_FAILED=0

die_setup() {
    echo "fingerprints: $*" >&2
    exit 2
}

die_build() {
    echo "fingerprints: $*" >&2
    exit 1
}

# shellcheck disable=SC1091
. "$ROOT/module/lib/common.sh"
# shellcheck disable=SC1091
. "$ROOT/module/lib/manifest.sh"
# shellcheck disable=SC1091
. "$ROOT/module/lib/toolchain.sh"
# shellcheck disable=SC1091
. "$ROOT/module/lib/decode.sh"
# shellcheck disable=SC1091
. "$ROOT/module/lib/apply.sh"
# shellcheck disable=SC1091
. "$ROOT/module/lib/rebuild.sh"
# shellcheck disable=SC1091
. "$ROOT/module/lib/target.sh"

lock_val() {
    awk -F= -v key="$1" '$1 == key { sub(/^[^=]*=/, ""); print; exit }' "$LOCK"
}

sq() {
    printf "'"
    printf '%s' "$1" | sed "s/'/'\\\\''/g"
    printf "'"
}

adb_cmd() {
    if [ -n "$SERIAL" ]; then
        adb -s "$SERIAL" "$@"
    else
        adb "$@"
    fi
}

adb_su() {
    adb_cmd shell "su -c $(sq "$1")" </dev/null 2>/dev/null
}

rollback_fingerprints() {
    rfw_failed=0
    for rfw_manifest in $WRITE_MANIFESTS; do
        rfw_backup="$rfw_manifest.bak.$$"
        if [ -f "$rfw_backup" ]; then
            if ! mv "$rfw_backup" "$rfw_manifest"; then
                echo "fingerprints: failed to restore $rfw_manifest from $rfw_backup" >&2
                rfw_failed=1
            fi
        elif [ ! -f "$rfw_manifest" ]; then
            echo "fingerprints: cannot restore missing manifest $rfw_manifest" >&2
            rfw_failed=1
        fi
    done
    WRITE_ACTIVE=0
    if [ "$rfw_failed" -eq 0 ]; then
        WRITE_MANIFESTS=""
        return 0
    fi
    echo "fingerprints: rollback incomplete; backups retained" >&2
    return 1
}

cleanup() {
    if [ "$WRITE_ACTIVE" = 1 ]; then
        if ! rollback_fingerprints; then
            WRITE_ROLLBACK_FAILED=1
        fi
    fi
    if [ "$WRITE_ROLLBACK_FAILED" != 1 ]; then
        for cr_tmp in $TMP_MANIFESTS; do
            rm -f "$cr_tmp" 2>/dev/null || true
        done
    fi
    TMP_MANIFESTS=""
    if [ "$ACTIVE_REMOTE" = 1 ]; then
        if [ -n "$REMOTE_TABLE" ] && [ -f "$REMOTE_TABLE" ]; then
            while IFS='|' read -r cr_target cr_dir; do
                [ -n "$cr_dir" ] || continue
                adb_su "umount $cr_dir" >/dev/null 2>&1 || true
                adb_su "rmdir $cr_dir" >/dev/null 2>&1 || true
            done < "$REMOTE_TABLE"
        fi
        if [ -n "$REMOTE_PARENT" ]; then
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

remote_mount_supported() {
    case "$1" in
        /|/system|/system_ext|/system/system_ext|/product|/system/product|/vendor|/system/vendor|/odm|/vendor/odm)
            return 0
            ;;
    esac
    return 1
}

remote_mount_setup() {
    REMOTE_TABLE="$WORKSPACE/remote-stock.table"
    : > "$REMOTE_TABLE" || die_setup "cannot create remote mount table"
    mounts=$(adb_cmd shell "su -c 'cat /proc/mounts'" 2>/dev/null | tr -d '\r' || true)
    [ -n "$mounts" ] || die_setup "unable to read device mount table"
    REMOTE_PARENT="/data/local/tmp/projectui-fingerprints-$$"
    if ! adb_su "mkdir -p $REMOTE_PARENT" >/dev/null 2>&1; then
        die_setup "su is unavailable; cannot mount genuine stock block devices"
    fi
    ACTIVE_REMOTE=1
    printf '%s\n' "$mounts" > "$WORKSPACE/device.mounts"
    rms_idx=0
    while read -r rms_src rms_target rms_fstype rms_rest; do
        case "$rms_src" in
            /dev/*) ;;
            *) continue ;;
        esac
        if ! remote_mount_supported "$rms_target"; then
            continue
        fi
        rms_idx=$((rms_idx + 1))
        rms_dir="$REMOTE_PARENT/m$rms_idx"
        if ! adb_su "mkdir -p $rms_dir" >/dev/null 2>&1; then
            continue
        fi
        if adb_su "mount -t $rms_fstype -o ro $rms_src $rms_dir" >/dev/null 2>&1 || \
           adb_su "mount -o ro $rms_src $rms_dir" >/dev/null 2>&1; then
            printf '%s|%s\n' "$rms_target" "$rms_dir" >> "$REMOTE_TABLE"
            echo "fingerprints: reading genuine stock $rms_target from $rms_src ($rms_fstype)" >&2
        else
            adb_su "rmdir $rms_dir" >/dev/null 2>&1 || true
        fi
    done < "$WORKSPACE/device.mounts"
    if [ ! -s "$REMOTE_TABLE" ]; then
        die_setup "unable to mount genuine stock block devices read-only"
    fi
}

remote_stock_lookup() {
    rsl_path=$1
    RSL_MOUNT=""
    RSL_REMOTE=""
    rsl_best=-1
    while IFS='|' read -r rsl_mp rsl_dir; do
        [ -n "$rsl_mp" ] || continue
        if [ "$rsl_mp" = "/" ]; then
            rsl_rel=${rsl_path#/}
        else
            case "$rsl_path" in
                "$rsl_mp") rsl_rel="" ;;
                "$rsl_mp"/*) rsl_rel=${rsl_path#"$rsl_mp"/} ;;
                *) continue ;;
            esac
        fi
        rsl_len=${#rsl_mp}
        if [ "$rsl_len" -gt "$rsl_best" ]; then
            rsl_best=$rsl_len
            RSL_MOUNT=$rsl_mp
            if [ -n "$rsl_rel" ]; then
                RSL_REMOTE="$rsl_dir/$rsl_rel"
            else
                RSL_REMOTE=$rsl_dir
            fi
        fi
    done < "$REMOTE_TABLE"
    [ -n "$RSL_MOUNT" ]
}

remote_probe_path() {
    rpp_remote=$1
    rpp_q=$(sq "$rpp_remote")
    rpp_out=$(adb_su "if [ -L $rpp_q ]; then printf 'L:'; readlink $rpp_q; elif [ -e $rpp_q ]; then printf 'E'; else printf 'M'; fi" | tr -d '\r')
    printf '%s' "$rpp_out"
}

remote_stock_resolve() {
    rsr_path=$1
    case "$rsr_path" in
        /*) ;;
        *) return 1 ;;
    esac
    rsr_pending=$rsr_path
    rsr_resolved="/"
    rsr_links=0
    while [ -n "$rsr_pending" ]; do
        while :; do
            case "$rsr_pending" in
                /*) rsr_pending=${rsr_pending#/} ;;
                *) break ;;
            esac
        done
        [ -n "$rsr_pending" ] || break
        case "$rsr_pending" in
            */*)
                rsr_comp=${rsr_pending%%/*}
                rsr_rest=${rsr_pending#*/}
                ;;
            *)
                rsr_comp=$rsr_pending
                rsr_rest=""
                ;;
        esac
        rsr_pending=$rsr_rest
        case "$rsr_comp" in
            ''|.) continue ;;
            ..)
                if [ "$rsr_resolved" != "/" ]; then
                    rsr_resolved=${rsr_resolved%/*}
                    [ -n "$rsr_resolved" ] || rsr_resolved="/"
                fi
                continue
                ;;
        esac
        if [ "$rsr_resolved" = "/" ]; then
            rsr_next="/$rsr_comp"
        else
            rsr_next="$rsr_resolved/$rsr_comp"
        fi
        remote_stock_lookup "$rsr_next" || return 1
        rsr_probe=$(remote_probe_path "$RSL_REMOTE")
        case "$rsr_probe" in
            L:*)
                rsr_links=$((rsr_links + 1))
                if [ "$rsr_links" -gt 40 ]; then
                    return 1
                fi
                rsr_target=${rsr_probe#L:}
                [ -n "$rsr_target" ] || return 1
                case "$rsr_target" in
                    /*)
                        rsr_resolved="/"
                        if [ -n "$rsr_rest" ]; then
                            rsr_pending="${rsr_target#/}/$rsr_rest"
                        else
                            rsr_pending=${rsr_target#/}
                        fi
                        ;;
                    *)
                        if [ -n "$rsr_rest" ]; then
                            rsr_pending="$rsr_target/$rsr_rest"
                        else
                            rsr_pending=$rsr_target
                        fi
                        ;;
                esac
                continue
                ;;
            E) ;;
            *) return 1 ;;
        esac
        rsr_resolved=$rsr_next
    done
    remote_stock_lookup "$rsr_resolved" || return 1
    printf '%s\n' "$RSL_REMOTE"
    return 0
}

pull_remote() {
    pr_remote=$1
    pr_dest=$2
    mkdir -p "$(dirname -- "$pr_dest")" || return 1
    rm -f "$pr_dest" 2>/dev/null || true
    if ! adb_cmd pull "$pr_remote" "$pr_dest" >/dev/null 2>&1; then
        return 1
    fi
    [ -s "$pr_dest" ] || return 1
    return 0
}

pull_target() {
    pt_path=$1
    pt_dest=$2
    if ! pt_resolved=$(remote_stock_resolve "$pt_path"); then
        return 1
    fi
    pull_remote "$pt_resolved" "$pt_dest"
}

pull_frameworks() {
    fw_dir="$WORKSPACE/framework"
    mkdir -p "$fw_dir" || die_setup "cannot create workspace framework directory"
    if ! pull_target /system/framework/framework-res.apk "$fw_dir/1.apk"; then
        die_setup "unable to pull stock /system/framework/framework-res.apk"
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
        sm_manifest="$ROOT/module/patches/$PATCHSET/manifest.conf"
        [ -f "$sm_manifest" ] || die_setup "patch set not found: $PATCHSET"
        printf '%s\n' "$sm_manifest"
        return 0
    fi
    sm_found=0
    for sm_manifest in "$ROOT"/module/patches/*/manifest.conf; do
        [ -f "$sm_manifest" ] || continue
        sm_found=1
        printf '%s\n' "$sm_manifest"
    done
    [ "$sm_found" -eq 1 ] || die_setup "no patch set manifests found"
}

select_profiles() {
    sp_manifests=$1
    : > "$WORKSPACE/selected" || die_setup "cannot create selected manifest list"
    for sp_manifest in $sp_manifests; do
        sp_dir=$(dirname -- "$sp_manifest")
        sp_tc=$(manifest_get "$sp_manifest" patchset toolchain)
        [ "$sp_tc" = "$TOOLCHAIN_CONTRACT" ] || die_setup "manifest $sp_manifest toolchain '${sp_tc:-empty}' does not match toolchain.lock '$TOOLCHAIN_CONTRACT'"
        if ! manifest_runtime_check "$sp_manifest" "$sp_dir" "$TOOLCHAIN_CONTRACT" 1; then
            die_setup "invalid manifest $sp_manifest: ${LAST_ERROR_REASON:-unknown error}"
        fi
        sp_profiles=$(manifest_profile_matches "$sp_manifest" "$DEVICE_MODEL" "$DEVICE_ARCH" "$DEVICE_ONEUI" "$DEVICE_FINGERPRINT")
        sp_count=$(printf '%s\n' "$sp_profiles" | awk 'NF {n++} END {print n+0}')
        if [ "$sp_count" -eq 0 ]; then
            die_setup "unsupported profile in $sp_manifest for model=$DEVICE_MODEL oneui=$DEVICE_ONEUI arch=$DEVICE_ARCH fingerprint=$DEVICE_FINGERPRINT"
        fi
        if [ "$sp_count" -gt 1 ]; then
            die_setup "multiple matching profiles in $sp_manifest"
        fi
        printf '%s|%s\n' "$sp_manifest" "$sp_profiles" >> "$WORKSPACE/selected"
        for sp_tid in $(manifest_sections "$sp_manifest" target); do
            sp_kind=$(manifest_get "$sp_manifest" "target $sp_tid" kind)
            case "$sp_kind" in
                apk) NEED_STOCK=1; NEED_TOOLCHAIN=1; NEED_FRAMEWORK=1 ;;
                jar) NEED_STOCK=1; NEED_TOOLCHAIN=1 ;;
                file) NEED_STOCK=1 ;;
            esac
        done
    done
    : > "$WORKSPACE/selected.targets" || die_setup "cannot create selected target list"
    while IFS='|' read -r sp_manifest sp_profile; do
        [ -n "$sp_manifest" ] || continue
        sp_dir=$(dirname -- "$sp_manifest")
        for sp_tid in $(manifest_sections "$sp_manifest" target); do
            sp_path=$(manifest_get "$sp_manifest" "target $sp_tid" path)
            printf '%s|%s|%s\n' "$sp_dir" "$sp_tid" "$sp_path" >> "$WORKSPACE/selected.targets"
        done
    done < "$WORKSPACE/selected"
    if ! awk -F'|' '
        $2 in seen_id { print "target id " $2 " is declared more than once (" seen_id[$2] ", " $1 ")"; bad=1 }
        $3 in seen_path { print "target path " $3 " is declared more than once (" seen_path[$3] ", " $1 ")"; bad=1 }
        {
            if (!($3 in seen_path)) {
                for (i = 1; i <= path_count; i++) {
                    op = seen_paths[i]
                    if (index($3, op "/") == 1 || index(op, $3 "/") == 1) {
                        print "target path " $3 " overlaps " op " (" $1 ")"; bad=1
                    }
                }
                seen_paths[++path_count] = $3
            }
            if (!($2 in seen_id)) seen_id[$2] = $1
            if (!($3 in seen_path)) seen_path[$3] = $1
        }
        END { exit bad }
    ' "$WORKSPACE/selected.targets" > "$WORKSPACE/selected.conflict"; then
        die_setup "manifest conflict: $(tr '\n' ' ' < "$WORKSPACE/selected.conflict")"
    fi
}

pull_and_verify_stock() {
    while IFS='|' read -r pvs_manifest pvs_profile; do
        [ -n "$pvs_manifest" ] || continue
        pvs_dir=$(dirname -- "$pvs_manifest")
        pvs_id=$(basename -- "$pvs_dir")
        for pvs_tid in $(manifest_sections "$pvs_manifest" target); do
            pvs_kind=$(manifest_get "$pvs_manifest" "target $pvs_tid" kind)
            case "$pvs_kind" in
                apk|jar|file) ;;
                *) continue ;;
            esac
            pvs_path=$(manifest_get "$pvs_manifest" "target $pvs_tid" path)
            pvs_expected=$(manifest_get "$pvs_manifest" "target $pvs_tid" "sha256.$pvs_profile")
            pvs_base=$(basename -- "$pvs_path")
            pvs_work="$WORKSPACE/targets/$pvs_id/$pvs_tid"
            pvs_stock="$pvs_work/stock/$pvs_base"
            mkdir -p "$pvs_work/stock" || die_setup "cannot create target workspace for $pvs_tid"
            if ! pull_target "$pvs_path" "$pvs_stock"; then
                die_setup "unable to pull genuine stock target $pvs_tid ($pvs_path)"
            fi
            pvs_actual=$(sha256_file "$pvs_stock" 2>/dev/null || true)
            if [ -z "$pvs_expected" ] || [ "$pvs_actual" != "$pvs_expected" ]; then
                die_build "stock fingerprint mismatch for $pvs_tid: expected=$pvs_expected actual=${pvs_actual:-missing}"
            fi
        done
    done < "$WORKSPACE/selected"
}

build_fingerprints() {
    while IFS='|' read -r bf_manifest bf_profile; do
        [ -n "$bf_manifest" ] || continue
        bf_dir=$(dirname -- "$bf_manifest")
        bf_id=$(basename -- "$bf_dir")
        for bf_tid in $(manifest_sections "$bf_manifest" target); do
            bf_kind=$(manifest_get "$bf_manifest" "target $bf_tid" kind)
            case "$bf_kind" in
                apk|jar|file) ;;
                *) continue ;;
            esac
            bf_path=$(manifest_get "$bf_manifest" "target $bf_tid" path)
            bf_base=$(basename -- "$bf_path")
            bf_work="$WORKSPACE/targets/$bf_id/$bf_tid"
            bf_stock="$bf_work/stock/$bf_base"
            bf_out="$bf_work/out/$bf_base"
            if ! target_build_output "$bf_tid" "$bf_manifest" "$bf_profile" "$bf_dir" \
                "$bf_kind" "$bf_stock" "$bf_out" "$bf_work"; then
                die_build "$bf_tid build failed: ${LAST_ERROR_REASON:-unknown error}"
            fi
            bf_hash=$(sha256_file "$bf_out" 2>/dev/null || true)
            if ! is_hex64 "$bf_hash"; then
                die_build "invalid patched output hash for $bf_tid: ${bf_hash:-missing}"
            fi
            bf_base_name=$(basename -- "$bf_manifest")
            bf_manifest_dir=$(dirname -- "$bf_manifest")
            bf_manifest_key="$bf_manifest_dir/$bf_base_name"
            printf '%s|%s|%s|%s\n' "$bf_manifest_key" "$bf_profile" "$bf_tid" "$bf_hash" >> "$WORKSPACE/results" || die_build "cannot record result for $bf_tid"
        done
    done < "$WORKSPACE/selected"
}

report_results() {
    while IFS='|' read -r rr_manifest rr_profile rr_id rr_hash; do
        [ -n "$rr_id" ] || continue
        printf '%s %s patched-sha256.%s=%s %s\n' \
            "$rr_id" "$rr_profile" "$rr_profile" "$rr_hash" "$rr_manifest"
    done < "$WORKSPACE/results"
}

rewrite_manifest() {
    rm_manifest=$1
    rm_profile=$2
    rm_values=$3
    rm_tmp="$rm_manifest.tmp.$$"
    rm -f "$rm_tmp"
    if ! awk -v profile="$rm_profile" -v values_file="$rm_values" '
        function flush_missing() {
            if (in_target && (cur in vals) && !seen) {
                print "patched-sha256." profile "=" vals[cur]
            }
        }
        BEGIN {
            while ((getline line < values_file) > 0) {
                if (line == "") continue
                eq = index(line, "=")
                if (eq > 0) vals[substr(line, 1, eq - 1)] = substr(line, eq + 1)
            }
            close(values_file)
            in_target = 0
            cur = ""
            seen = 0
        }
        /^[ \t]*\[/ {
            flush_missing()
            line = $0
            sub(/\r$/, "", line)
            sub(/^[ \t]+/, "", line)
            sub(/[ \t]+$/, "", line)
            if (line ~ /^\[target [a-z0-9][a-z0-9-]*\]$/) {
                t = line
                sub(/^\[target /, "", t)
                sub(/\]$/, "", t)
                if (t in vals) {
                    in_target = 1
                    cur = t
                    seen = 0
                } else {
                    in_target = 0
                    cur = ""
                }
            } else {
                in_target = 0
                cur = ""
            }
            print
            next
        }
        {
            if (in_target) {
                key = $0
                sub(/=.*/, "", key)
                gsub(/^[ \t]+|[ \t]+$/, "", key)
                if (key == "patched-sha256." profile) {
                    if (!seen) {
                        print "patched-sha256." profile "=" vals[cur]
                        seen = 1
                    }
                    next
                }
            }
            print
        }
        END {
            flush_missing()
        }
    ' "$rm_manifest" > "$rm_tmp"; then
        rm -f "$rm_tmp"
        return 1
    fi
    chmod 644 "$rm_tmp" 2>/dev/null || true
    if [ ! -s "$rm_tmp" ]; then
        rm -f "$rm_tmp"
        return 1
    fi
    return 0
}

write_fingerprints() {
    wf_tmps=""
    wf_manifests=""
    while IFS='|' read -r wf_manifest wf_profile; do
        [ -n "$wf_manifest" ] || continue
        wf_values="$WORKSPACE/write.$$"
        rm -f "$wf_values"
        awk -F'|' -v m="$wf_manifest" -v p="$wf_profile" \
            '$1 == m && $2 == p { print $3 "=" $4 }' "$WORKSPACE/results" > "$wf_values" || {
            rm -f "$wf_values"
            die_build "cannot prepare fingerprint values for $wf_manifest"
        }
        if [ ! -s "$wf_values" ]; then
            rm -f "$wf_values"
            continue
        fi
        wf_tmp="$wf_manifest.tmp.$$"
        wf_tmps="$wf_tmps $wf_tmp"
        wf_manifests="$wf_manifests $wf_manifest"
        TMP_MANIFESTS="$wf_tmps"
        if ! rewrite_manifest "$wf_manifest" "$wf_profile" "$wf_values"; then
            rm -f "$wf_values"
            die_build "failed to rewrite manifest $wf_manifest"
        fi
        rm -f "$wf_values"
    done < "$WORKSPACE/selected"

    for wf_tmp in $wf_tmps; do
        if ! "$ROOT/scripts/lint-manifest.sh" "$wf_tmp"; then
            die_build "updated manifest failed lint: ${wf_tmp%.tmp.$$}"
        fi
    done

    wf_backups=""
    for wf_manifest in $wf_manifests; do
        wf_backup="$wf_manifest.bak.$$"
        wf_backups="$wf_backups $wf_backup"
        TMP_MANIFESTS="$wf_tmps$wf_backups"
        if ! cp -p "$wf_manifest" "$wf_backup"; then
            die_build "failed to back up manifest $wf_manifest"
        fi
    done

    WRITE_MANIFESTS=$wf_manifests
    WRITE_ACTIVE=1
    TMP_MANIFESTS=$wf_tmps
    for wf_tmp in $wf_tmps; do
        wf_manifest=${wf_tmp%.tmp.$$}
        if ! mv "$wf_tmp" "$wf_manifest"; then
            if ! rollback_fingerprints; then
                WRITE_ROLLBACK_FAILED=1
            fi
            die_build "failed to replace manifest $wf_manifest"
        fi
    done
    WRITE_ACTIVE=0
    WRITE_MANIFESTS=""
    for wf_backup in $wf_backups; do
        rm -f "$wf_backup" 2>/dev/null || true
    done
    TMP_MANIFESTS=""
    return 0
}

main() {
    case "$(uname -m 2>/dev/null || echo unknown)" in
        aarch64|arm64) ;;
        *)
            die_setup "pinned fingerprint toolchain requires arm64 execution host (machine=$(uname -m 2>/dev/null || echo unknown))"
            ;;
    esac
    setup_device
    TOOLCHAIN_CONTRACT=$(lock_val contract)
    [ -n "$TOOLCHAIN_CONTRACT" ] || die_setup "toolchain.lock has no contract"
    device_profile
    echo "fingerprints: device=$DEVICE_MODEL oneui=$DEVICE_ONEUI arch=$DEVICE_ARCH fingerprint=$DEVICE_FINGERPRINT" >&2

    run_id=$(date -u +%Y%m%dT%H%M%SZ)-$$
    WORKSPACE="$GENERATED_ROOT/$run_id"
    if ! mkdir -p "$WORKSPACE/logs" "$WORKSPACE/plan" "$WORKSPACE/targets" "$WORKSPACE/tools" "$WORKSPACE/framework"; then
        die_setup "cannot create fingerprint workspace $WORKSPACE"
    fi
    INSTALL_TRACE="$WORKSPACE/fingerprints.trace"

    if ! manifests=$(select_manifests); then
        exit 2
    fi
    select_profiles "$manifests"
    if [ "$NEED_STOCK" = 1 ]; then
        remote_mount_setup
        if [ "$NEED_FRAMEWORK" = 1 ]; then
            pull_frameworks
        fi
        pull_and_verify_stock
    fi
    if [ "$NEED_TOOLCHAIN" = 1 ]; then
        if ! toolchain_init_pinned "$ROOT"; then
            die_setup "pinned toolchain unavailable: ${LAST_ERROR_REASON:-unknown error}"
        fi
    fi
    : > "$WORKSPACE/results" || die_setup "cannot create result list"
    build_fingerprints

    report_results
    if [ "$WRITE" = "1" ]; then
        write_fingerprints
    fi
    if [ "$KEEP" = "1" ]; then
        echo "fingerprints: workspace kept at $WORKSPACE" >&2
    fi
    echo "fingerprints: PASS"
    exit 0
}

main "$@"
