# Toolchain setup for on-device install and host validation.

SIGN_KEY_ALIAS=projectui
SIGN_KEY_PASS=projectui

JAVA_CMD=""
JAVA_OPTS_APKTOOL=""
JAVA_OPTS_SMALI=""
JAVA_OPTS_BAKSMALI=""
JAVA_OPTS_HELPER=""
JAVA_OPTS_SIGNER=""
APKTOOL_JAR=""
SMALI_JAR=""
BAKSMALI_JAR=""
REPACK_JAR=""
SIGNER_JAR=""
KEYSTORE=""
AAPT2_CMD=""

toolchain_init_install() {
    tii_tools="$MODPATH/tools"
    for tii_f in jre.tar.xz apktool.jar aapt2 aapt2libs.tar.gz smali.jar baksmali.jar signer.jar helper.jar jre_untag.so testkey.jks; do
        if [ ! -f "$tii_tools/$tii_f" ]; then
            set_error toolchain "module toolchain is missing tools/$tii_f"
            return 1
        fi
    done
    JAVA_CMD=""
    JAVA_OPTS_APKTOOL="-Xmx2g"
    JAVA_OPTS_SMALI="-Xmx1536m"
    JAVA_OPTS_BAKSMALI="-Xmx1536m"
    JAVA_OPTS_HELPER="-Xmx1g"
    JAVA_OPTS_SIGNER="-Xmx1g"
    APKTOOL_JAR="$tii_tools/apktool.jar"
    SMALI_JAR="$tii_tools/smali.jar"
    BAKSMALI_JAR="$tii_tools/baksmali.jar"
    REPACK_JAR="$tii_tools/helper.jar"
    SIGNER_JAR="$tii_tools/signer.jar"
    KEYSTORE="$tii_tools/testkey.jks"

    tii_jre="$WORKSPACE/tools/jre"
    tii_log="$WORKSPACE/logs/toolchain-extract.log"
    mkdir -p "$tii_jre" "$WORKSPACE/tools"
    pu_log "[toolchain] extracting tools/jre.tar.xz"
    if ! bb xz -dc "$tii_tools/jre.tar.xz" > "$WORKSPACE/tools/jre.tar" 2>> "$tii_log"; then
        set_error toolchain "failed to decompress tools/jre.tar.xz (exit $?)" "xz -dc tools/jre.tar.xz" "?" "$tii_log"
        return 1
    fi
    if ! bb tar -xf "$WORKSPACE/tools/jre.tar" -C "$tii_jre" 2>> "$tii_log"; then
        set_error toolchain "failed to extract Java runtime archive" "tar -xf jre.tar -C jre" "?" "$tii_log"
        rm -f "$WORKSPACE/tools/jre.tar"
        return 1
    fi
    rm -f "$WORKSPACE/tools/jre.tar"

    if [ -x "$tii_jre/java-8-openjdk/bin/java" ]; then
        tii_java="$tii_jre/java-8-openjdk/bin/java"
        tii_lib="$tii_jre/java-8-openjdk/lib/aarch64"
    elif [ -x "$tii_jre/bin/java" ]; then
        tii_java="$tii_jre/bin/java"
        tii_lib="$tii_jre/lib/aarch64"
    else
        set_error toolchain "Java runtime not found after extracting tools/jre.tar.xz"
        return 1
    fi
    tii_wrapper="$WORKSPACE/tools/java"
    {
        printf '%s\n' '#!/system/bin/sh'
        printf 'export LD_LIBRARY_PATH="%s/jli:%s:%s/server${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"\n' "$tii_lib" "$tii_lib" "$tii_lib"
        printf 'export LD_PRELOAD="%s/jre_untag.so${LD_PRELOAD:+:$LD_PRELOAD}"\n' "$tii_tools"
        printf 'exec "%s" "$@"\n' "$tii_java"
    } > "$tii_wrapper"
    chmod 755 "$tii_wrapper" 2>/dev/null || true
    JAVA_CMD="$tii_wrapper"
    if ! run_tool toolchain-java "$JAVA_CMD" -version; then
        set_error toolchain "on-device Java runtime failed to start: $LAST_ERROR_REASON" "$LAST_ERROR_COMMAND" "$LAST_ERROR_EXIT" "$LAST_ERROR_OUTPUT_FILE"
        return 1
    fi

    tii_aapt2="$WORKSPACE/tools/aapt2"
    tii_aapt2_dir="$WORKSPACE/tools/aapt2-libs"
    tii_aapt2_wrapper="$WORKSPACE/tools/aapt2-wrapper"
    if ! cp "$tii_tools/aapt2" "$tii_aapt2"; then
        set_error toolchain "failed to copy tools/aapt2 into workspace"
        return 1
    fi
    chmod 755 "$tii_aapt2" 2>/dev/null || true
    if ! bb tar -xzf "$tii_tools/aapt2libs.tar.gz" -C "$WORKSPACE/tools" 2>> "$tii_log"; then
        set_error toolchain "failed to extract tools/aapt2libs.tar.gz" "tar -xzf aapt2libs.tar.gz" "?" "$tii_log"
        return 1
    fi
    if [ ! -d "$tii_aapt2_dir" ]; then
        set_error toolchain "aapt2 runtime libraries directory missing after extraction"
        return 1
    fi
    {
        printf '%s\n' '#!/system/bin/sh'
        printf 'export LD_LIBRARY_PATH="%s${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"\n' "$tii_aapt2_dir"
        printf 'exec "%s" "$@"\n' "$tii_aapt2"
    } > "$tii_aapt2_wrapper"
    chmod 755 "$tii_aapt2_wrapper" 2>/dev/null || true
    AAPT2_CMD="$tii_aapt2_wrapper"
    if ! run_tool toolchain-aapt2 "$AAPT2_CMD" version; then
        set_error toolchain "on-device aapt2 failed to start: $LAST_ERROR_REASON" "$LAST_ERROR_COMMAND" "$LAST_ERROR_EXIT" "$LAST_ERROR_OUTPUT_FILE"
        return 1
    fi
    return 0
}

toolchain_init_host() {
    tih_root=$1
    tih_tools="$tih_root/build/toolchain"
    for tih_f in apktool.jar smali.jar baksmali.jar helper.jar; do
        if [ ! -f "$tih_tools/$tih_f" ]; then
            set_error toolchain "host toolchain is missing build/toolchain/$tih_f (run make tools)"
            return 1
        fi
    done
    JAVA_CMD=${HOST_JAVA:-java}
    JAVA_OPTS_APKTOOL=""
    JAVA_OPTS_SMALI=""
    JAVA_OPTS_BAKSMALI=""
    JAVA_OPTS_HELPER=""
    JAVA_OPTS_SIGNER=""
    APKTOOL_JAR="$tih_tools/apktool.jar"
    SMALI_JAR="$tih_tools/smali.jar"
    BAKSMALI_JAR="$tih_tools/baksmali.jar"
    REPACK_JAR="$tih_tools/helper.jar"
    SIGNER_JAR="$tih_tools/signer.jar"
    KEYSTORE="$tih_root/keys/testkey.jks"
    if [ -n "${HOST_AAPT2:-}" ]; then
        AAPT2_CMD="$HOST_AAPT2"
    elif command -v aapt2 >/dev/null 2>&1; then
        AAPT2_CMD=$(command -v aapt2)
    else
        AAPT2_CMD="aapt2"
    fi
    if ! command -v "$JAVA_CMD" >/dev/null 2>&1; then
        set_error toolchain "host Java command not found: $JAVA_CMD"
        return 1
    fi
    return 0
}

toolchain_pinned_verify_sha() {
    tpv_file=$1
    tpv_key=$2
    tpv_lock=$3
    tpv_expected=$(awk -F= -v key="$tpv_key" '$1 == key { sub(/^[^=]*=/, ""); print; exit }' "$tpv_lock")
    if [ -z "$tpv_expected" ]; then
        set_error toolchain "toolchain.lock is missing $tpv_key"
        return 1
    fi
    tpv_actual=$(sha256_file "$tpv_file" 2>/dev/null || true)
    if [ "$tpv_actual" != "$tpv_expected" ]; then
        set_error toolchain "pinned $tpv_file checksum mismatch: expected $tpv_expected, got ${tpv_actual:-missing}"
        return 1
    fi
    return 0
}

toolchain_pinned_runtime_resolve() {
    tprr_path=$1
    tprr_root=$2
    tprr_links=0
    while [ -L "$tprr_path" ]; do
        tprr_links=$((tprr_links + 1))
        [ "$tprr_links" -le 40 ] || return 1
        tprr_raw=$(readlink "$tprr_path" 2>/dev/null) || return 1
        [ -n "$tprr_raw" ] || return 1
        case "$tprr_raw" in
            /*)
                if [ -n "$tprr_root" ] && [ -e "$tprr_root$tprr_raw" ]; then
                    tprr_path="$tprr_root$tprr_raw"
                elif [ -e "$tprr_raw" ]; then
                    tprr_path=$tprr_raw
                else
                    return 1
                fi
                ;;
            *)
                tprr_path="$(dirname -- "$tprr_path")/$tprr_raw"
                ;;
        esac
    done
    [ -f "$tprr_path" ] && [ -s "$tprr_path" ] || return 1
    printf '%s\n' "$tprr_path"
}

toolchain_pinned_android_runtime() {
    if [ -n "${TPR_LINKER:-}" ] && [ -d "${TPR_LIBS:-}" ]; then
        return 0
    fi
    tpr_linker=""
    for tpr_c in /proc/1/root/apex/com.android.runtime/bin/linker64 \
        /apex/com.android.runtime/bin/linker64 \
        /system/bin/linker64; do
        if [ -f "$tpr_c" ] && [ -x "$tpr_c" ]; then
            tpr_linker=$tpr_c
            break
        fi
    done
    [ -n "$tpr_linker" ] || return 1
    tpr_root=""
    case "$tpr_linker" in
        /proc/1/root/*) tpr_root=/proc/1/root ;;
    esac
    tpr_apex=${tpr_linker%/bin/linker64}
    tpr_libdirs=""
    for tpr_d in "$tpr_apex/lib64/bionic" "$tpr_apex/lib64" \
        "${tpr_root}/system/lib64" "${tpr_root}/system/lib64/bootstrap"; do
        [ -d "$tpr_d" ] || continue
        case " $tpr_libdirs " in
            *" $tpr_d "*) ;;
            *) tpr_libdirs="$tpr_libdirs $tpr_d" ;;
        esac
    done
    tpr_farm="$WORKSPACE/tools/pinned-android-libs"
    rm -rf "$tpr_farm"
    mkdir -p "$tpr_farm" || return 1
    for tpr_d in $tpr_libdirs; do
        for tpr_f in "$tpr_d"/*; do
            [ -e "$tpr_f" ] || [ -L "$tpr_f" ] || continue
            [ -d "$tpr_f" ] && [ ! -L "$tpr_f" ] && continue
            tpr_base=${tpr_f##*/}
            if [ -e "$tpr_farm/$tpr_base" ] || [ -L "$tpr_farm/$tpr_base" ]; then
                continue
            fi
            if ! tpr_real=$(toolchain_pinned_runtime_resolve "$tpr_f" "$tpr_root"); then
                continue
            fi
            ln -s "$tpr_real" "$tpr_farm/$tpr_base" 2>/dev/null || true
        done
    done
    if [ ! -e "$tpr_farm/libc.so" ] || [ ! -e "$tpr_farm/libdl.so" ] || [ ! -e "$tpr_farm/libm.so" ]; then
        rm -rf "$tpr_farm"
        return 1
    fi
    TPR_LINKER=$tpr_linker
    TPR_LIBS=$tpr_farm
    return 0
}

toolchain_pinned_java_wrapper() {
    tpjw_wrapper=$1
    tpjw_java=$2
    tpjw_lib=$3
    tpjw_preload=$4
    tpjw_linker=$5
    tpjw_libs=$6
    {
        printf '%s\n' '#!/bin/sh'
        if [ -n "$tpjw_linker" ]; then
            printf 'export LD_LIBRARY_PATH="%s/jli:%s:%s/server:%s${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"\n' \
                "$tpjw_lib" "$tpjw_lib" "$tpjw_lib" "$tpjw_libs"
            printf 'export LD_PRELOAD="%s${LD_PRELOAD:+:$LD_PRELOAD}"\n' "$tpjw_preload"
            printf 'exec "%s" "%s" "$@"\n' "$tpjw_linker" "$tpjw_java"
        else
            printf 'export LD_LIBRARY_PATH="%s/jli:%s:%s/server${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"\n' \
                "$tpjw_lib" "$tpjw_lib" "$tpjw_lib"
            printf 'export LD_PRELOAD="%s${LD_PRELOAD:+:$LD_PRELOAD}"\n' "$tpjw_preload"
            printf 'exec "%s" "$@"\n' "$tpjw_java"
        fi
    } > "$tpjw_wrapper"
    chmod 755 "$tpjw_wrapper" 2>/dev/null || true
}

toolchain_pinned_aapt2_wrapper() {
    tpaw_wrapper=$1
    tpaw_aapt2=$2
    tpaw_libs=$3
    tpaw_linker=$4
    tpaw_android_libs=$5
    {
        printf '%s\n' '#!/bin/sh'
        if [ -n "$tpaw_linker" ]; then
            printf 'export LD_LIBRARY_PATH="%s:%s${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"\n' "$tpaw_libs" "$tpaw_android_libs"
            printf 'tpaw_err="${TMPDIR:-/tmp}/projectui-aapt2.$$.err"\n'
            printf '"%s" "%s" "$@" 2>"$tpaw_err"\n' "$tpaw_linker" "$tpaw_aapt2"
            printf 'tpaw_rc=$?\n'
            printf 'if [ -s "$tpaw_err" ]; then\n'
            printf '    while IFS= read -r tpaw_line || [ -n "$tpaw_line" ]; do\n'
            printf '        case "$tpaw_line" in\n'
            printf '            %s) ;;\n' "'WARNING: linker: Warning: failed to find generated linker configuration from \"/linkerconfig/ld.config.txt\"'"
            printf '            *) printf "%%s\\n" "$tpaw_line" >&2 ;;\n'
            printf '        esac\n'
            printf '    done < "$tpaw_err"\n'
            printf 'fi\n'
            printf 'rm -f "$tpaw_err"\n'
            printf 'exit "$tpaw_rc"\n'
        else
            printf 'export LD_LIBRARY_PATH="%s${LD_LIBRARY_PATH:+:$LD_LIBRARY_PATH}"\n' "$tpaw_libs"
            printf 'exec "%s" "$@"\n' "$tpaw_aapt2"
        fi
    } > "$tpaw_wrapper"
    chmod 755 "$tpaw_wrapper" 2>/dev/null || true
}

toolchain_init_pinned() {
    tip_root=$1
    pin_machine=$(uname -m 2>/dev/null || echo unknown)
    case "$pin_machine" in
        aarch64|arm64) ;;
        *)
            set_error toolchain "pinned fingerprint toolchain requires arm64 execution host (machine=$pin_machine)"
            return 1
            ;;
    esac
    tip_tools="$tip_root/build/toolchain"
    tip_lock="$tip_root/toolchain.lock"
    for tip_f in jre.tar.xz apktool.jar aapt2 aapt2libs.tar.gz smali.jar baksmali.jar signer.jar helper.jar jre_untag.so; do
        if [ ! -f "$tip_tools/$tip_f" ]; then
            set_error toolchain "pinned toolchain is missing build/toolchain/$tip_f (run make tools)"
            return 1
        fi
    done
    if [ ! -f "$tip_root/keys/testkey.jks" ]; then
        set_error toolchain "pinned toolchain is missing keys/testkey.jks"
        return 1
    fi
    if [ ! -f "$tip_lock" ]; then
        set_error toolchain "pinned toolchain is missing toolchain.lock"
        return 1
    fi
    for tip_pair in "jre.tar.xz:jre_sha256" "apktool.jar:apktool_sha256" \
        "signer.jar:signer_sha256" "aapt2:aapt2_bin_sha256" \
        "aapt2libs.tar.gz:aapt2libs_sha256"; do
        if ! toolchain_pinned_verify_sha "$tip_tools/${tip_pair%%:*}" "${tip_pair#*:}" "$tip_lock"; then
            return 1
        fi
    done
    for tip_pair in "smali.jar:smali_sha256" "baksmali.jar:baksmali_sha256" \
        "helper.jar:helper_sha256" "jre_untag.so:jre_untag_sha256"; do
        tip_key=${tip_pair#*:}
        tip_expected=$(awk -F= -v key="$tip_key" '$1 == key { sub(/^[^=]*=/, ""); print; exit }' "$tip_lock")
        [ -n "$tip_expected" ] || continue
        if ! toolchain_pinned_verify_sha "$tip_tools/${tip_pair%%:*}" "$tip_key" "$tip_lock"; then
            return 1
        fi
    done

    JAVA_CMD=""
    JAVA_OPTS_APKTOOL="-Xmx2g"
    JAVA_OPTS_SMALI="-Xmx1536m"
    JAVA_OPTS_BAKSMALI="-Xmx1536m"
    JAVA_OPTS_HELPER="-Xmx1g"
    JAVA_OPTS_SIGNER="-Xmx1g"
    APKTOOL_JAR="$tip_tools/apktool.jar"
    SMALI_JAR="$tip_tools/smali.jar"
    BAKSMALI_JAR="$tip_tools/baksmali.jar"
    REPACK_JAR="$tip_tools/helper.jar"
    SIGNER_JAR="$tip_tools/signer.jar"
    KEYSTORE="$tip_root/keys/testkey.jks"
    TPR_LINKER=""
    TPR_LIBS=""

    tip_jre="$WORKSPACE/tools/pinned-jre"
    tip_log="$WORKSPACE/logs/toolchain-pinned.log"
    rm -rf "$tip_jre"
    mkdir -p "$tip_jre" "$WORKSPACE/tools" "$WORKSPACE/logs" || {
        set_error toolchain "cannot create pinned toolchain workspace"
        return 1
    }
    pu_log "[toolchain-pinned] extracting build/toolchain/jre.tar.xz"
    if ! bb xz -dc "$tip_tools/jre.tar.xz" > "$WORKSPACE/tools/pinned-jre.tar" 2>> "$tip_log"; then
        set_error toolchain "failed to decompress pinned jre.tar.xz"
        return 1
    fi
    if ! bb tar -xf "$WORKSPACE/tools/pinned-jre.tar" -C "$tip_jre" 2>> "$tip_log"; then
        set_error toolchain "failed to extract pinned Java runtime archive"
        rm -f "$WORKSPACE/tools/pinned-jre.tar"
        return 1
    fi
    rm -f "$WORKSPACE/tools/pinned-jre.tar"
    if [ -x "$tip_jre/java-8-openjdk/bin/java" ]; then
        tip_java="$tip_jre/java-8-openjdk/bin/java"
        tip_lib="$tip_jre/java-8-openjdk/lib/aarch64"
    elif [ -x "$tip_jre/bin/java" ]; then
        tip_java="$tip_jre/bin/java"
        tip_lib="$tip_jre/lib/aarch64"
    else
        set_error toolchain "pinned Java runtime not found after extracting jre.tar.xz"
        return 1
    fi
    tip_wrapper="$WORKSPACE/tools/pinned-java"
    tip_preload="$tip_tools/jre_untag.so"
    toolchain_pinned_java_wrapper "$tip_wrapper" "$tip_java" "$tip_lib" "$tip_preload" "" ""
    JAVA_CMD="$tip_wrapper"
    if ! run_tool toolchain-pinned-java "$JAVA_CMD" -version; then
        if ! toolchain_pinned_android_runtime; then
            set_error toolchain "pinned Java runtime failed to start: $LAST_ERROR_REASON" "$LAST_ERROR_COMMAND" "$LAST_ERROR_EXIT" "$LAST_ERROR_OUTPUT_FILE"
            return 1
        fi
        pu_log "[toolchain-pinned] retrying Java with Android linker64"
        toolchain_pinned_java_wrapper "$tip_wrapper" "$tip_java" "$tip_lib" "$tip_preload" "$TPR_LINKER" "$TPR_LIBS"
        if ! run_tool toolchain-pinned-java "$JAVA_CMD" -version; then
            set_error toolchain "pinned Java runtime failed to start: $LAST_ERROR_REASON" "$LAST_ERROR_COMMAND" "$LAST_ERROR_EXIT" "$LAST_ERROR_OUTPUT_FILE"
            return 1
        fi
    fi

    tip_aapt2="$WORKSPACE/tools/pinned-aapt2"
    tip_aapt2_dir="$WORKSPACE/tools/aapt2-libs"
    tip_aapt2_wrapper="$WORKSPACE/tools/pinned-aapt2-wrapper"
    if ! cp "$tip_tools/aapt2" "$tip_aapt2"; then
        set_error toolchain "failed to copy pinned aapt2 into workspace"
        return 1
    fi
    chmod 755 "$tip_aapt2" 2>/dev/null || true
    rm -rf "$tip_aapt2_dir"
    if ! bb tar -xzf "$tip_tools/aapt2libs.tar.gz" -C "$WORKSPACE/tools" 2>> "$tip_log"; then
        set_error toolchain "failed to extract pinned aapt2libs.tar.gz"
        return 1
    fi
    if [ ! -d "$tip_aapt2_dir" ]; then
        set_error toolchain "pinned aapt2 runtime libraries directory missing after extraction"
        return 1
    fi
    toolchain_pinned_aapt2_wrapper "$tip_aapt2_wrapper" "$tip_aapt2" "$tip_aapt2_dir" "" ""
    AAPT2_CMD="$tip_aapt2_wrapper"
    if ! run_tool toolchain-pinned-aapt2 "$AAPT2_CMD" version; then
        if ! toolchain_pinned_android_runtime; then
            set_error toolchain "pinned aapt2 failed to start: $LAST_ERROR_REASON" "$LAST_ERROR_COMMAND" "$LAST_ERROR_EXIT" "$LAST_ERROR_OUTPUT_FILE"
            return 1
        fi
        pu_log "[toolchain-pinned] retrying aapt2 with Android linker64"
        toolchain_pinned_aapt2_wrapper "$tip_aapt2_wrapper" "$tip_aapt2" "$tip_aapt2_dir" "$TPR_LINKER" "$TPR_LIBS"
        if ! run_tool toolchain-pinned-aapt2 "$AAPT2_CMD" version; then
            set_error toolchain "pinned aapt2 failed to start: $LAST_ERROR_REASON" "$LAST_ERROR_COMMAND" "$LAST_ERROR_EXIT" "$LAST_ERROR_OUTPUT_FILE"
            return 1
        fi
    fi
    return 0
}

run_java_jar() {
    rjj_stage=$1
    shift
    rjj_jar=$1
    shift
    # shellcheck disable=SC2086
    run_tool "$rjj_stage" "$JAVA_CMD" $JAVA_OPTS_APKTOOL -jar "$rjj_jar" "$@"
}
