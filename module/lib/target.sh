# Shared target build pipeline for on-device install and fingerprint generation.

STOCK_SETUP_READY=0
TOOLCHAIN_SETUP_READY=0
FRAMEWORK_SETUP_READY=0

target_setup_stock_view() {
    [ "${STOCK_SETUP_READY:-0}" = "1" ] && return 0
    stock_mount_init "$WORKSPACE"
    if [ "${STOCK_MOUNT_ACTIVE:-0}" != "1" ]; then
        set_error stock "genuine read-only stock block-device view is unavailable"
        return 1
    fi
    STOCK_SETUP_READY=1
    return 0
}

target_setup_toolchain() {
    [ "${TOOLCHAIN_SETUP_READY:-0}" = "1" ] && return 0
    if ! toolchain_init_install; then
        return 1
    fi
    TOOLCHAIN_SETUP_READY=1
    return 0
}

target_setup_framework() {
    [ "${FRAMEWORK_SETUP_READY:-0}" = "1" ] && return 0
    if ! decode_framework_install "$WORKSPACE/framework"; then
        return 1
    fi
    FRAMEWORK_SETUP_READY=1
    return 0
}

target_label_for_kind() {
    case "$1" in
        file) printf 'mounted\n' ;;
        *) printf 'patched\n' ;;
    esac
}

target_plan_prepare() {
    tpp_id=$1
    tpp_manifest=$2
    tpp_profile=$3
    tpp_patchset_dir=$4
    tpp_kind=$5
    tpp_path=$6
    tpp_out=$7
    tpp_stage="$WORKSPACE/plan/stage"
    mkdir -p "$tpp_stage" || {
        set_error target "cannot create stage plan directory"
        return 1
    }
    printf '%s\n' "$tpp_path" > "$tpp_stage/$tpp_id.path" || return 1
    printf '%s\n' "$tpp_out" > "$tpp_stage/$tpp_id.output" || return 1
    if [ "$tpp_kind" = "file" ]; then
        tpp_mode=$(manifest_get "$tpp_manifest" "target $tpp_id" mode)
        [ -n "$tpp_mode" ] || tpp_mode=644
        printf '%s\n' "$tpp_mode" > "$tpp_stage/$tpp_id.mode" || return 1
    else
        rm -f "$tpp_stage/$tpp_id.mode"
    fi
    if ! manifest_values "$tpp_manifest" "target $tpp_id" remove > "$tpp_stage/$tpp_id.removes" 2>/dev/null; then
        set_error target "cannot read remove list for target $tpp_id"
        return 1
    fi
    printf '%s\n' "$tpp_kind" > "$tpp_stage/$tpp_id.kind" || return 1
    printf '%s\n' "$tpp_manifest" > "$tpp_stage/$tpp_id.manifest" || return 1
    printf '%s\n' "$tpp_profile" > "$tpp_stage/$tpp_id.profile" || return 1
    printf '%s\n' "$tpp_patchset_dir" > "$tpp_stage/$tpp_id.patchset_dir" || return 1
    if [ -n "${REUSE_CANDIDATE_RESULT:-}" ]; then
        printf '%s\n' "$REUSE_CANDIDATE_RESULT" > "$tpp_stage/$tpp_id.candidate" || return 1
    fi
    return 0
}

target_build_output() {
    tbo_id=$1
    tbo_manifest=$2
    tbo_profile=$3
    tbo_patchset_dir=$4
    tbo_kind=$5
    tbo_stock=$6
    tbo_out=$7
    tbo_work=$8

    mkdir -p "$tbo_work/decoded" "$tbo_work/out" "$(dirname -- "$tbo_out")" || {
        set_error "$tbo_id" "cannot create target workspace"
        return 1
    }

    if [ "$tbo_kind" = "file" ]; then
        tbo_source=$(manifest_get "$tbo_manifest" "target $tbo_id" source)
        tbo_mode=$(manifest_get "$tbo_manifest" "target $tbo_id" mode)
        [ -n "$tbo_mode" ] || tbo_mode=644
        if ! run_tool "$tbo_id-source" cp "$tbo_patchset_dir/$tbo_source" "$tbo_out"; then
            LAST_ERROR_REASON="$tbo_id: $LAST_ERROR_REASON"
            pu_log "ERROR [$LAST_ERROR_STAGE]: $LAST_ERROR_REASON"
            return 1
        fi
        chmod "$tbo_mode" "$tbo_out" 2>/dev/null || true
        return 0
    fi

    if ! decode_target "$tbo_id-decode" "$tbo_kind" "$tbo_stock" "$tbo_work/decoded" "$WORKSPACE/framework"; then
        LAST_ERROR_REASON="$tbo_id: $LAST_ERROR_REASON"
        pu_log "ERROR [$LAST_ERROR_STAGE]: $LAST_ERROR_REASON"
        return 1
    fi

    : > "$tbo_work/touched" || {
        set_error "apply-$tbo_id" "cannot initialize touched list for target $tbo_id"
        return 1
    }
    if ! manifest_values "$tbo_manifest" "target $tbo_id" patch > "$tbo_work/patches" 2>/dev/null; then
        set_error "apply-$tbo_id" "cannot read patches for target $tbo_id"
        return 1
    fi
    if [ ! -s "$tbo_work/patches" ]; then
        set_error "apply-$tbo_id" "target $tbo_id has no patches in manifest"
        return 1
    fi
    tbo_idx=0
    while IFS= read -r tbo_rel; do
        [ -n "$tbo_rel" ] || continue
        tbo_idx=$((tbo_idx + 1))
        tbo_scope=""
        if [ "$tbo_kind" = "apk" ]; then
            tbo_scope=$(patch_scope_from_rel "$tbo_rel")
        fi
        if ! apply_patch_file "$tbo_id-apply-$tbo_idx" "$tbo_work/decoded" "$tbo_patchset_dir/$tbo_rel" "$tbo_work/touched" "$tbo_scope"; then
            LAST_ERROR_REASON="$tbo_id: $LAST_ERROR_REASON"
            pu_log "ERROR [$LAST_ERROR_STAGE]: $LAST_ERROR_REASON"
            return 1
        fi
    done < "$tbo_work/patches"

    if ! rebuild_target "$tbo_id-rebuild" "$tbo_kind" "$tbo_stock" "$tbo_work/decoded" "$tbo_work/touched" "$tbo_out"; then
        LAST_ERROR_REASON="$tbo_id: $LAST_ERROR_REASON"
        pu_log "ERROR [$LAST_ERROR_STAGE]: $LAST_ERROR_REASON"
        return 1
    fi
    return 0
}

target_build_from_stock() {
    tbf_id=$1
    tbf_manifest=$2
    tbf_profile=$3
    tbf_patchset_dir=$4
    tbf_kind=$5
    tbf_path=$6
    tbf_work=$7
    tbf_out=$8
    mkdir -p "$tbf_work/decoded" "$tbf_work/out" || {
        set_error "$tbf_id" "cannot create target workspace"
        return 1
    }

    if ! target_setup_stock_view; then
        LAST_ERROR_REASON="$tbf_id: $LAST_ERROR_REASON"
        pu_log "ERROR [$LAST_ERROR_STAGE]: $LAST_ERROR_REASON"
        return 1
    fi
    # Read the genuine stock file directly from the read-only stock view
    # instead of copying it into the workspace; this saves a full APK-sized
    # duplicate for every target.
    tbf_stock=$(stock_resolve "$tbf_path") || tbf_stock=""
    if [ -z "$tbf_stock" ] || [ ! -f "$tbf_stock" ]; then
        set_error stock "stock file not found: $tbf_path"
        LAST_ERROR_REASON="$tbf_id: $LAST_ERROR_REASON"
        pu_log "ERROR [$LAST_ERROR_STAGE]: $LAST_ERROR_REASON"
        return 1
    fi

    tbf_expected=$(manifest_get "$tbf_manifest" "target $tbf_id" "sha256.$tbf_profile")
    tbf_actual=$(sha256_file "$tbf_stock")
    if [ -z "$tbf_expected" ] || [ "$tbf_actual" != "$tbf_expected" ]; then
        set_error "verify-$tbf_id" "fingerprint mismatch for $tbf_path: expected sha256=$tbf_expected, actual sha256=$tbf_actual"
        return 1
    fi

    case "$tbf_kind" in
        apk|jar)
            if ! target_setup_toolchain; then
                LAST_ERROR_REASON="$tbf_id: $LAST_ERROR_REASON"
                pu_log "ERROR [$LAST_ERROR_STAGE]: $LAST_ERROR_REASON"
                return 1
            fi
            ;;
    esac
    if [ "$tbf_kind" = "apk" ]; then
        if ! target_setup_framework; then
            LAST_ERROR_REASON="$tbf_id: $LAST_ERROR_REASON"
            pu_log "ERROR [$LAST_ERROR_STAGE]: $LAST_ERROR_REASON"
            return 1
        fi
    fi

    if ! target_build_output "$tbf_id" "$tbf_manifest" "$tbf_profile" "$tbf_patchset_dir" \
        "$tbf_kind" "$tbf_stock" "$tbf_out" "$tbf_work"; then
        return 1
    fi

    if ! target_plan_prepare "$tbf_id" "$tbf_manifest" "$tbf_profile" "$tbf_patchset_dir" \
        "$tbf_kind" "$tbf_path" "$tbf_out"; then
        return 1
    fi
    rm -rf "$tbf_work/decoded" "$tbf_work/stock" 2>/dev/null || true
    rm -f "$WORKSPACE/plan/stage/$tbf_id.reused"
    target_label_for_kind "$tbf_kind" > "$WORKSPACE/plan/stage/$tbf_id.label" || return 1
    pu_log "target: PASS $tbf_id ($tbf_kind)"
    return 0
}

target_process() {
    tp_id=$1
    tp_manifest=$2
    tp_profile=$3
    tp_patchset_dir=$4
    tp_kind=$(manifest_get "$tp_manifest" "target $tp_id" kind)
    tp_path=$(manifest_get "$tp_manifest" "target $tp_id" path)
    tp_work="$WORKSPACE/targets/$tp_id"
    tp_base=$(basename -- "$tp_path")
    tp_out="$tp_work/out/$tp_base"
    mkdir -p "$tp_work/decoded" "$tp_work/out" || {
        set_error "target-$tp_id" "cannot create target workspace"
        return 1
    }

    if target_kind_is_reusable "$tp_kind"; then
        REUSE_CANDIDATE_RESULT="not-probed"
        tp_expected=$(manifest_get "$tp_manifest" "target $tp_id" "patched-sha256.$tp_profile")
        if reuse_probe_live "$tp_path" "$tp_out" "$tp_expected"; then
            if ! target_plan_prepare "$tp_id" "$tp_manifest" "$tp_profile" "$tp_patchset_dir" \
                "$tp_kind" "$tp_path" "$tp_out"; then
                return 1
            fi
            printf 'up-to-date\n' > "$WORKSPACE/plan/stage/$tp_id.label" || return 1
            printf '%s\n' "$tp_expected" > "$WORKSPACE/plan/stage/$tp_id.reused" || return 1
            rm -rf "$tp_work/decoded" 2>/dev/null || true
            pu_log "target: PASS $tp_id ($tp_kind) up-to-date"
            printf '%s\n' "$tp_id" >> "$WORKSPACE/plan/stage/order" || return 1
            return 0
        fi
    else
        REUSE_CANDIDATE_RESULT="not-eligible"
    fi

    if ! target_build_from_stock "$tp_id" "$tp_manifest" "$tp_profile" "$tp_patchset_dir" \
        "$tp_kind" "$tp_path" "$tp_work" "$tp_out"; then
        return 1
    fi
    printf '%s\n' "$tp_id" >> "$WORKSPACE/plan/stage/order" || return 1
    return 0
}

target_rebuild_rejected() {
    trr_id=$1
    trr_stage="$WORKSPACE/plan/stage"
    trr_kind=$(cat "$trr_stage/$trr_id.kind" 2>/dev/null) || trr_kind=""
    trr_path=$(cat "$trr_stage/$trr_id.path" 2>/dev/null) || trr_path=""
    trr_output=$(cat "$trr_stage/$trr_id.output" 2>/dev/null) || trr_output=""
    trr_manifest=$(cat "$trr_stage/$trr_id.manifest" 2>/dev/null) || trr_manifest=""
    trr_profile=$(cat "$trr_stage/$trr_id.profile" 2>/dev/null) || trr_profile=""
    trr_dir=$(cat "$trr_stage/$trr_id.patchset_dir" 2>/dev/null) || trr_dir=""
    if [ -z "$trr_kind" ] || [ -z "$trr_path" ] || [ -z "$trr_output" ] || \
       [ -z "$trr_manifest" ] || [ -z "$trr_profile" ] || [ -z "$trr_dir" ]; then
        set_error "reuse-$trr_id" "missing plan metadata for staged reuse verification"
        return 1
    fi
    rm -f "$trr_stage/$trr_id.reused"
    if ! target_build_from_stock "$trr_id" "$trr_manifest" "$trr_profile" "$trr_dir" \
        "$trr_kind" "$trr_path" "$WORKSPACE/targets/$trr_id" "$trr_output"; then
        return 1
    fi
    pu_log "reuse: rebuilt $trr_id from stock after staged mismatch"
    return 0
}

target_labels_emit() {
    tle_order="$WORKSPACE/plan/stage/order"
    [ -f "$tle_order" ] || return 0
    while IFS= read -r tle_id; do
        [ -n "$tle_id" ] || continue
        tle_label=$(cat "$WORKSPACE/plan/stage/$tle_id.label" 2>/dev/null || true)
        case "$tle_label" in
            up-to-date) ui_msg "- Up to date: $tle_id" ;;
            mounted) ui_msg "- Mounted: $tle_id" ;;
            *) ui_msg "- Patched: $tle_id" ;;
        esac
    done < "$tle_order"
    return 0
}
