# Build the complete module system tree in the workspace, then commit it in one
# final move so a failed install never leaves a partial system tree.

stage_map_path() {
    case "$1" in
        /system/*) printf 'system/%s\n' "${1#/system/}" ;;
        /product/*) printf 'system/product/%s\n' "${1#/product/}" ;;
        /system_ext/*) printf 'system/system_ext/%s\n' "${1#/system_ext/}" ;;
        /vendor/*) printf 'system/vendor/%s\n' "${1#/vendor/}" ;;
        *) return 1 ;;
    esac
}

stage_target_apply() {
    sta_root=$1
    sta_id=$2
    sta_plan="$WORKSPACE/plan/stage"
    sta_target=$(cat "$sta_plan/$sta_id.path" 2>/dev/null) || sta_target=""
    sta_out=$(cat "$sta_plan/$sta_id.output" 2>/dev/null) || sta_out=""
    if [ -z "$sta_target" ] || [ -z "$sta_out" ] || [ ! -s "$sta_out" ]; then
        set_error stage "missing stage metadata or output for target $sta_id"
        return 1
    fi
    sta_rel=$(stage_map_path "$sta_target") || {
        set_error stage "target $sta_id path cannot be mapped: $sta_target"
        return 1
    }
    sta_dest="$sta_root/$sta_rel"
    mkdir -p "$(dirname -- "$sta_dest")" || {
        set_error stage "cannot create parent directory for $sta_target"
        return 1
    }
    if [ -e "$sta_dest" ] || [ -L "$sta_dest" ]; then
        if ! rm -rf "$sta_dest" 2>/dev/null; then
            set_error stage "failed to replace existing staged path for $sta_target"
            return 1
        fi
    fi
    if [ -e "$sta_dest" ] || [ -L "$sta_dest" ]; then
        set_error stage "staged destination still exists for $sta_target"
        return 1
    fi
    if ! mv -f "$sta_out" "$sta_dest"; then
        set_error stage "failed to stage output for $sta_target"
        return 1
    fi
    if [ ! -f "$sta_dest" ] || [ -L "$sta_dest" ]; then
        set_error stage "staged output for $sta_target is not a regular file"
        return 1
    fi
    sta_mode=644
    if [ -f "$sta_plan/$sta_id.mode" ]; then
        sta_mode=$(cat "$sta_plan/$sta_id.mode")
        case "$sta_mode" in
            ''|*[!0-7]*)
                set_error stage "invalid mode for target $sta_id: $sta_mode"
                return 1
                ;;
        esac
    fi
    chmod "$sta_mode" "$sta_dest" 2>/dev/null || {
        set_error stage "failed to set mode $sta_mode for $sta_target"
        return 1
    }
    if [ -f "$sta_plan/$sta_id.removes" ]; then
        while IFS= read -r sta_rm; do
            [ -n "$sta_rm" ] || continue
            sta_rrel=$(stage_map_path "$sta_rm") || {
                set_error stage "remove path for $sta_id cannot be mapped: $sta_rm"
                return 1
            }
            sta_rdest="$sta_root/$sta_rrel"
            mkdir -p "$(dirname -- "$sta_rdest")" || {
                set_error stage "cannot create whiteout parent for $sta_rm"
                return 1
            }
            if [ -e "$sta_rdest" ] || [ -L "$sta_rdest" ]; then
                if ! rm -rf "$sta_rdest" 2>/dev/null; then
                    set_error stage "failed to replace existing whiteout path for $sta_rm"
                    return 1
                fi
            fi
            if [ -e "$sta_rdest" ] || [ -L "$sta_rdest" ]; then
                set_error stage "whiteout destination still exists for $sta_rm"
                return 1
            fi
            if ! mknod "$sta_rdest" c 0 0; then
                set_error stage "failed to create whiteout for $sta_rm"
                return 1
            fi
            chmod 000 "$sta_rdest" 2>/dev/null || true
        done < "$sta_plan/$sta_id.removes"
    fi
    pu_log "stage: $sta_id -> $sta_rel"
    return 0
}

stage_prepare() {
    sp_stage_root=$1
    sp_plan_dir="$WORKSPACE/plan/stage"
    if [ -e "$sp_stage_root" ] || [ -L "$sp_stage_root" ]; then
        if ! rm -rf "$sp_stage_root" 2>/dev/null; then
            set_error stage "cannot clean staging root"
            return 1
        fi
    fi
    if [ -e "$sp_stage_root" ] || [ -L "$sp_stage_root" ]; then
        set_error stage "cannot clean staging root"
        return 1
    fi
    if ! mkdir -p "$sp_stage_root"; then
        set_error stage "cannot create staging root"
        return 1
    fi
    if [ ! -d "$sp_plan_dir" ]; then
        set_error stage "no staged targets found"
        return 1
    fi
    sp_found=0
    for sp_path_file in "$sp_plan_dir"/*.path; do
        [ -f "$sp_path_file" ] || continue
        sp_found=$((sp_found + 1))
        sp_id=${sp_path_file##*/}
        sp_id=${sp_id%.path}
        if ! stage_target_apply "$sp_stage_root" "$sp_id"; then
            return 1
        fi
    done
    if [ "$sp_found" -eq 0 ]; then
        set_error stage "no targets were staged"
        return 1
    fi
    # Directories must remain traversable.
    find "$sp_stage_root" -type d -exec chmod 755 {} + 2>/dev/null || true
    return 0
}

stage_verify_reused() {
    svr_root=$1
    svr_plan="$WORKSPACE/plan/stage"
    [ -d "$svr_plan" ] || return 0
    for svr_marker in "$svr_plan/"*.reused; do
        [ -f "$svr_marker" ] || continue
        svr_id=${svr_marker##*/}
        svr_id=${svr_id%.reused}
        svr_expected=$(cat "$svr_marker" 2>/dev/null || true)
        svr_target=$(cat "$svr_plan/$svr_id.path" 2>/dev/null || true)
        svr_rel=""
        svr_actual=""
        svr_ok=0
        if [ -n "$svr_target" ] && [ -n "$svr_expected" ]; then
            svr_rel=$(stage_map_path "$svr_target" 2>/dev/null) || svr_rel=""
        fi
        if [ -n "$svr_rel" ]; then
            svr_dest="$svr_root/$svr_rel"
            if [ -f "$svr_dest" ] && [ ! -L "$svr_dest" ] && [ -s "$svr_dest" ]; then
                svr_actual=$(sha256_file "$svr_dest" 2>/dev/null) || svr_actual=""
                if [ -n "$svr_actual" ] && [ "$svr_actual" = "$svr_expected" ]; then
                    svr_ok=1
                fi
            fi
        fi
        if [ "$svr_ok" = 1 ]; then
            continue
        fi
        pu_log "reuse: staged copy mismatch for $svr_id (expected ${svr_expected:-unknown}, actual ${svr_actual:-unreadable}); rebuilding from stock"
        if [ -e "$svr_marker" ] || [ -L "$svr_marker" ]; then
            if ! rm -f "$svr_marker" 2>/dev/null; then
                set_error stage "failed to clear reuse marker for $svr_id"
                return 1
            fi
        fi
        if [ -n "$svr_rel" ]; then
            svr_dest="$svr_root/$svr_rel"
            if [ -e "$svr_dest" ] || [ -L "$svr_dest" ]; then
                if ! rm -rf "$svr_dest" 2>/dev/null; then
                    set_error stage "failed to discard mismatched staged output for $svr_id"
                    return 1
                fi
            fi
            if [ -e "$svr_dest" ] || [ -L "$svr_dest" ]; then
                set_error stage "failed to discard mismatched staged output for $svr_id"
                return 1
            fi
        fi
        if ! target_rebuild_rejected "$svr_id"; then
            return 1
        fi
        if ! stage_target_apply "$svr_root" "$svr_id"; then
            return 1
        fi
    done
    return 0
}

stage_commit() {
    sc_stage_root=$1
    sc_module=$2
    sc_prop_new=${3:-}
    sc_new="$sc_module/system.new.$$"
    sc_old="$sc_module/system.old.$$"
    if [ ! -d "$sc_stage_root/system" ]; then
        set_error stage "staged system tree is missing"
        return 1
    fi
    if [ -e "$sc_new" ] || [ -L "$sc_new" ]; then
        if ! rm -rf "$sc_new" 2>/dev/null; then
            set_error stage "cannot clean temporary module system directory"
            return 1
        fi
    fi
    if [ -e "$sc_new" ] || [ -L "$sc_new" ]; then
        set_error stage "cannot clean temporary module system directory"
        return 1
    fi
    if ! mv "$sc_stage_root/system" "$sc_new"; then
        rm -rf "$sc_new" 2>/dev/null || true
        set_error stage "failed to move staged outputs into module"
        return 1
    fi
    if [ -e "$sc_old" ] || [ -L "$sc_old" ]; then
        if ! rm -rf "$sc_old" 2>/dev/null; then
            rm -rf "$sc_new" 2>/dev/null || true
            set_error stage "cannot clean temporary module system backup"
            return 1
        fi
    fi
    if [ -e "$sc_old" ] || [ -L "$sc_old" ]; then
        rm -rf "$sc_new" 2>/dev/null || true
        set_error stage "cannot clean temporary module system backup"
        return 1
    fi
    sc_had_old=0
    if [ -e "$sc_module/system" ] || [ -L "$sc_module/system" ]; then
        if ! mv "$sc_module/system" "$sc_old"; then
            rm -rf "$sc_new" 2>/dev/null || true
            set_error stage "failed to move existing module system tree aside"
            return 1
        fi
        sc_had_old=1
    fi
    if ! mv "$sc_new" "$sc_module/system"; then
        if [ "$sc_had_old" = 1 ]; then
            if ! mv "$sc_old" "$sc_module/system"; then
                rm -rf "$sc_new" 2>/dev/null || true
                set_error stage "failed to commit staged system tree; previous system tree retained at $sc_old"
                return 1
            fi
        fi
        rm -rf "$sc_new" 2>/dev/null || true
        set_error stage "failed to commit staged system tree into module"
        return 1
    fi
    if [ -n "$sc_prop_new" ]; then
        if ! mv "$sc_prop_new" "$sc_module/module.prop"; then
            if ! rm -rf "$sc_module/system" 2>/dev/null || \
               [ -e "$sc_module/system" ] || [ -L "$sc_module/system" ]; then
                rm -f "$sc_prop_new" 2>/dev/null || true
                set_error stage "failed to replace module.prop and roll back new system tree; previous system tree retained at $sc_old"
                return 1
            fi
            if [ "$sc_had_old" = 1 ]; then
                if ! mv "$sc_old" "$sc_module/system"; then
                    rm -f "$sc_prop_new" 2>/dev/null || true
                    set_error stage "failed to replace module.prop; previous system tree retained at $sc_old"
                    return 1
                fi
            fi
            rm -f "$sc_prop_new" 2>/dev/null || true
            set_error stage "failed to replace module.prop"
            return 1
        fi
        chmod 644 "$sc_module/module.prop" 2>/dev/null || true
    fi
    if [ "$sc_had_old" = 1 ]; then
        rm -rf "$sc_old" 2>/dev/null || true
    fi
    find "$sc_module/system" -type d -exec chmod 755 {} + 2>/dev/null || true
    return 0
}
