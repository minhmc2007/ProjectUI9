# Rebuild patched targets, repack stock containers, and sign APKs.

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
    if ! run_tool "$asd_stage" "$JAVA_CMD" $JAVA_OPTS_SMALI -cp "$SMALI_JAR" \
        com.android.tools.smali.smali.Main a -a 34 -j 2 -o "$asd_out" "$asd_dir"; then
        return 1
    fi
    # smali 3.0.10 can exit 0 without writing a dex after parse/assemble errors.
    if [ ! -s "$asd_out" ]; then
        set_error "$asd_stage" "smali assembly produced no output"
        return 1
    fi
    return 0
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
    if ! mv -f "$sa_signed" "$sa_final"; then
        set_error "$sa_stage" "failed to move signed APK to $sa_final"
        return 1
    fi
    rm -rf "$sa_dir" 2>/dev/null || true
    return 0
}

publicize_framework_dir() {
    pfd_stage=$1
    pfd_src=$2
    pfd_dst=$3
    rm -rf "$pfd_dst"
    mkdir -p "$pfd_dst" || {
        set_error "$pfd_stage" "cannot create public framework directory"
        return 1
    }
    for pfd_apk in "$pfd_src"/*.apk; do
        [ -f "$pfd_apk" ] || continue
        pfd_base=$(basename -- "$pfd_apk")
        if ! run_tool "$pfd_stage" "$JAVA_CMD" $JAVA_OPTS_HELPER -cp "$REPACK_JAR:$APKTOOL_JAR" \
            projectui.PublicizeFramework "$pfd_apk" "$pfd_dst/$pfd_base"; then
            return 1
        fi
    done
    if [ ! -s "$pfd_dst/1.apk" ]; then
        set_error "$pfd_stage" "framework-res.apk is missing from $pfd_src"
        return 1
    fi
    return 0
}

prepare_resource_tree() {
    prt_stage=$1
    prt_decoded=$2
    prt_tree=$3
    prt_work=$4
    rm -rf "$prt_tree" "$prt_work"
    mkdir -p "$prt_tree" "$prt_work" || {
        set_error "$prt_stage" "cannot create resource build tree"
        return 1
    }
    if ! bb cp -a -l "$prt_decoded/res" "$prt_tree/res"; then
        set_error "$prt_stage" "failed to copy decoded resources into scratch tree"
        return 1
    fi
    for prt_entry in "$prt_decoded"/*; do
        [ -e "$prt_entry" ] || continue
        prt_base=${prt_entry##*/}
        case "$prt_base" in
            res|smali|smali_classes*) continue ;;
        esac
        if ! ln -s "$prt_entry" "$prt_tree/$prt_base"; then
            set_error "$prt_stage" "failed to link $prt_base into resource build tree"
            return 1
        fi
    done

    prt_res="$prt_tree/res"
    prt_pub="$prt_res/values/public.xml"
    if [ -f "$prt_pub" ] && grep -Fq 'name="$' "$prt_pub"; then
        prt_tmp="$prt_work/public.xml"
        if ! sed -E -e 's/name="\$\$/name="projectui_san___/g' \
                     -e 's/name="\$/name="projectui_san__/g' "$prt_pub" > "$prt_tmp"; then
            set_error "$prt_stage" "failed to sanitize public.xml resource names"
            return 1
        fi
        rm -f "$prt_pub"
        mv "$prt_tmp" "$prt_pub" || return 1
    fi

    bb find "$prt_res" -type f -name '$*' > "$prt_work/dollar-files" || {
        set_error "$prt_stage" "failed to scan resource file names"
        return 1
    }
    while IFS= read -r prt_f; do
        [ -n "$prt_f" ] || continue
        prt_dir=${prt_f%/*}
        prt_name=${prt_f##*/}
        prt_new=$(printf '%s\n' "$prt_name" | sed -E \
            -e 's/^\$\$/projectui_san___/' -e 's/^\$/projectui_san__/')
        [ "$prt_new" != "$prt_name" ] || continue
        if [ -e "$prt_dir/$prt_new" ]; then
            set_error "$prt_stage" "sanitized resource name collision: $prt_new"
            return 1
        fi
        mv "$prt_f" "$prt_dir/$prt_new" || {
            set_error "$prt_stage" "failed to rename resource file: $prt_name"
            return 1
        }
    done < "$prt_work/dollar-files"

    if bb grep -rlE '(@[A-Za-z][A-Za-z0-9_-]*/)\$' "$prt_res" > "$prt_work/dollar-refs" 2>/dev/null; then
        :
    else
        : > "$prt_work/dollar-refs"
    fi
    while IFS= read -r prt_f; do
        [ -n "$prt_f" ] || continue
        case "$prt_f" in
            *.xml) ;;
            *) continue ;;
        esac
        prt_tmp="$prt_work/ref.xml"
        rm -f "$prt_tmp"
        if ! sed -E -e 's#(@[A-Za-z][A-Za-z0-9_-]*/)\$\$#\1projectui_san___#g' \
                     -e 's#(@[A-Za-z][A-Za-z0-9_-]*/)\$#\1projectui_san__#g' \
                     "$prt_f" > "$prt_tmp"; then
            set_error "$prt_stage" "failed to sanitize dollar resource references in $prt_f"
            return 1
        fi
        rm -f "$prt_f"
        mv "$prt_tmp" "$prt_f" || return 1
    done < "$prt_work/dollar-refs"

    if bb grep -rlF '^attr-private' "$prt_res" > "$prt_work/private-attrs" 2>/dev/null; then
        :
    else
        : > "$prt_work/private-attrs"
    fi
    while IFS= read -r prt_f; do
        [ -n "$prt_f" ] || continue
        case "$prt_f" in
            *.xml) ;;
            *) continue ;;
        esac
        prt_tmp="$prt_work/attr.xml"
        rm -f "$prt_tmp"
        if ! sed -E -e 's#([?@][A-Za-z0-9_.]+:)\^attr-private/#\1attr/#g' \
                     "$prt_f" > "$prt_tmp"; then
            set_error "$prt_stage" "failed to sanitize private attribute reference in $prt_f"
            return 1
        fi
        rm -f "$prt_f"
        mv "$prt_tmp" "$prt_f" || return 1
    done < "$prt_work/private-attrs"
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
    ra_res=0
    : > "$ra_smali_list"
    while IFS= read -r ra_path; do
        [ -n "$ra_path" ] || continue
        case "$ra_path" in
            res/*)
                ra_res=1
                continue
                ;;
        esac
        ra_top=${ra_path%%/*}
        if ! is_smali_dir_name "$ra_top" || [ "$ra_top" = "$ra_path" ]; then
            set_error "$ra_stage" "unsupported APK change '$ra_path': APK patches may only modify res/ or smali* paths"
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

    if [ "$ra_res" -eq 0 ] && [ ! -s "$ra_smali_list" ]; then
        set_error "$ra_stage" "APK patch changed no res/ or smali files"
        return 1
    fi

    # Build Repack positional arguments.
    set -- --input "$ra_stock" --output "$ra_tmp/unsigned.apk" --remove-signatures
    if [ "$ra_res" -eq 1 ]; then
        if [ -z "$AAPT2_CMD" ]; then
            set_error "$ra_stage" "aapt2 is not configured for resource rebuild"
            return 1
        fi
        ra_tree="$ra_tmp/res-tree"
        ra_pub_fw="$ra_tmp/framework"
        if ! publicize_framework_dir "$ra_stage-framework" "$WORKSPACE/framework" "$ra_pub_fw"; then
            return 1
        fi
        if ! prepare_resource_tree "$ra_stage-restree" "$ra_decoded" "$ra_tree" "$ra_tmp/res-sanitize"; then
            return 1
        fi
        if ! run_tool "$ra_stage-resbuild" "$JAVA_CMD" $JAVA_OPTS_APKTOOL \
            -jar "$APKTOOL_JAR" b -f -p "$ra_pub_fw" -a "$AAPT2_CMD" \
            -o "$ra_tmp/resources.apk" "$ra_tree"; then
            set_error "$ra_stage" "resource rebuild failed: $LAST_ERROR_REASON" "${LAST_ERROR_COMMAND:-}" "${LAST_ERROR_EXIT:-}" "${LAST_ERROR_OUTPUT_FILE:-}"
            return 1
        fi
        # Only resources.apk is needed from here on.
        rm -rf "$ra_tree" "$ra_pub_fw" "$ra_tmp/res-sanitize" 2>/dev/null || true
        set -- "$@" --overlay "$ra_tmp/resources.apk"
    fi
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
    rm -f "$ra_tmp/resources.apk"
    rm -rf "$ra_tmp/dex"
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
