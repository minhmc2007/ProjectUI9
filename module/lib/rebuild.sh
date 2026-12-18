# Rebuild patched targets, repack stock containers without aapt2, and sign APKs.
#
# APK resource changes are rejected: rebuilding resources needs aapt2, which is
# not present on the target device. APK patches must only modify smali, which
# are assembled into DEX files and substituted into a copy of the stock APK.

is_smali_dir_name() {
    case "$1" in
        smali) return 0 ;;
        smali_classes*) isn=${1#smali_classes}; case "$isn" in ''|*[!0-9]*) return 1 ;; esac; [ "$isn" -ge 2 ] || return 1; return 0 ;;
        *) return 1 ;;
    esac
}

smali_dir_to_dex_entry() {
    case "$1" in
        smali) printf 'classes.dex\n' ;;
        smali_classes*) printf 'classes%s.dex\n' "${1#smali_classes}" ;;
        *) return 1 ;;
    esac
}

list_smali_dirs() {
    lsd_dir=$1
    if [ -d "$lsd_dir/smali" ]; then
        printf '%s\n' smali
    fi
    lsd_n=2
    while [ "$lsd_n" -le 64 ]; do
        if [ -d "$lsd_dir/smali_classes$lsd_n" ]; then
            printf '%s\n' "smali_classes$lsd_n"
        fi
        lsd_n=$((lsd_n + 1))
    done
}

assemble_smali_dir() {
    asd_stage=$1
    asd_dir=$2
    asd_out=$3
    rm -f "$asd_out"
    run_tool "$asd_stage" "$JAVA_CMD" $JAVA_OPTS_SMALI -cp "$SMALI_JAR" \
        com.android.tools.smali.smali.Main a -a 34 -j 2 -o "$asd_out" "$asd_dir"
}

sign_apk() {
    sa_stage=$1
    sa_unsigned=$2
    sa_outdir=$3
    sa_final=$4
    sa_dir="$WORKSPACE/tmp/$sa_stage-signed"
    rm -rf "$sa_dir"
    mkdir -p "$sa_dir"
    if ! run_tool "$sa_stage" "$JAVA_CMD" $JAVA_OPTS_SIGNER -jar "$SIGNER_JAR" \
        -a "$sa_unsigned" -o "$sa_dir" --skipZipAlign --allowResign \
        --ks "$KEYSTORE" --ksAlias "$SIGN_KEY_ALIAS" \
        --ksPass "$SIGN_KEY_PASS" --ksKeyPass "$SIGN_KEY_PASS"; then
        return 1
    fi
    sa_signed=""
    for sa_f in "$sa_dir"/*-signed.apk; do
        if [ -f "$sa_f" ]; then
            sa_signed=$sa_f
            break
        fi
    done
    if [ -z "$sa_signed" ]; then
        for sa_f in "$sa_dir"/*.apk; do
            if [ -f "$sa_f" ]; then
                sa_signed=$sa_f
                break
            fi
        done
    fi
    if [ -z "$sa_signed" ]; then
        set_error "$sa_stage" "signer did not produce a signed APK"
        return 1
    fi
    mkdir -p "$(dirname -- "$sa_final")"
    cp "$sa_signed" "$sa_final" || {
        set_error "$sa_stage" "failed to copy signed APK to $sa_final"
        return 1
    }
    return 0
}

rebuild_apk() {
    ra_stage=$1
    ra_stock=$2
    ra_decoded=$3
    ra_touched=$4
    ra_out=$5
    ra_tmp="$WORKSPACE/tmp/$ra_stage"
    rm -rf "$ra_tmp"
    mkdir -p "$ra_tmp/dex"

    if [ ! -s "$ra_touched" ]; then
        set_error "$ra_stage" "APK patch produced no changed files"
        return 1
    fi

    ra_smali_list="$ra_tmp/touched-smali"
    : > "$ra_smali_list"
    while IFS= read -r ra_path; do
        [ -n "$ra_path" ] || continue
        ra_top=${ra_path%%/*}
        if ! is_smali_dir_name "$ra_top" || [ "$ra_top" = "$ra_path" ]; then
            set_error "$ra_stage" "unsupported APK change '$ra_path': on-device APK rebuild supports smali-only patches (no aapt2 on device)"
            return 1
        fi
        if [ ! -d "$ra_decoded/$ra_top" ]; then
            set_error "$ra_stage" "patched smali directory not found after decode: $ra_top"
            return 1
        fi
        if ! grep -qx "$ra_top" "$ra_smali_list"; then
            printf '%s\n' "$ra_top" >> "$ra_smali_list"
        fi
    done < "$ra_touched"

    if [ ! -s "$ra_smali_list" ]; then
        set_error "$ra_stage" "APK patch changed no smali directories"
        return 1
    fi

    # Build Repack positional arguments.
    set -- --input "$ra_stock" --output "$ra_tmp/unsigned.apk" --remove-signatures
    while IFS= read -r ra_smali; do
        [ -n "$ra_smali" ] || continue
        ra_entry=$(smali_dir_to_dex_entry "$ra_smali")
        ra_dex="$ra_tmp/dex/$ra_entry"
        if ! assemble_smali_dir "$ra_stage-assemble-$ra_smali" "$ra_decoded/$ra_smali" "$ra_dex"; then
            set_error "$ra_stage" "smali assembly failed for $ra_smali: $LAST_ERROR_REASON" "${LAST_ERROR_COMMAND:-}" "${LAST_ERROR_EXIT:-}" "${LAST_ERROR_OUTPUT_FILE:-}"
            return 1
        fi
        set -- "$@" --replace "$ra_entry=$ra_dex"
    done < "$ra_smali_list"

    if ! run_tool "$ra_stage-repack" "$JAVA_CMD" $JAVA_OPTS_HELPER -cp "$REPACK_JAR" projectui.Repack "$@"; then
        set_error "$ra_stage" "repack failed: $LAST_ERROR_REASON" "${LAST_ERROR_COMMAND:-}" "${LAST_ERROR_EXIT:-}" "${LAST_ERROR_OUTPUT_FILE:-}"
        return 1
    fi
    if ! sign_apk "$ra_stage-sign" "$ra_tmp/unsigned.apk" "$ra_tmp" "$ra_out"; then
        return 1
    fi
    rm -rf "$ra_tmp"
    return 0
}

rebuild_jar() {
    rj_stage=$1
    rj_stock=$2
    rj_decoded=$3
    rj_touched=$4
    rj_out=$5
    rj_tmp="$WORKSPACE/tmp/$rj_stage"
    rm -rf "$rj_tmp"
    mkdir -p "$rj_tmp/dex"

    rj_list="$rj_tmp/smali-dirs"
    list_smali_dirs "$rj_decoded" > "$rj_list"
    if [ ! -s "$rj_list" ]; then
        set_error "$rj_stage" "no smali directories found in decoded jar"
        return 1
    fi

    set -- --input "$rj_stock" --output "$rj_out" --remove-signatures
    while IFS= read -r rj_smali; do
        [ -n "$rj_smali" ] || continue
        rj_entry=$(smali_dir_to_dex_entry "$rj_smali")
        rj_dex="$rj_tmp/dex/$rj_entry"
        if ! assemble_smali_dir "$rj_stage-assemble-$rj_smali" "$rj_decoded/$rj_smali" "$rj_dex"; then
            set_error "$rj_stage" "smali assembly failed for $rj_smali: $LAST_ERROR_REASON" "${LAST_ERROR_COMMAND:-}" "${LAST_ERROR_EXIT:-}" "${LAST_ERROR_OUTPUT_FILE:-}"
            return 1
        fi
        set -- "$@" --replace "$rj_entry=$rj_dex"
    done < "$rj_list"

    mkdir -p "$(dirname -- "$rj_out")"
    if ! run_tool "$rj_stage-repack" "$JAVA_CMD" $JAVA_OPTS_HELPER -cp "$REPACK_JAR" projectui.Repack "$@"; then
        set_error "$rj_stage" "jar repack failed: $LAST_ERROR_REASON" "${LAST_ERROR_COMMAND:-}" "${LAST_ERROR_EXIT:-}" "${LAST_ERROR_OUTPUT_FILE:-}"
        return 1
    fi
    rm -rf "$rj_tmp"
    return 0
}

rebuild_target() {
    rb_stage=$1
    rb_kind=$2
    rb_stock=$3
    rb_decoded=$4
    rb_touched=$5
    rb_out=$6
    mkdir -p "$(dirname -- "$rb_out")"
    case "$rb_kind" in
        xml)
            rb_base=$(basename -- "$rb_stock")
            if [ ! -f "$rb_decoded/$rb_base" ]; then
                set_error "$rb_stage" "patched XML file missing: $rb_base"
                return 1
            fi
            if ! run_tool "$rb_stage" cp "$rb_decoded/$rb_base" "$rb_out"; then
                return 1
            fi
            ;;
        apk)
            if ! rebuild_apk "$rb_stage" "$rb_stock" "$rb_decoded" "$rb_touched" "$rb_out"; then
                return 1
            fi
            ;;
        jar)
            if ! rebuild_jar "$rb_stage" "$rb_stock" "$rb_decoded" "$rb_touched" "$rb_out"; then
                return 1
            fi
            ;;
        *)
            set_error "$rb_stage" "unsupported target kind: $rb_kind"
            return 1
            ;;
    esac
    if [ ! -s "$rb_out" ]; then
        set_error "$rb_stage" "rebuilt output is missing or empty: $rb_out"
        return 1
    fi
    return 0
}
