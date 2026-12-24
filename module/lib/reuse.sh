# Live magic-mount view candidates for reusable targets.

reuse_probe_live() {
    rpl_path=$1
    rpl_dest=$2
    rpl_expected=$3
    rpl_reason=""
    rpl_access="${REUSE_LIVE_ROOT:-}$rpl_path"
    REUSE_CANDIDATE_RESULT=""

    if [ -L "$rpl_access" ]; then
        rpl_reason="symlink"
    elif [ ! -e "$rpl_access" ]; then
        rpl_reason="missing"
    elif [ ! -f "$rpl_access" ]; then
        rpl_reason="not-regular"
    elif [ ! -r "$rpl_access" ]; then
        rpl_reason="unreadable"
    else
        if [ -e "$rpl_dest" ] || [ -L "$rpl_dest" ]; then
            if ! rm -rf "$rpl_dest" 2>/dev/null; then
                rpl_reason="copy-failed"
            fi
        fi
        if [ -n "$rpl_reason" ]; then
            :
        elif [ -e "$rpl_dest" ] || [ -L "$rpl_dest" ]; then
            rpl_reason="copy-failed"
        elif ! mkdir -p "$(dirname -- "$rpl_dest")" 2>/dev/null; then
            rpl_reason="copy-failed"
        elif ! cp "$rpl_access" "$rpl_dest" 2>/dev/null; then
            rpl_reason="copy-failed"
        elif [ -L "$rpl_dest" ] || [ ! -f "$rpl_dest" ]; then
            rpl_reason="copy-failed"
        elif [ ! -s "$rpl_dest" ]; then
            rpl_reason="empty"
        else
            rpl_actual=$(sha256_file "$rpl_dest" 2>/dev/null) || rpl_actual=""
            if [ -z "$rpl_actual" ]; then
                rpl_reason="hash-failed"
            elif [ -z "$rpl_expected" ] || [ "$rpl_actual" != "$rpl_expected" ]; then
                rpl_reason="mismatch"
            fi
        fi
    fi

    if [ -n "$rpl_reason" ]; then
        REUSE_CANDIDATE_RESULT="miss:$rpl_reason"
        pu_log "reuse: miss $rpl_path ($rpl_reason)"
        rm -rf "$rpl_dest" 2>/dev/null || true
        return 1
    fi
    REUSE_CANDIDATE_RESULT="matched"
    pu_log "reuse: matched $rpl_path"
    return 0
}
