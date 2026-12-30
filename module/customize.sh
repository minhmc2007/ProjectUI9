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
# shellcheck disable=SC1091
. "$MODPATH/lib/reuse.sh"
# shellcheck disable=SC1091
. "$MODPATH/lib/target.sh"
# shellcheck disable=SC1091
. "$MODPATH/lib/bootanim.sh"

# Boot animation helpers resolve paths for the module being installed.
BOOTANIM_MODULE_DIR=$MODPATH
BOOTANIM_RUNTIME_DIR=$MODPATH/runtime
BOOTANIM_BIN_DIR=$MODPATH/runtime/bin
BOOTANIM_STATE_DIR=$MODPATH/runtime/state
BOOTANIM_STOCK_DIR=$MODPATH/runtime/stock
BOOTANIM_MEDIA_DIR=$MODPATH/system/media
BOOTANIM_PAIR_META=$BOOTANIM_STATE_DIR/pair.meta
BOOTANIM_LAST_ID_FILE=$BOOTANIM_STATE_DIR/last_id
BOOTANIM_MAIN_FILE=$BOOTANIM_MEDIA_DIR/bootsamsung.qmg
BOOTANIM_LOOP_FILE=$BOOTANIM_MEDIA_DIR/bootsamsungloop.qmg
BOOTANIM_PREV_MODULE_DIR=${PROJECTUI_INSTALLED_MODULE_DIR:-/data/adb/modules/projectui}
# shellcheck disable=SC1091
. "$MODPATH/lib/bootanim.sh"

PROJECTUI_VERSION=$(awk -F= '$1 == "version" { sub(/^[^=]*=/, ""); print; exit }' "$MODPATH/module.prop" 2>/dev/null)
[ -n "$PROJECTUI_VERSION" ] || PROJECTUI_VERSION=unknown
TOOLCHAIN_CONTRACT=$(awk -F= '$1 == "contract" { sub(/^[^=]*=/, ""); print; exit }' "$MODPATH/tools/toolchain.lock" 2>/dev/null)
[ -n "$TOOLCHAIN_CONTRACT" ] || TOOLCHAIN_CONTRACT=unknown
ACTIVE_PATCHSETS="none"
INSTALL_FINISHED=0
LOG_WRITTEN=0

log_init

cleanup_module_prop_temp() {
    if [ -n "${UMP_TMP:-}" ]; then
        rm -f "$UMP_TMP" 2>/dev/null || true
        UMP_TMP=""
    fi
}

customize_signal() {
    set_error interrupted "install interrupted by signal"
    cleanup_module_prop_temp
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
        cleanup_module_prop_temp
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
    cleanup_module_prop_temp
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

update_module_prop_prepare() {
    ump_desc="One UI Port Patcher | ProjectUI $PROJECTUI_VERSION | $ACTIVE_PATCHSETS | success"
    UMP_TMP="$MODPATH/module.prop.new.$$"
    rm -f "$UMP_TMP" 2>/dev/null || true
    if ! awk -v desc="$ump_desc" '
        BEGIN { done = 0 }
        /^description=/ { print "description=" desc; done = 1; next }
        { print }
        END { if (!done) print "description=" desc }
    ' "$MODPATH/module.prop" > "$UMP_TMP"; then
        rm -f "$UMP_TMP" 2>/dev/null || true
        UMP_TMP=""
        return 1
    fi
    if [ ! -s "$UMP_TMP" ] || ! chmod 644 "$UMP_TMP" 2>/dev/null; then
        rm -f "$UMP_TMP" 2>/dev/null || true
        UMP_TMP=""
        return 1
    fi
    return 0
}

run_install() {
    ui_msg "- One UI Port Patcher $PROJECTUI_VERSION (toolchain $TOOLCHAIN_CONTRACT)"
    if ! device_detect; then
        return 1
    fi

    if ! ws_base=$(workspace_base_select); then
        set_error workspace "no writable workspace base directory"
        return 1
    fi
    if ! workspace_check_free "$ws_base" "${PROJECTUI_MIN_FREE_MB:-2048}"; then
        return 1
    fi
    if ! workspace_init "$ws_base"; then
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
            if ! target_process "$pt_id" "$ps_manifest" "$ps_profile" "$ps_dir"; then
                return 1
            fi
        done
    done < "$WORKSPACE/plan/patchsets"

    if ! stage_prepare "$WORKSPACE/staging"; then
        return 1
    fi
    if ! stage_verify_reused "$WORKSPACE/staging"; then
        return 1
    fi
    for ba_bin in openqmg ffmpeg ffprobe; do
        if [ -f "$BOOTANIM_BIN_DIR/$ba_bin" ]; then
            chmod 755 "$BOOTANIM_BIN_DIR/$ba_bin" 2>/dev/null || true
        fi
    done
    if ! bootanim_install_prepare "$MODPATH" "$BOOTANIM_PREV_MODULE_DIR" \
        "$WORKSPACE/bootanim-preserve"; then
        pu_log "bootanim: preservation prepare failed; previous pair not preserved"
    fi
    if ! update_module_prop_prepare; then
        set_error finish "failed to update module.prop"
        return 1
    fi
    # Rebuild tools and decoded inputs are no longer needed once staged files
    # are verified; drop them before moving staging into the module tree.
    rm -rf "$WORKSPACE/tools" "$WORKSPACE/framework" "$WORKSPACE/targets" \
        "$WORKSPACE/tmp" 2>/dev/null || true
    if ! stage_commit "$WORKSPACE/staging" "$MODPATH" "$UMP_TMP"; then
        cleanup_module_prop_temp
        return 1
    fi
    UMP_TMP=""
    if ! bootanim_install_commit "$MODPATH" "$WORKSPACE/bootanim-preserve"; then
        pu_log "bootanim: restore of preserved pair failed; module keeps stock boot"
    fi
    # Installer toolchain and patch sources are not used at runtime.
    rm -rf "$MODPATH/tools" "$MODPATH/patches" 2>/dev/null || true
    target_labels_emit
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
