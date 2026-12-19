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

run_java_jar() {
    rjj_stage=$1
    shift
    rjj_jar=$1
    shift
    # shellcheck disable=SC2086
    run_tool "$rjj_stage" "$JAVA_CMD" $JAVA_OPTS_APKTOOL -jar "$rjj_jar" "$@"
}
