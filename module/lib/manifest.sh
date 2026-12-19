# Manifest parsing, patch set selection, and conflict checks. Manifests are data only.

manifest_get() {
    mg_file=$1
    mg_section=$2
    mg_key=$3
    awk -v sec="$mg_section" -v key="$mg_key" '
        /^[ \t\r]*$/ || /^[ \t]*#/ { next }
        /^\[/ {
            h = $0
            sub(/\r$/, "", h)
            sub(/^[ \t]*\[/, "", h)
            sub(/\][ \t]*$/, "", h)
            sub(/^[ \t]+/, "", h)
            sub(/[ \t]+$/, "", h)
            cur = h
            next
        }
        cur == sec {
            line = $0
            sub(/\r$/, "", line)
            eq = index(line, "=")
            if (eq > 0) {
                k = substr(line, 1, eq - 1)
                gsub(/[ \t]/, "", k)
                if (k == key) {
                    v = substr(line, eq + 1)
                    sub(/^[ \t]+/, "", v)
                    sub(/[ \t]+$/, "", v)
                    print v
                    exit
                }
            }
        }
    ' "$mg_file"
}

manifest_values() {
    mv_file=$1
    mv_section=$2
    mv_key=$3
    awk -v sec="$mv_section" -v key="$mv_key" '
        /^[ \t\r]*$/ || /^[ \t]*#/ { next }
        /^\[/ {
            h = $0
            sub(/\r$/, "", h)
            sub(/^[ \t]*\[/, "", h)
            sub(/\][ \t]*$/, "", h)
            sub(/^[ \t]+/, "", h)
            sub(/[ \t]+$/, "", h)
            cur = h
            next
        }
        cur == sec {
            line = $0
            sub(/\r$/, "", line)
            eq = index(line, "=")
            if (eq > 0) {
                k = substr(line, 1, eq - 1)
                gsub(/[ \t]/, "", k)
                if (k == key) {
                    v = substr(line, eq + 1)
                    sub(/^[ \t]+/, "", v)
                    sub(/[ \t]+$/, "", v)
                    print v
                }
            }
        }
    ' "$mv_file"
}

manifest_sections() {
    ms_file=$1
    ms_kind=$2
    awk -v kind="$ms_kind" '
        /^\[/ {
            line = $0
            sub(/\r$/, "", line)
            if (line ~ ("^\\[" kind " [a-z0-9][a-z0-9-]*\\]$")) {
                sub("^\\[" kind " ", "", line)
                sub(/\]$/, "", line)
                print line
            }
        }
    ' "$ms_file"
}

manifest_profile_matches() {
    mp_file=$1
    mp_model=$2
    mp_arch=$3
    mp_oneui=$4
    mp_fp=$5
    for mp_pid in $(manifest_sections "$mp_file" profile); do
        m_model=$(manifest_get "$mp_file" "profile $mp_pid" model)
        m_arch=$(manifest_get "$mp_file" "profile $mp_pid" arch)
        m_oneui=$(manifest_get "$mp_file" "profile $mp_pid" oneui)
        m_fp=$(manifest_get "$mp_file" "profile $mp_pid" fingerprint)
        if [ "$m_model" = "$mp_model" ] && [ "$m_arch" = "$mp_arch" ] && \
           [ "$m_oneui" = "$mp_oneui" ] && [ "$m_fp" = "$mp_fp" ]; then
            printf '%s\n' "$mp_pid"
        fi
    done
}

manifest_sha_values() {
    mf_file=$1
    mf_section=$2
    awk -v sec="$mf_section" '
        /^[ \t\r]*$/ || /^[ \t]*#/ { next }
        /^\[/ {
            h = $0
            sub(/\r$/, "", h)
            sub(/^[ \t]*\[/, "", h)
            sub(/\][ \t]*$/, "", h)
            sub(/^[ \t]+/, "", h)
            sub(/[ \t]+$/, "", h)
            cur = h
            next
        }
        cur == sec {
            line = $0
            sub(/\r$/, "", line)
            eq = index(line, "=")
            if (eq > 0) {
                k = substr(line, 1, eq - 1)
                gsub(/[ \t]/, "", k)
                if (k ~ /^sha256\./) {
                    v = substr(line, eq + 1)
                    sub(/^[ \t]+/, "", v)
                    sub(/[ \t]+$/, "", v)
                    print v
                }
            }
        }
    ' "$mf_file"
}

manifest_runtime_check() {
    mrc_manifest=$1
    mrc_dir=$2
    mrc_contract=$3
    [ -f "$mrc_manifest" ] || { set_error manifest "missing manifest: $mrc_manifest"; return 1; }
    mrc_expected_id=$(basename -- "$mrc_dir")
    mrc_id=$(manifest_get "$mrc_manifest" patchset id)
    mrc_ver=$(manifest_get "$mrc_manifest" patchset version)
    mrc_desc=$(manifest_get "$mrc_manifest" patchset description)
    mrc_tc=$(manifest_get "$mrc_manifest" patchset toolchain)
    [ -n "$mrc_id" ] || { set_error manifest "manifest $mrc_manifest is missing [patchset] id"; return 1; }
    [ "$mrc_id" = "$mrc_expected_id" ] || { set_error manifest "manifest id '$mrc_id' does not match directory '$mrc_expected_id'"; return 1; }
    [ -n "$mrc_ver" ] || { set_error manifest "manifest $mrc_manifest is missing [patchset] version"; return 1; }
    [ -n "$mrc_desc" ] || { set_error manifest "manifest $mrc_manifest is missing [patchset] description"; return 1; }
    [ -n "$mrc_tc" ] || { set_error manifest "manifest $mrc_manifest is missing [patchset] toolchain"; return 1; }
    [ "$mrc_tc" = "$mrc_contract" ] || { set_error manifest "manifest $mrc_manifest toolchain '$mrc_tc' does not match module toolchain '$mrc_contract'"; return 1; }

    mrc_profiles=$(manifest_sections "$mrc_manifest" profile)
    [ -n "$mrc_profiles" ] || { set_error manifest "manifest $mrc_manifest has no profile"; return 1; }
    for mrc_p in $mrc_profiles; do
        for mrc_k in model arch oneui fingerprint; do
            mrc_v=$(manifest_get "$mrc_manifest" "profile $mrc_p" "$mrc_k")
            [ -n "$mrc_v" ] || { set_error manifest "manifest $mrc_manifest profile $mrc_p is missing $mrc_k"; return 1; }
        done
        mrc_arch=$(manifest_get "$mrc_manifest" "profile $mrc_p" arch)
        [ "$mrc_arch" = "arm64" ] || { set_error manifest "manifest $mrc_manifest profile $mrc_p arch must be arm64"; return 1; }
    done

    mrc_targets=$(manifest_sections "$mrc_manifest" target)
    [ -n "$mrc_targets" ] || { set_error manifest "manifest $mrc_manifest has no target"; return 1; }
    for mrc_t in $mrc_targets; do
        mrc_kind=$(manifest_get "$mrc_manifest" "target $mrc_t" kind)
        case "$mrc_kind" in
            xml|apk|jar|file) ;;
            *) set_error manifest "manifest $mrc_manifest target $mrc_t has invalid kind '${mrc_kind:-empty}'"; return 1 ;;
        esac
        mrc_path=$(manifest_get "$mrc_manifest" "target $mrc_t" path)
        safe_abs_path "$mrc_path" || { set_error manifest "manifest $mrc_manifest target $mrc_t has invalid path '$mrc_path'"; return 1; }
        if [ "$mrc_kind" = "file" ]; then
            mrc_source=$(manifest_get "$mrc_manifest" "target $mrc_t" source)
            if ! safe_rel_path "$mrc_source" || [ "${mrc_source%.patch}" != "$mrc_source" ]; then
                set_error manifest "manifest $mrc_manifest target $mrc_t has invalid source path '$mrc_source'"
                return 1
            fi
            if [ ! -f "$mrc_dir/$mrc_source" ]; then
                set_error manifest "manifest $mrc_manifest target $mrc_t references missing source '$mrc_source'"
                return 1
            fi
            mrc_mode=$(manifest_get "$mrc_manifest" "target $mrc_t" mode)
            if [ -n "$mrc_mode" ]; then
                case "$mrc_mode" in
                    *[!0-7]*) mrc_mode_bad=1 ;;
                    *)
                        case "${#mrc_mode}" in
                            3) mrc_mode_bad=0 ;;
                            4) case "$mrc_mode" in 0*) mrc_mode_bad=0 ;; *) mrc_mode_bad=1 ;; esac ;;
                            *) mrc_mode_bad=1 ;;
                        esac
                        ;;
                esac
                if [ "$mrc_mode_bad" != 0 ]; then
                    set_error manifest "manifest $mrc_manifest target $mrc_t has invalid mode '$mrc_mode'"
                    return 1
                fi
            fi
            manifest_values "$mrc_manifest" "target $mrc_t" patch > "$WORKSPACE/plan/.patches.$$"
            if [ -s "$WORKSPACE/plan/.patches.$$" ]; then
                rm -f "$WORKSPACE/plan/.patches.$$"
                set_error manifest "manifest $mrc_manifest file target $mrc_t must not list patch"
                return 1
            fi
            rm -f "$WORKSPACE/plan/.patches.$$"
        else
            mrc_source=$(manifest_get "$mrc_manifest" "target $mrc_t" source)
            mrc_mode=$(manifest_get "$mrc_manifest" "target $mrc_t" mode)
            if [ -n "$mrc_source" ] || [ -n "$mrc_mode" ]; then
                set_error manifest "manifest $mrc_manifest target $mrc_t allows source/mode only for kind=file"
                return 1
            fi
            manifest_values "$mrc_manifest" "target $mrc_t" patch > "$WORKSPACE/plan/.patches.$$"
            if [ ! -s "$WORKSPACE/plan/.patches.$$" ]; then
                rm -f "$WORKSPACE/plan/.patches.$$"
                set_error manifest "manifest $mrc_manifest target $mrc_t has no patch"
                return 1
            fi
            while IFS= read -r mrc_rel; do
                [ -n "$mrc_rel" ] || continue
                if ! safe_rel_path "$mrc_rel" || [ "${mrc_rel%.patch}" = "$mrc_rel" ]; then
                    rm -f "$WORKSPACE/plan/.patches.$$"
                    set_error manifest "manifest $mrc_manifest target $mrc_t has invalid patch path '$mrc_rel'"
                    return 1
                fi
                if [ "$mrc_kind" = "apk" ]; then
                    if ! patch_scope_from_rel "$mrc_rel" >/dev/null; then
                        rm -f "$WORKSPACE/plan/.patches.$$"
                        set_error manifest "manifest $mrc_manifest target $mrc_t apk patch must be under a res/ or smali/ scope directory: '$mrc_rel'"
                        return 1
                    fi
                fi
                if [ ! -f "$mrc_dir/$mrc_rel" ]; then
                    rm -f "$WORKSPACE/plan/.patches.$$"
                    set_error manifest "manifest $mrc_manifest target $mrc_t references missing patch '$mrc_rel'"
                    return 1
                fi
            done < "$WORKSPACE/plan/.patches.$$"
            rm -f "$WORKSPACE/plan/.patches.$$"
        fi

        manifest_values "$mrc_manifest" "target $mrc_t" remove > "$WORKSPACE/plan/.removes.$$"
        while IFS= read -r mrc_rm; do
            [ -n "$mrc_rm" ] || continue
            if ! safe_abs_path "$mrc_rm"; then
                rm -f "$WORKSPACE/plan/.removes.$$"
                set_error manifest "manifest $mrc_manifest target $mrc_t has invalid remove path '$mrc_rm'"
                return 1
            fi
        done < "$WORKSPACE/plan/.removes.$$"
        rm -f "$WORKSPACE/plan/.removes.$$"
    done
    return 0
}

manifest_select_patchsets() {
    msp_root=$1
    msp_model=$2
    msp_arch=$3
    msp_oneui=$4
    msp_fp=$5
    msp_contract=$6
    msp_out=$7
    : > "$msp_out"
    msp_found=0
    for msp_dir in "$msp_root"/*; do
        [ -d "$msp_dir" ] || continue
        msp_manifest="$msp_dir/manifest.conf"
        [ -f "$msp_manifest" ] || continue
        if ! manifest_runtime_check "$msp_manifest" "$msp_dir" "$msp_contract"; then
            return 1
        fi
        msp_matches=$(manifest_profile_matches "$msp_manifest" "$msp_model" "$msp_arch" "$msp_oneui" "$msp_fp")
        msp_count=$(printf '%s\n' "$msp_matches" | awk 'NF {n++} END {print n+0}')
        [ "$msp_count" -gt 0 ] || continue
        if [ "$msp_count" -gt 1 ]; then
            set_error manifest "manifest conflict: multiple matching profiles in $msp_manifest: $(printf '%s' "$msp_matches" | tr '\n' ' ')"
            return 1
        fi
        msp_profile=$msp_matches
        msp_id=$(manifest_get "$msp_manifest" patchset id)
        msp_ver=$(manifest_get "$msp_manifest" patchset version)
        if ! grep -q "^$msp_id|" "$msp_out" 2>/dev/null; then
            printf '%s|%s|%s|%s|%s\n' "$msp_id" "$msp_ver" "$msp_profile" "$msp_dir" "$msp_manifest" >> "$msp_out"
            msp_found=$((msp_found + 1))
        fi
    done
    if [ "$msp_found" -eq 0 ]; then
        set_error manifest "unsupported firmware: no patch set matches model=$msp_model oneui=$msp_oneui arch=$msp_arch fingerprint=$msp_fp"
        return 1
    fi
    # Reject duplicate target ids or paths across all selected patch sets.
    : > "$msp_out.targets"
    while IFS='|' read -r msp_id msp_ver msp_profile msp_dir msp_manifest; do
        for msp_t in $(manifest_sections "$msp_manifest" target); do
            msp_tpath=$(manifest_get "$msp_manifest" "target $msp_t" path)
            printf '%s|%s|%s|%s\n' "$msp_dir" "$msp_t" "$msp_tpath" "$msp_id" >> "$msp_out.targets"
        done
    done < "$msp_out"
    if ! awk -F'|' '
        $2 in seen_id { print "target id " $2 " is declared more than once (" seen_id[$2] ", " $1 ")"; bad=1 }
        $3 in seen_path { print "target path " $3 " is declared more than once (" seen_path[$3] ", " $1 ")"; bad=1 }
        { if (!($2 in seen_id)) seen_id[$2] = $1; if (!($3 in seen_path)) seen_path[$3] = $1 }
        END { exit bad }
    ' "$msp_out.targets" > "$msp_out.conflict"; then
        set_error manifest "manifest conflict: $(tr '\n' ' ' < "$msp_out.conflict")"
        return 1
    fi
    return 0
}
