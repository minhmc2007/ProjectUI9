# Apply unified-diff patches from a decoded target root.

PATCH_BATCH_OPT=""
PATCH_FLAGS_DETECTED=0
LAST_CONFLICT_LOCATION=""

patch_headers_safe() {
    awk '
        /^--- / || /^\+\+\+ / {
            p = $0
            sub(/^(---|\+\+\+) /, "", p)
            sub(/\r$/, "", p)
            sub(/\t.*$/, "", p)
            if (p !~ /^[ab]\//) {
                print "invalid header path: " p
                bad = 1
                next
            }
            if (p ~ /(^|\/)\.\.(\/|$)/) {
                print "path traversal in header: " p
                bad = 1
                next
            }
        }
        END { exit bad }
    ' "$1"
}

patch_touched_paths() {
    awk '
        /^\+\+\+ / {
            p = $0
            sub(/^\+\+\+ /, "", p)
            sub(/\r$/, "", p)
            sub(/\t.*$/, "", p)
            sub(/^b\//, "", p)
            if (p != "" && p != "/dev/null") print p
        }
    ' "$1"
}

apply_patch_file() {
    ap_stage=$1
    ap_dir=$2
    ap_patch=$3
    ap_touched=$4
    LAST_CONFLICT_LOCATION=""

    if [ ! -f "$ap_patch" ]; then
        set_error "$ap_stage" "patch file missing: $ap_patch"
        return 1
    fi
    ap_check="$WORKSPACE/plan/.header.$$"
    if ! patch_headers_safe "$ap_patch" > "$ap_check"; then
        LAST_CONFLICT_LOCATION=$(head -n 1 "$ap_check")
        rm -f "$ap_check"
        set_error "$ap_stage" "unsafe patch header in $(basename -- "$ap_patch"): $LAST_CONFLICT_LOCATION"
        return 1
    fi
    rm -f "$ap_check"

    if [ "$PATCH_FLAGS_DETECTED" -eq 0 ]; then
        if [ -n "$BUSYBOX" ]; then
            if "$BUSYBOX" patch --help 2>&1 | grep -q -- '--batch'; then
                PATCH_BATCH_OPT="--batch"
            else
                PATCH_BATCH_OPT=""
            fi
        else
            if patch --help 2>&1 | grep -q -- '--batch'; then
                PATCH_BATCH_OPT="--batch"
            else
                PATCH_BATCH_OPT=""
            fi
        fi
        PATCH_FLAGS_DETECTED=1
    fi

    ap_in_patch=$ap_patch
    ap_tmp_patch=""
    if [ -n "$BUSYBOX" ] && grep -q '^\\ No newline at end of file$' "$ap_patch"; then
        ap_tmp_patch="$WORKSPACE/plan/.busybox-patch.$$"
        if ! awk '!/^\\ No newline at end of file$/' "$ap_patch" > "$ap_tmp_patch"; then
            rm -f "$ap_tmp_patch"
            set_error "$ap_stage" "cannot prepare BusyBox patch for $(basename -- "$ap_patch")"
            return 1
        fi
        ap_in_patch=$ap_tmp_patch
    fi

    if [ -n "$BUSYBOX" ]; then
        run_tool "$ap_stage-dry" sh -c 'cd "$1" || exit 125; bb=$2; shift 2; exec "$bb" patch "$@"' sh "$ap_dir" "$BUSYBOX" -p1 $PATCH_BATCH_OPT --dry-run -i "$ap_in_patch"
        ap_dry_rc=$?
    else
        run_tool "$ap_stage-dry" sh -c 'cd "$1" || exit 125; shift; exec "$@"' sh "$ap_dir" \
            patch -p1 $PATCH_BATCH_OPT --dry-run -i "$ap_patch"
        ap_dry_rc=$?
    fi
    if [ "$ap_dry_rc" -ne 0 ]; then
        ap_drylog="$WORKSPACE/logs/$ap_stage-dry.log"
        if [ -f "$ap_drylog" ]; then
            LAST_CONFLICT_LOCATION=$(awk '
                /Hunk #[0-9]+.*(FAILED|succeeded)/ { print; exit }
                /can.t find file|malformed patch|only garbage|No file to patch|previously applied/ { print; exit }
            ' "$ap_drylog" | head -n 1)
            if [ -z "$LAST_CONFLICT_LOCATION" ]; then
                LAST_CONFLICT_LOCATION=$(tail -n 3 "$ap_drylog" | tr '\n' ' ')
            fi
        fi
        [ -n "$LAST_CONFLICT_LOCATION" ] || LAST_CONFLICT_LOCATION="patch dry-run failed"
        LAST_CONFLICT_LOCATION=$(sanitize_line "$LAST_CONFLICT_LOCATION")
        set_error "$ap_stage" "patch $(basename -- "$ap_patch") did not apply: $LAST_CONFLICT_LOCATION" \
            "${LAST_ERROR_COMMAND:-patch}" "${LAST_ERROR_EXIT:-1}" "${LAST_ERROR_OUTPUT_FILE:-$ap_drylog}"
        [ -z "$ap_tmp_patch" ] || rm -f "$ap_tmp_patch"
        return 1
    fi

    if [ -n "$BUSYBOX" ]; then
        run_tool "$ap_stage" sh -c 'cd "$1" || exit 125; bb=$2; shift 2; exec "$bb" patch "$@"' sh "$ap_dir" "$BUSYBOX" -p1 $PATCH_BATCH_OPT -i "$ap_in_patch"
        ap_rc=$?
    else
        run_tool "$ap_stage" sh -c 'cd "$1" || exit 125; shift; exec "$@"' sh "$ap_dir" \
            patch -p1 $PATCH_BATCH_OPT -i "$ap_patch"
        ap_rc=$?
    fi
    if [ "$ap_rc" -ne 0 ]; then
        LAST_CONFLICT_LOCATION=$(tail -n 3 "$WORKSPACE/logs/$ap_stage.log" 2>/dev/null | tr '\n' ' ')
        [ -n "$LAST_CONFLICT_LOCATION" ] || LAST_CONFLICT_LOCATION="patch application failed"
        LAST_CONFLICT_LOCATION=$(sanitize_line "$LAST_CONFLICT_LOCATION")
        set_error "$ap_stage" "patch $(basename -- "$ap_patch") did not apply: $LAST_CONFLICT_LOCATION" \
            "${LAST_ERROR_COMMAND:-patch}" "${LAST_ERROR_EXIT:-1}" "${LAST_ERROR_OUTPUT_FILE:-}"
        [ -z "$ap_tmp_patch" ] || rm -f "$ap_tmp_patch"
        return 1
    fi
    [ -z "$ap_tmp_patch" ] || rm -f "$ap_tmp_patch"
    patch_touched_paths "$ap_patch" >> "$ap_touched"
    return 0
}
