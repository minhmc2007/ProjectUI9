# KernelSU installer entry for One UI Port Patcher.
# KernelSU sources this file and provides MODPATH, TMPDIR, KSU, ARCH, ui_print, abort.

if [ -z "${MODPATH:-}" ] || [ ! -d "${MODPATH:-}" ]; then
    echo "FAILED: MODPATH is not set" >&2
    exit 1
fi

# shellcheck disable=SC1091
. "$MODPATH/lib/common.sh"
# shellcheck disable=SC1091
. "$MODPATH/lib/log.sh"
# shellcheck disable=SC1091
. "$MODPATH/lib/device.sh"
# shellcheck disable=SC1091
. "$MODPATH/lib/manifest.sh"
# shellcheck disable=SC1091
. "$MODPATH/lib/workspace.sh"
# shellcheck disable=SC1091
. "$MODPATH/lib/stock.sh"
# shellcheck disable=SC1091
. "$MODPATH/lib/toolchain.sh"
# shellcheck disable=SC1091
. "$MODPATH/lib/decode.sh"
# shellcheck disable=SC1091
. "$MODPATH/lib/apply.sh"
# shellcheck disable=SC1091
. "$MODPATH/lib/rebuild.sh"
# shellcheck disable=SC1091
. "$MODPATH/lib/stage.sh"

PROJECTUI_VERSION=$(awk -F= '$1 == "version" { sub(/^[^=]*=/, ""); print; exit }' "$MODPATH/module.prop" 2>/dev/null)
[ -n "$PROJECTUI_VERSION" ] || PROJECTUI_VERSION=unknown
TOOLCHAIN_CONTRACT=$(awk -F= '$1 == "contract" { sub(/^[^=]*=/, ""); print; exit }' "$MODPATH/tools/toolchain.lock" 2>/dev/null)
[ -n "$TOOLCHAIN_CONTRACT" ] || TOOLCHAIN_CONTRACT=unknown
ACTIVE_PATCHSETS="none"
INSTALL_FINISHED=0
LOG_WRITTEN=0

log_init

customize_signal() {
    set_error interrupted "install interrupted by signal"
    write_install_log
    LOG_WRITTEN=1
    if [ -n "$LOG_FILE" ]; then
        ui_msg "- Log written to: $LOG_FILE"
    fi
    stock_mount_cleanup
    workspace_cleanup
    INSTALL_FINISHED=1
    exit 1
}

customize_exit() {
    exit_rc=$?
    if [ "$INSTALL_FINISHED" != 1 ]; then
        if [ "$LOG_WRITTEN" != 1 ]; then
            if [ -z "${FAILURE_REASON:-}" ]; then
                set_error "${FAILURE_STAGE:-install}" "install terminated unexpectedly (exit $exit_rc)"
            fi
            write_install_log
            LOG_WRITTEN=1
            if [ -n "$LOG_FILE" ]; then
                ui_msg "- Log written to: $LOG_FILE"
            fi
        fi
        stock_mount_cleanup
        workspace_cleanup
    fi
}
trap 'customize_exit' 0
trap 'customize_signal' INT TERM HUP

fail_abort() {
    reason=$(sanitize_line "${FAILURE_REASON:-unknown failure}")
    write_install_log
    LOG_WRITTEN=1
    if [ -n "$LOG_FILE" ]; then
        ui_msg "- Log written to: $LOG_FILE"
    fi
    stock_mount_cleanup
    workspace_cleanup
    INSTALL_FINISHED=1
    if command -v abort >/dev/null 2>&1; then
        abort "FAILED: $reason" 1
    else
        ui_msg "FAILED: $reason"
        exit 1
    fi
}

update_module_prop() {
    ump_desc="One UI Port Patcher | ProjectUI $PROJECTUI_VERSION | $ACTIVE_PATCHSETS | success"
    ump_tmp="$MODPATH/module.prop.tmp"
    if awk -v desc="$ump_desc" '
        BEGIN { done = 0 }
        /^description=/ { print "description=" desc; done = 1; next }
        { print }
        END { if (!done) print "description=" desc }
    ' "$MODPATH/module.prop" > "$ump_tmp"; then
        mv "$ump_tmp" "$MODPATH/module.prop" || rm -f "$ump_tmp"
        chmod 644 "$MODPATH/module.prop" 2>/dev/null || true
    else
        rm -f "$ump_tmp"
        return 1
    fi
    return 0
}

process_target() {
    pt_id=$1
    pt_manifest=$2
    pt_profile=$3
    pt_patchset_dir=$4

    pt_kind=$(manifest_get "$pt_manifest" "target $pt_id" kind)
    pt_path=$(manifest_get "$pt_manifest" "target $pt_id" path)
    pt_expected=$(manifest_get "$pt_manifest" "target $pt_id" "sha256.$pt_profile")
    pt_work="$WORKSPACE/targets/$pt_id"
    mkdir -p "$pt_work/stock" "$pt_work/decoded" "$pt_work/out"

    pt_base=$(basename -- "$pt_path")
    pt_stock="$pt_work/stock/$pt_base"
    if ! stock_copy "$pt_path" "$pt_stock"; then
        LAST_ERROR_REASON="$pt_id: $LAST_ERROR_REASON"
        pu_log "ERROR [$LAST_ERROR_STAGE]: $LAST_ERROR_REASON"
        return 1
    fi

    pt_actual=$(sha256_file "$pt_stock")
    if [ -z "$pt_expected" ] || [ "$pt_actual" != "$pt_expected" ]; then
        set_error "verify-$pt_id" "fingerprint mismatch for $pt_path: expected sha256=$pt_expected, actual sha256=$pt_actual"
        return 1
    fi

    pt_out="$pt_work/out/$pt_base"
    if [ "$pt_kind" = "file" ]; then
        pt_source=$(manifest_get "$pt_manifest" "target $pt_id" source)
        pt_mode=$(manifest_get "$pt_manifest" "target $pt_id" mode)
        [ -n "$pt_mode" ] || pt_mode=644
        mkdir -p "$pt_work/out"
        if ! run_tool "$pt_id-source" cp "$pt_patchset_dir/$pt_source" "$pt_out"; then
            LAST_ERROR_REASON="$pt_id: $LAST_ERROR_REASON"
            pu_log "ERROR [$LAST_ERROR_STAGE]: $LAST_ERROR_REASON"
            return 1
        fi
        chmod "$pt_mode" "$pt_out" 2>/dev/null || true
    else
        if ! decode_target "$pt_id-decode" "$pt_kind" "$pt_stock" "$pt_work/decoded" "$WORKSPACE/framework"; then
            LAST_ERROR_REASON="$pt_id: $LAST_ERROR_REASON"
            pu_log "ERROR [$LAST_ERROR_STAGE]: $LAST_ERROR_REASON"
            return 1
        fi

        : > "$pt_work/touched"
        manifest_values "$pt_manifest" "target $pt_id" patch > "$pt_work/patches" 2>/dev/null || true
        if [ ! -s "$pt_work/patches" ]; then
            set_error "apply-$pt_id" "target $pt_id has no patches in manifest"
            return 1
        fi
        pt_idx=0
        while IFS= read -r pt_rel; do
            [ -n "$pt_rel" ] || continue
            pt_idx=$((pt_idx + 1))
            pt_scope=""
            if [ "$pt_kind" = "apk" ]; then
                pt_scope=$(patch_scope_from_rel "$pt_rel")
            fi
            if ! apply_patch_file "$pt_id-apply-$pt_idx" "$pt_work/decoded" "$pt_patchset_dir/$pt_rel" "$pt_work/touched" "$pt_scope"; then
                LAST_ERROR_REASON="$pt_id: $LAST_ERROR_REASON"
                pu_log "ERROR [$LAST_ERROR_STAGE]: $LAST_ERROR_REASON"
                return 1
            fi
        done < "$pt_work/patches"

        if ! rebuild_target "$pt_id-rebuild" "$pt_kind" "$pt_stock" "$pt_work/decoded" "$pt_work/touched" "$pt_out"; then
            LAST_ERROR_REASON="$pt_id: $LAST_ERROR_REASON"
            pu_log "ERROR [$LAST_ERROR_STAGE]: $LAST_ERROR_REASON"
            return 1
        fi
    fi

    mkdir -p "$WORKSPACE/plan/stage"
    printf '%s\n' "$pt_path" > "$WORKSPACE/plan/stage/$pt_id.path"
    printf '%s\n' "$pt_out" > "$WORKSPACE/plan/stage/$pt_id.output"
    if [ "$pt_kind" = "file" ]; then
        pt_mode=$(manifest_get "$pt_manifest" "target $pt_id" mode)
        [ -n "$pt_mode" ] || pt_mode=644
        printf '%s\n' "$pt_mode" > "$WORKSPACE/plan/stage/$pt_id.mode"
    fi
    manifest_values "$pt_manifest" "target $pt_id" remove > "$WORKSPACE/plan/stage/$pt_id.removes" 2>/dev/null || true
    pu_log "target: PASS $pt_id ($pt_kind)"
    if [ "$pt_kind" = "file" ]; then
        ui_msg "- Mounted: $pt_id"
    else
        ui_msg "- Patched: $pt_id"
    fi
    return 0
}

run_install() {
    ui_msg "- One UI Port Patcher $PROJECTUI_VERSION (toolchain $TOOLCHAIN_CONTRACT)"
    if ! device_detect; then
        return 1
    fi

    ws_base=${TMPDIR:-/data/local/tmp}
    if ! workspace_check_free "$ws_base" "${PROJECTUI_MIN_FREE_MB:-2048}"; then
        return 1
    fi
    if ! workspace_init; then
        return 1
    fi
    stock_mount_init "$WORKSPACE"

    if ! toolchain_init_install; then
        return 1
    fi
    if ! decode_framework_install "$WORKSPACE/framework"; then
        return 1
    fi

    if ! manifest_select_patchsets "$MODPATH/patches" "$DEVICE_MODEL" "$DEVICE_ARCH" \
        "$DEVICE_ONEUI" "$DEVICE_FINGERPRINT" "$TOOLCHAIN_CONTRACT" "$WORKSPACE/plan/patchsets"; then
        return 1
    fi

    ACTIVE_PATCHSETS=""
    while IFS='|' read -r ps_id ps_ver ps_profile ps_dir ps_manifest; do
        [ -n "$ps_id" ] || continue
        ACTIVE_PATCHSETS="${ACTIVE_PATCHSETS:+$ACTIVE_PATCHSETS, }$ps_id v$ps_ver"
        for pt_id in $(manifest_sections "$ps_manifest" target); do
            if ! process_target "$pt_id" "$ps_manifest" "$ps_profile" "$ps_dir"; then
                return 1
            fi
        done
    done < "$WORKSPACE/plan/patchsets"

    if ! stage_prepare "$WORKSPACE/staging"; then
        return 1
    fi
    if ! stage_commit "$WORKSPACE/staging" "$MODPATH"; then
        return 1
    fi
    if ! update_module_prop; then
        set_error finish "failed to update module.prop"
        return 1
    fi
    return 0
}

if ! run_install; then
    fail_abort
fi

ui_msg "- ProjectUI $PROJECTUI_VERSION installed ($ACTIVE_PATCHSETS)"
ui_msg "- Reboot to apply"
stock_mount_cleanup
workspace_cleanup
INSTALL_FINISHED=1
