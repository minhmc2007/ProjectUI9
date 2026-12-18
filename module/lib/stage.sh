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

stage_prepare() {
    sp_stage_root=$1
    sp_plan_dir="$WORKSPACE/plan/stage"
    rm -rf "$sp_stage_root"
    mkdir -p "$sp_stage_root"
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
        sp_target=$(cat "$sp_path_file")
        sp_out=$(cat "$sp_plan_dir/$sp_id.output" 2>/dev/null) || sp_out=""
        sp_removes="$sp_plan_dir/$sp_id.removes"
        if [ -z "$sp_target" ] || [ -z "$sp_out" ] || [ ! -s "$sp_out" ]; then
            set_error stage "missing stage metadata or output for target $sp_id"
            return 1
        fi
        sp_rel=$(stage_map_path "$sp_target") || {
            set_error stage "target $sp_id path cannot be mapped: $sp_target"
            return 1
        }
        sp_dest="$sp_stage_root/$sp_rel"
        mkdir -p "$(dirname -- "$sp_dest")" || {
            set_error stage "cannot create parent directory for $sp_target"
            return 1
        }
        if ! cp "$sp_out" "$sp_dest"; then
            set_error stage "failed to stage output for $sp_target"
            return 1
        fi
        sp_mode=644
        if [ -f "$sp_plan_dir/$sp_id.mode" ]; then
            sp_mode=$(cat "$sp_plan_dir/$sp_id.mode")
            case "$sp_mode" in
                ''|*[!0-7]*) set_error stage "invalid mode for target $sp_id: $sp_mode"; return 1 ;;
            esac
        fi
        chmod "$sp_mode" "$sp_dest" 2>/dev/null || {
            set_error stage "failed to set mode $sp_mode for $sp_target"
            return 1
        }
        if [ -f "$sp_removes" ]; then
            while IFS= read -r sp_rm; do
                [ -n "$sp_rm" ] || continue
                sp_rrel=$(stage_map_path "$sp_rm") || {
                    set_error stage "remove path for $sp_id cannot be mapped: $sp_rm"
                    return 1
                }
                sp_rdest="$sp_stage_root/$sp_rrel"
                mkdir -p "$(dirname -- "$sp_rdest")" || {
                    set_error stage "cannot create whiteout parent for $sp_rm"
                    return 1
                }
                rm -f "$sp_rdest" 2>/dev/null || true
                if ! mknod "$sp_rdest" c 0 0; then
                    set_error stage "failed to create whiteout for $sp_rm"
                    return 1
                fi
                chmod 000 "$sp_rdest" 2>/dev/null || true
            done < "$sp_removes"
        fi
        pu_log "stage: $sp_id -> $sp_rel"
    done
    if [ "$sp_found" -eq 0 ]; then
        set_error stage "no targets were staged"
        return 1
    fi
    # Directories must remain traversable.
    find "$sp_stage_root" -type d -exec chmod 755 {} + 2>/dev/null || true
    return 0
}

stage_commit() {
    sc_stage_root=$1
    sc_module=$2
    sc_new="$sc_module/system.new.$$"
    rm -rf "$sc_new"
    mkdir -p "$sc_new" || {
        set_error stage "cannot create temporary module system directory"
        return 1
    }
    if ! cp -a "$sc_stage_root/system/." "$sc_new/"; then
        rm -rf "$sc_new"
        set_error stage "failed to copy staged outputs into module"
        return 1
    fi
    rm -rf "$sc_module/system"
    if ! mv "$sc_new" "$sc_module/system"; then
        rm -rf "$sc_new" "$sc_module/system"
        set_error stage "failed to commit staged system tree into module"
        return 1
    fi
    find "$sc_module/system" -type d -exec chmod 755 {} + 2>/dev/null || true
    return 0
}
