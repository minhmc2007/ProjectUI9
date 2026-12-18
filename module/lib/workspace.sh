# Temporary workspace lifecycle and free-space checks.

WORKSPACE=""
INSTALL_TRACE=""

workspace_check_free() {
    wcf_path=$1
    wcf_min_mb=${2:-${PROJECTUI_MIN_FREE_MB:-3072}}
    case "$wcf_min_mb" in
        ''|*[!0-9]*) wcf_min_mb=3072 ;;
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

workspace_init() {
    base=${TMPDIR:-/data/local/tmp}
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
