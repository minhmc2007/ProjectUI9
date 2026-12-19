# Apply unified-diff patches from a decoded target root.

PATCH_BATCH_OPT=""
PATCH_FLAGS_DETECTED=0
LAST_CONFLICT_LOCATION=""

patch_headers_safe() {
    awk '
        /^--- / {
            p = $0
            sub(/^--- /, "", p)
            sub(/\r$/, "", p)
            sub(/\t.*$/, "", p)
            if (p == "/dev/null") next
            if (p !~ /^a\//) {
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
        /^\+\+\+ / {
            p = $0
            sub(/^\+\+\+ /, "", p)
            sub(/\r$/, "", p)
            sub(/\t.*$/, "", p)
            if (p == "/dev/null") {
                print "file deletion patches are not supported"
                bad = 1
                next
            }
            if (p !~ /^b\//) {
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

patch_header_paths() {
    awk '
        /^--- / || /^\+\+\+ / {
            p = $0
            sub(/^(---|\+\+\+) /, "", p)
            sub(/\r$/, "", p)
            sub(/\t.*$/, "", p)
            if (p == "/dev/null") next
            sub(/^[ab]\//, "", p)
            if (p != "") print p
        }
    ' "$1"
}

patch_new_paths() {
    awk '
        /^--- / {
            p = $0
            sub(/^--- /, "", p)
            sub(/\r$/, "", p)
            sub(/\t.*$/, "", p)
            next_nul = (p == "/dev/null")
            next
        }
        /^\+\+\+ / && next_nul {
            p = $0
            sub(/^\+\+\+ /, "", p)
            sub(/\r$/, "", p)
            sub(/\t.*$/, "", p)
            sub(/^b\//, "", p)
            if (p != "" && p != "/dev/null") print p
            next_nul = 0
        }
    ' "$1"
}

patch_scope_allows() {
    psa_scope=$1
    psa_path=$2
    case "$psa_scope" in
        res)
            case "$psa_path" in
                res/*) return 0 ;;
                *) return 1 ;;
            esac
            ;;
        smali)
            psa_top=${psa_path%%/*}
            [ "$psa_top" != "$psa_path" ] || return 1
            is_smali_dir_name "$psa_top"
            ;;
        *)
            return 1
            ;;
    esac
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
    ap_scope=${5:-}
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

    if [ -n "$ap_scope" ]; then
        ap_bad=""
        patch_header_paths "$ap_patch" > "$WORKSPACE/plan/.scope.$$"
        while IFS= read -r ap_path; do
            [ -n "$ap_path" ] || continue
            if ! patch_scope_allows "$ap_scope" "$ap_path"; then
                ap_bad=$ap_path
                break
            fi
        done < "$WORKSPACE/plan/.scope.$$"
        rm -f "$WORKSPACE/plan/.scope.$$"
        if [ -n "$ap_bad" ]; then
            LAST_CONFLICT_LOCATION="path '$ap_bad' is outside $ap_scope scope"
            set_error "$ap_stage" "patch $(basename -- "$ap_patch") has invalid scope: $LAST_CONFLICT_LOCATION"
            return 1
        fi
    fi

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

    patch_new_paths "$ap_patch" > "$WORKSPACE/plan/.new.$$"
    while IFS= read -r ap_new; do
        [ -n "$ap_new" ] || continue
        if ! mkdir -p "$ap_dir/$(dirname -- "$ap_new")" 2>/dev/null; then
            rm -f "$WORKSPACE/plan/.new.$$"
            [ -z "$ap_tmp_patch" ] || rm -f "$ap_tmp_patch"
            set_error "$ap_stage" "cannot create parent directory for new file: $ap_new"
            return 1
        fi
    done < "$WORKSPACE/plan/.new.$$"
    rm -f "$WORKSPACE/plan/.new.$$"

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
