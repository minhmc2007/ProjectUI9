# Install failure log lifecycle. A log is only written for failed installs.

FAILURE_STAGE="${FAILURE_STAGE:-}"
FAILURE_REASON="${FAILURE_REASON:-}"
FAIL_COMMAND="${FAIL_COMMAND:-}"
FAIL_EXIT="${FAIL_EXIT:-}"
FAIL_OUTPUT_FILE="${FAIL_OUTPUT_FILE:-}"
LOG_FILE=""

log_init() {
    stamp=$(date -u +%Y%m%dT%H%M%SZ 2>/dev/null || echo 19700101T000000Z)
    for dir in /storage/emulated/0/Download /sdcard/Download /data/media/0/Download; do
        [ -d "$dir" ] || continue
        candidate="$dir/projectui-install-$stamp.log"
        if [ -e "$candidate" ]; then
            candidate="$dir/projectui-install-$stamp-$$.log"
        fi
        probe="$dir/.projectui-log-probe-$$"
        if : > "$probe" 2>/dev/null; then
            rm -f "$probe" 2>/dev/null || true
            LOG_FILE=$candidate
            return 0
        fi
    done
    fallback_dir=${TMPDIR:-/data/local/tmp}
    [ -d "$fallback_dir" ] || fallback_dir=/tmp
    fallback="$fallback_dir/projectui-install-$stamp.log"
    if probe="$fallback_dir/.projectui-log-probe-$$" && : > "$probe" 2>/dev/null; then
        rm -f "$probe" 2>/dev/null || true
        LOG_FILE=$fallback
    else
        LOG_FILE=""
    fi
}

write_install_log() {
    reason=$(sanitize_line "${FAILURE_REASON:-unknown failure}")
    stage=$(sanitize_line "${FAILURE_STAGE:-unknown}")
    [ -n "$LOG_FILE" ] || return 0
    {
        printf 'One UI Port Patcher install log\n'
        printf 'timestamp: %s\n' "$(date -u +%Y-%m-%dT%H:%M:%SZ 2>/dev/null || echo unknown)"
        printf 'projectui_version: %s\n' "${PROJECTUI_VERSION:-unknown}"
        printf 'toolchain_contract: %s\n' "${TOOLCHAIN_CONTRACT:-unknown}"
        printf 'patchset: %s\n' "${ACTIVE_PATCHSETS:-none}"
        printf 'device_manufacturer: %s\n' "${DEVICE_MANUFACTURER:-unknown}"
        printf 'device_model: %s\n' "${DEVICE_MODEL:-unknown}"
        printf 'one_ui: %s\n' "${DEVICE_ONEUI:-unknown}"
        printf 'one_ui_raw: %s\n' "${DEVICE_ONEUI_RAW:-unknown}"
        printf 'build_fingerprint: %s\n' "${DEVICE_FINGERPRINT:-unknown}"
        printf 'architecture: %s\n' "${DEVICE_ARCH:-${ARCH:-unknown}}"
        printf 'android_release: %s\n' "${DEVICE_RELEASE:-unknown}"
        printf 'android_sdk: %s\n' "${DEVICE_SDK:-unknown}"
        printf 'security_patch: %s\n' "${DEVICE_SECURITY_PATCH:-unknown}"
        printf 'kernel_su: %s\n' "${KSU_VERSION:-unknown}"
        printf 'metamodule: %s\n' "${METAMODULE_PATH:-unknown}"
        printf 'failure_stage: %s\n' "$stage"
        printf 'failure_reason: %s\n' "$reason"
        printf 'failing_command: %s\n' "$(sanitize_line "${FAIL_COMMAND:-none}")"
        printf 'exit_code: %s\n' "${FAIL_EXIT:-none}"
        printf '%s\n' '--- tool output (bounded) ---'
        if [ -n "$FAIL_OUTPUT_FILE" ] && [ -f "$FAIL_OUTPUT_FILE" ]; then
            tail -n 150 "$FAIL_OUTPUT_FILE" 2>/dev/null | cut -c 1-4000
        fi
        printf '%s\n' '--- end tool output ---'
        printf 'FAILED: %s\n' "$reason"
    } > "$LOG_FILE" 2>/dev/null || true
}
