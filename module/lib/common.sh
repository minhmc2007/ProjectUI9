# Shared helpers for install (BusyBox ash) and validation (host POSIX sh).

BUSYBOX=""
if command -v busybox >/dev/null 2>&1; then
    BUSYBOX=$(command -v busybox)
elif [ -x /data/adb/ksu/bin/busybox ]; then
    BUSYBOX=/data/adb/ksu/bin/busybox
fi

bb() {
    if [ -n "$BUSYBOX" ]; then
        "$BUSYBOX" "$@"
    else
        "$@"
    fi
}

ui_msg() {
    if command -v ui_print >/dev/null 2>&1; then
        ui_print "$*"
    else
        printf '%s\n' "$*"
    fi
}

pu_log() {
    if [ -n "${INSTALL_TRACE:-}" ]; then
        printf '%s\n' "$*" >> "$INSTALL_TRACE" 2>/dev/null || true
    fi
}

sanitize_line() {
    printf '%s' "$*" | tr '\r\n' '  '
}

sha256_file() {
    sha256sum "$1" | awk '{print $1}'
}

set_error() {
    # stage, reason, optional command/exit/output file
    LAST_ERROR_STAGE=$1
    LAST_ERROR_REASON=$(sanitize_line "$2")
    LAST_ERROR_COMMAND=""
    LAST_ERROR_EXIT=""
    LAST_ERROR_OUTPUT_FILE=""
    FAILURE_STAGE=$1
    FAILURE_REASON=$LAST_ERROR_REASON
    if [ "$#" -ge 3 ]; then LAST_ERROR_COMMAND=$3; FAIL_COMMAND=$3; fi
    if [ "$#" -ge 4 ]; then LAST_ERROR_EXIT=$4; FAIL_EXIT=$4; fi
    if [ "$#" -ge 5 ]; then LAST_ERROR_OUTPUT_FILE=$5; FAIL_OUTPUT_FILE=$5; fi
    pu_log "ERROR [$1]: $LAST_ERROR_REASON"
}

format_command() {
    fc_out=""
    for fc_arg in "$@"; do
        if [ -n "$fc_out" ]; then
            fc_out="$fc_out "
        fi
        fc_out="$fc_out$fc_arg"
    done
    printf '%s' "$fc_out"
}

run_tool() {
    rt_stage=$1
    shift
    rt_cmd=$(format_command "$@")
    pu_log "[$rt_stage] $rt_cmd"
    if [ -n "${WORKSPACE:-}" ] && [ -d "$WORKSPACE/logs" ]; then
        rt_log="$WORKSPACE/logs/$rt_stage.log"
        {
            printf '\n$ %s\n' "$rt_cmd"
            "$@"
        } >> "$rt_log" 2>&1
        rt_rc=$?
        if [ "$rt_rc" -ne 0 ]; then
            set_error "$rt_stage" "$rt_stage failed (exit $rt_rc)" "$rt_cmd" "$rt_rc" "$rt_log"
            return "$rt_rc"
        fi
        return 0
    fi
    "$@" >&2
    rt_rc=$?
    if [ "$rt_rc" -ne 0 ]; then
        set_error "$rt_stage" "$rt_stage failed (exit $rt_rc)" "$rt_cmd" "$rt_rc" ""
        return "$rt_rc"
    fi
    return 0
}

run_tool_append_note() {
    # Append a diagnostic note to the current stage log.
    if [ -n "${WORKSPACE:-}" ] && [ -f "$WORKSPACE/logs/$1.log" ]; then
        shift
        printf '%s\n' "$*" >> "$WORKSPACE/logs/$1.log"
    fi
}

is_hex64() {
    case "$1" in
        *[!0-9a-f]*|'') return 1 ;;
    esac
    [ "${#1}" -eq 64 ]
}

safe_rel_path() {
    p=$1
    [ -n "$p" ] || return 1
    case "$p" in
        /*|../*|*/../*|*/..|..) return 1 ;;
    esac
    return 0
}

safe_abs_path() {
    p=$1
    [ -n "$p" ] || return 1
    case "$p" in
        /system/*|/product/*|/system_ext/*|/vendor/*) ;;
        *) return 1 ;;
    esac
    case "$p" in
        */|*/../*|*/..) return 1 ;;
    esac
    return 0
}

is_smali_dir_name() {
    case "$1" in
        smali) return 0 ;;
        smali_classes*) isn=${1#smali_classes}; case "$isn" in ''|*[!0-9]*) return 1 ;; esac; [ "$isn" -ge 2 ] || return 1; return 0 ;;
        *) return 1 ;;
    esac
}

patch_scope_from_rel() {
    psr_rel=$1
    case "$psr_rel" in
        */*/*) ;;
        *) return 1 ;;
    esac
    psr_rest=${psr_rel#*/}
    psr_scope=${psr_rest%%/*}
    case "$psr_scope" in
        res|smali) printf '%s\n' "$psr_scope"; return 0 ;;
    esac
    return 1
}

target_kind_is_reusable() {
    case "$1" in
        apk|jar|file) return 0 ;;
    esac
    return 1
}
