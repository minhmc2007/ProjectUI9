# Read genuine stock files from the underlying root block device so KernelSU
# magic-mount overlays cannot make stock hashes appear modified.

STOCK_MOUNT_ACTIVE=0
STOCK_MOUNT=""
STOCK_MOUNT_DEVICE=""
STOCK_MOUNT_FSTYPE=""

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

stock_mount_init() {
    smi_workspace=$1
    STOCK_MOUNT_ACTIVE=0
    STOCK_MOUNT="$smi_workspace/stock_view"
    smi_line=$(awk '$2 == "/" && $1 ~ /^\/dev\// { print $1 "\t" $3; exit }' /proc/mounts 2>/dev/null)
    if [ -z "$smi_line" ]; then
        pu_log "stock: root block device not found in /proc/mounts; using live paths"
        return 0
    fi
    STOCK_MOUNT_DEVICE=$(printf '%s' "$smi_line" | cut -f1)
    STOCK_MOUNT_FSTYPE=$(printf '%s' "$smi_line" | cut -f2)
    mkdir -p "$STOCK_MOUNT" 2>/dev/null || return 0
    if stock_try_mount "$STOCK_MOUNT_DEVICE" "$STOCK_MOUNT_FSTYPE" "$STOCK_MOUNT"; then
        STOCK_MOUNT_ACTIVE=1
        pu_log "stock: mounted $STOCK_MOUNT_DEVICE ($STOCK_MOUNT_FSTYPE) read-only at $STOCK_MOUNT"
    else
        rmdir "$STOCK_MOUNT" 2>/dev/null || true
        STOCK_MOUNT=""
        pu_log "stock: unable to mount $STOCK_MOUNT_DEVICE read-only; using live paths"
    fi
    return 0
}

stock_mount_cleanup() {
    if [ "${STOCK_MOUNT_ACTIVE:-0}" = "1" ] && [ -n "${STOCK_MOUNT:-}" ]; then
        if command -v umount >/dev/null 2>&1; then
            umount "$STOCK_MOUNT" 2>/dev/null || true
        fi
        if [ -d "$STOCK_MOUNT" ]; then
            bb umount "$STOCK_MOUNT" 2>/dev/null || true
            rmdir "$STOCK_MOUNT" 2>/dev/null || true
        fi
    fi
    STOCK_MOUNT_ACTIVE=0
    STOCK_MOUNT=""
}

stock_resolve() {
    sr_path=$1
    if [ "${STOCK_MOUNT_ACTIVE:-0}" = "1" ] && [ -n "${STOCK_MOUNT:-}" ] && [ -f "$STOCK_MOUNT$sr_path" ]; then
        printf '%s\n' "$STOCK_MOUNT$sr_path"
    else
        printf '%s\n' "$sr_path"
    fi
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
