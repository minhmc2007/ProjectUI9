# Temporary workspace lifecycle and free-space checks.

WORKSPACE=${WORKSPACE:-}
INSTALL_TRACE=${INSTALL_TRACE:-}

workspace_check_free() {
    wcf_path=$1
    wcf_min_mb=${2:-${PROJECTUI_MIN_FREE_MB:-2048}}
    case "$wcf_min_mb" in
        ''|*[!0-9]*) wcf_min_mb=2048 ;;
    esac
    if [ ! -d "$wcf_path" ]; then
        set_error workspace "workspace base directory does not exist: $wcf_path"
        return 1
    fi
    wcf_avail_kb=$(df -Pk "$wcf_path" 2>/dev/null | awk 'NR == 2 { print $4 }')
    case "$wcf_avail_kb" in
        ''|*[!0-9]*)
            set_error workspace "unable to determine free space on $wcf_path"
            return 1
            ;;
    esac
    wcf_need_kb=$((wcf_min_mb * 1024))
    if [ "$wcf_avail_kb" -lt "$wcf_need_kb" ]; then
        wcf_avail_mb=$((wcf_avail_kb / 1024))
        set_error workspace "insufficient free space at $wcf_path: need ${wcf_min_mb} MB, have ${wcf_avail_mb} MB"
        return 1
    fi
    return 0
}

workspace_base_is_usable() {
    wbu_path=$1
    [ -d "$wbu_path" ] && [ -w "$wbu_path" ] || return 1
    wbu_probe="$wbu_path/.projectui-workspace-probe-$$"
    if : > "$wbu_probe" 2>/dev/null; then
        rm -f "$wbu_probe" 2>/dev/null || true
        return 0
    fi
    return 1
}

workspace_base_select() {
    # KernelSU exports TMPDIR=/dev/tmp, which lives on a small tmpfs. Only use
    # disk-backed locations so large APK decode trees cannot exhaust RAM.
    for wbs_path in "${PROJECTUI_WORKSPACE_BASE:-}" /data/local/tmp; do
        [ -n "$wbs_path" ] || continue
        if workspace_base_is_usable "$wbs_path"; then
            printf '%s\n' "$wbs_path"
            return 0
        fi
    done
    return 1
}

workspace_init() {
    base=${1:-}
    if [ -z "$base" ]; then
        base=$(workspace_base_select) || {
            set_error workspace "no writable workspace base directory"
            return 1
        }
    fi
    mkdir -p "$base" 2>/dev/null || {
        set_error workspace "cannot create workspace base $base"
        return 1
    }
    WORKSPACE=$(mktemp -d "$base/projectui-XXXXXX" 2>/dev/null) || WORKSPACE=""
    if [ -z "$WORKSPACE" ]; then
        WORKSPACE="$base/projectui-$$"
        mkdir -p "$WORKSPACE" || {
            set_error workspace "cannot create workspace under $base"
            return 1
        }
    fi
    chmod 700 "$WORKSPACE" 2>/dev/null || true
    mkdir -p "$WORKSPACE/logs" "$WORKSPACE/plan" "$WORKSPACE/targets" "$WORKSPACE/tools" "$WORKSPACE/framework"
    INSTALL_TRACE="$WORKSPACE/install.trace"
    return 0
}

workspace_cleanup() {
    if [ -n "${WORKSPACE:-}" ] && [ -d "$WORKSPACE" ]; then
        rm -rf "$WORKSPACE"
    fi
    WORKSPACE=""
    INSTALL_TRACE=""
}
