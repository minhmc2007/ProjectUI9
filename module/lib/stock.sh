# Read genuine stock files from read-only block-device mounts so KernelSU
# magic-mount overlays and absolute symlinks cannot point at live files.

STOCK_MOUNT_ACTIVE=0
STOCK_MOUNT=""
STOCK_MOUNT_TABLE=""

stock_try_mount() {
    stm_dev=$1
    stm_fstype=$2
    stm_dir=$3
    if command -v mount >/dev/null 2>&1 && mount -t "$stm_fstype" -o ro "$stm_dev" "$stm_dir" 2>/dev/null; then
        return 0
    fi
    if bb mount -t "$stm_fstype" -o ro "$stm_dev" "$stm_dir" 2>/dev/null; then
        return 0
    fi
    if command -v mount >/dev/null 2>&1 && mount -o ro "$stm_dev" "$stm_dir" 2>/dev/null; then
        return 0
    fi
    if bb mount -o ro "$stm_dev" "$stm_dir" 2>/dev/null; then
        return 0
    fi
    return 1
}

stock_mount_supported() {
    case "$1" in
        /|/system|/system_ext|/system/system_ext|/product|/system/product|/vendor|/system/vendor|/odm|/vendor/odm)
            return 0
            ;;
    esac
    return 1
}

stock_mount_init() {
    smi_workspace=$1
    STOCK_MOUNT_ACTIVE=0
    STOCK_MOUNT="$smi_workspace/stock_view"
    STOCK_MOUNT_TABLE="$STOCK_MOUNT/mounts"
    rm -rf "$STOCK_MOUNT"
    if ! mkdir -p "$STOCK_MOUNT"; then
        STOCK_MOUNT=""
        STOCK_MOUNT_TABLE=""
        pu_log "stock: cannot create stock mount view; using live paths"
        return 0
    fi
    : > "$STOCK_MOUNT_TABLE" || {
        rm -rf "$STOCK_MOUNT"
        STOCK_MOUNT=""
        STOCK_MOUNT_TABLE=""
        return 0
    }
    smi_idx=0
    while read -r smi_src smi_target smi_fstype smi_rest; do
        case "$smi_src" in
            /dev/*) ;;
            *) continue ;;
        esac
        if ! stock_mount_supported "$smi_target"; then
            continue
        fi
        smi_idx=$((smi_idx + 1))
        smi_dir="$STOCK_MOUNT/m$smi_idx"
        if ! mkdir -p "$smi_dir"; then
            continue
        fi
        if stock_try_mount "$smi_src" "$smi_fstype" "$smi_dir"; then
            printf '%s|%s\n' "$smi_target" "$smi_dir" >> "$STOCK_MOUNT_TABLE"
            STOCK_MOUNT_ACTIVE=1
            pu_log "stock: mounted $smi_src ($smi_fstype) for $smi_target at $smi_dir"
        else
            rmdir "$smi_dir" 2>/dev/null || true
            pu_log "stock: unable to mount $smi_src ($smi_fstype) for $smi_target"
        fi
    done < /proc/mounts
    if [ "$STOCK_MOUNT_ACTIVE" != 1 ]; then
        rm -rf "$STOCK_MOUNT"
        STOCK_MOUNT=""
        STOCK_MOUNT_TABLE=""
        pu_log "stock: no partition block devices mounted; using live paths"
    fi
    return 0
}

stock_mount_cleanup() {
    if [ -n "${STOCK_MOUNT_TABLE:-}" ] && [ -f "$STOCK_MOUNT_TABLE" ]; then
        while IFS='|' read -r smc_target smc_dir; do
            [ -n "$smc_dir" ] || continue
            if command -v umount >/dev/null 2>&1; then
                umount "$smc_dir" 2>/dev/null || true
            fi
            bb umount "$smc_dir" 2>/dev/null || true
            rmdir "$smc_dir" 2>/dev/null || true
        done < "$STOCK_MOUNT_TABLE"
        rm -f "$STOCK_MOUNT_TABLE" 2>/dev/null || true
    fi
    if [ -n "${STOCK_MOUNT:-}" ] && [ -d "$STOCK_MOUNT" ]; then
        rmdir "$STOCK_MOUNT" 2>/dev/null || true
    fi
    STOCK_MOUNT_ACTIVE=0
    STOCK_MOUNT=""
    STOCK_MOUNT_TABLE=""
}

stock_mount_lookup() {
    sml_path=$1
    SM_HOST=""
    SM_MOUNT=""
    SM_BEST_LEN=-1
    if [ -z "${STOCK_MOUNT_TABLE:-}" ] || [ ! -f "$STOCK_MOUNT_TABLE" ]; then
        return 1
    fi
    while IFS='|' read -r sml_mp sml_dir; do
        [ -n "$sml_mp" ] || continue
        if [ "$sml_mp" = "/" ]; then
            sml_rel=${sml_path#/}
        else
            case "$sml_path" in
                "$sml_mp") sml_rel="" ;;
                "$sml_mp"/*) sml_rel=${sml_path#"$sml_mp"/} ;;
                *) continue ;;
            esac
        fi
        sml_len=${#sml_mp}
        if [ "$sml_len" -gt "$SM_BEST_LEN" ]; then
            SM_BEST_LEN=$sml_len
            SM_MOUNT=$sml_mp
            if [ -n "$sml_rel" ]; then
                SM_HOST="$sml_dir/$sml_rel"
            else
                SM_HOST=$sml_dir
            fi
        fi
    done < "$STOCK_MOUNT_TABLE"
    [ -n "$SM_MOUNT" ]
}

stock_resolve_path() {
    srp_path=$1
    case "$srp_path" in
        /*) ;;
        *) return 1 ;;
    esac
    srp_pending=$srp_path
    srp_resolved="/"
    srp_links=0
    while [ -n "$srp_pending" ]; do
        while :; do
            case "$srp_pending" in
                /*) srp_pending=${srp_pending#/} ;;
                *) break ;;
            esac
        done
        [ -n "$srp_pending" ] || break
        case "$srp_pending" in
            */*)
                srp_comp=${srp_pending%%/*}
                srp_rest=${srp_pending#*/}
                ;;
            *)
                srp_comp=$srp_pending
                srp_rest=""
                ;;
        esac
        srp_pending=$srp_rest
        case "$srp_comp" in
            ''|.) continue ;;
            ..)
                if [ "$srp_resolved" != "/" ]; then
                    srp_resolved=${srp_resolved%/*}
                    [ -n "$srp_resolved" ] || srp_resolved="/"
                fi
                continue
                ;;
        esac
        if [ "$srp_resolved" = "/" ]; then
            srp_next="/$srp_comp"
        else
            srp_next="$srp_resolved/$srp_comp"
        fi
        if ! stock_mount_lookup "$srp_next"; then
            return 1
        fi
        if [ -L "$SM_HOST" ]; then
            srp_links=$((srp_links + 1))
            if [ "$srp_links" -gt 40 ]; then
                return 1
            fi
            srp_target=$(readlink "$SM_HOST" 2>/dev/null) || return 1
            [ -n "$srp_target" ] || return 1
            case "$srp_target" in
                /*)
                    srp_resolved="/"
                    if [ -n "$srp_rest" ]; then
                        srp_pending="${srp_target#/}/$srp_rest"
                    else
                        srp_pending=${srp_target#/}
                    fi
                    ;;
                *)
                    if [ -n "$srp_rest" ]; then
                        srp_pending="$srp_target/$srp_rest"
                    else
                        srp_pending=$srp_target
                    fi
                    ;;
            esac
            continue
        fi
        if [ ! -e "$SM_HOST" ]; then
            return 1
        fi
        srp_resolved=$srp_next
    done
    stock_mount_lookup "$srp_resolved" || return 1
    [ -f "$SM_HOST" ] || return 1
    printf '%s\n' "$SM_HOST"
    return 0
}

stock_resolve() {
    sr_path=$1
    if [ "${STOCK_MOUNT_ACTIVE:-0}" = "1" ]; then
        stock_resolve_path "$sr_path" && return 0
        return 1
    fi
    printf '%s\n' "$sr_path"
}

stock_copy() {
    sc_path=$1
    sc_dest=$2
    sc_src=$(stock_resolve "$sc_path")
    [ -f "$sc_src" ] || {
        set_error stock "stock file not found: $sc_path"
        return 1
    }
    mkdir -p "$(dirname -- "$sc_dest")" 2>/dev/null || true
    cp "$sc_src" "$sc_dest" || {
        set_error stock "failed to copy stock file $sc_path"
        return 1
    }
    return 0
}
