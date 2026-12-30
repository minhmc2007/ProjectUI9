#!/system/bin/sh
# Start the event-driven root watcher for Custom bootanimation requests.
MODDIR=${0%/*}
[ -n "$MODDIR" ] || MODDIR=.
[ "$MODDIR" = "$0" ] && MODDIR=.

# Keep the helper optional: boot must stay usable even if runtime files are
# missing or damaged after a partial update.
if [ -f "$MODDIR/lib/bootanim.sh" ]; then
    # shellcheck disable=SC1091
    . "$MODDIR/lib/bootanim.sh"
    bootanim_ensure_dirs >/dev/null 2>&1 || true
    bootanim_cleanup_stale >/dev/null 2>&1 || true
fi

REQ_DIR=${BOOTANIM_REQUEST_DIR:-/data/user_de/0/com.android.settings/files/projectui-bootanim}
STATE_DIR=${BOOTANIM_STATE_DIR:-$MODDIR/runtime/state}
mkdir -p "$REQ_DIR/preview" "$REQ_DIR/work" "$STATE_DIR" 2>/dev/null || true
chown 1000:1000 "$REQ_DIR" "$REQ_DIR/preview" 2>/dev/null || true
chmod 700 "$REQ_DIR" "$REQ_DIR/preview" 2>/dev/null || true
chcon u:object_r:system_app_data_file:s0 "$REQ_DIR" "$REQ_DIR/preview" 2>/dev/null || true
chown 0:0 "$REQ_DIR/work" 2>/dev/null || true
chmod 700 "$REQ_DIR/work" 2>/dev/null || true

WORKER="$MODDIR/runtime/lib/bootanim-worker.sh"
[ -f "$WORKER" ] || exit 0
chmod 755 "$WORKER" 2>/dev/null || true

# Block on inotify events for request atomic rename (moved_to), create/write,
# and close-write. The worker filters for the atomic "request" filename and
# takes the mutation lock only while a request is being processed.
if command -v inotifyd >/dev/null 2>&1; then
    old_pid=$(cat "$STATE_DIR/watcher.pid" 2>/dev/null || true)
    case "$old_pid" in
        ''|*[!0-9]*) ;;
        *)
            if [ -r "/proc/$old_pid/cmdline" ] && \
               tr '\0' ' ' < "/proc/$old_pid/cmdline" 2>/dev/null | \
               grep -q "inotifyd $WORKER $REQ_DIR"; then
                kill "$old_pid" 2>/dev/null || true
            fi
            ;;
    esac
    if command -v setsid >/dev/null 2>&1; then
        setsid sh -c 'printf "%s\n" "$$" > "$1" 2>/dev/null || true; shift; exec inotifyd "$@"' \
            sh "$STATE_DIR/watcher.pid" "$WORKER" "$REQ_DIR:nmwy" \
            </dev/null >/dev/null 2>&1 &
    else
        sh -c 'printf "%s\n" "$$" > "$1" 2>/dev/null || true; shift; exec inotifyd "$@"' \
            sh "$STATE_DIR/watcher.pid" "$WORKER" "$REQ_DIR:nmwy" \
            </dev/null >/dev/null 2>&1 &
    fi
fi
exit 0
