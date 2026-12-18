# Decode targets with device framework resources (apktool), baksmali, or plain copy.

decode_framework_install() {
    dfi_dir=$1
    mkdir -p "$dfi_dir" || { set_error decode "cannot create framework directory $dfi_dir"; return 1; }
    if ! stock_copy /system/framework/framework-res.apk "$dfi_dir/1.apk"; then
        set_error decode "unable to copy device framework-res.apk: $LAST_ERROR_REASON"
        return 1
    fi
    for dfi_tw in /system/framework/twframework-res.apk /system/system_ext/framework/twframework-res.apk; do
        dfi_src=$(stock_resolve "$dfi_tw")
        if [ -f "$dfi_src" ]; then
            if ! stock_copy "$dfi_tw" "$dfi_dir/2.apk"; then
                set_error decode "unable to copy device twframework-res.apk: $LAST_ERROR_REASON"
                return 1
            fi
            pu_log "framework: using $dfi_tw as 2.apk"
            break
        fi
    done
    return 0
}

decode_jar() {
    dj_stage=$1
    dj_stock=$2
    dj_dir=$3
    dj_tmp="$WORKSPACE/tmp/$dj_stage"
    rm -rf "$dj_tmp"
    mkdir -p "$dj_tmp" "$dj_dir"
    dj_index=0
    dj_n=1
    while [ "$dj_n" -le 32 ]; do
        if [ "$dj_n" -eq 1 ]; then
            dj_entry=classes.dex
        else
            dj_entry="classes$dj_n.dex"
        fi
        bb unzip -p "$dj_stock" "$dj_entry" > "$dj_tmp/$dj_entry" 2>/dev/null || true
        if [ -s "$dj_tmp/$dj_entry" ]; then
            if ! run_tool "$dj_stage-count-$dj_n" "$JAVA_CMD" $JAVA_OPTS_HELPER -cp "$REPACK_JAR" projectui.SplitDex "$dj_tmp/$dj_entry"; then
                return 1
            fi
            dj_count=$(tail -n 1 "$WORKSPACE/logs/$dj_stage-count-$dj_n.log" 2>/dev/null | tr -d '\r')
            case "$dj_count" in
                ''|*[!0-9]*)
                    set_error "$dj_stage" "invalid DEX image count for $dj_entry: $dj_count"
                    return 1
                    ;;
            esac
            dj_part=0
            while [ "$dj_part" -lt "$dj_count" ]; do
                dj_index=$((dj_index + 1))
                if [ "$dj_index" -eq 1 ]; then
                    dj_sdir=smali
                else
                    dj_sdir="smali_classes$dj_index"
                fi
                if [ "$dj_count" -eq 1 ]; then
                    dj_input="$dj_stock/$dj_entry"
                else
                    dj_input="$dj_stock/$dj_entry/$dj_part"
                fi
                if ! run_tool "$dj_stage" "$JAVA_CMD" $JAVA_OPTS_BAKSMALI -cp "$BAKSMALI_JAR" com.android.tools.smali.baksmali.Main d -j 2 -o "$dj_dir/$dj_sdir" "$dj_input"; then
                    return 1
                fi
                dj_part=$((dj_part + 1))
            done
        fi
        dj_n=$((dj_n + 1))
    done
    rm -rf "$dj_tmp"
    if [ "$dj_index" -eq 0 ]; then
        set_error "$dj_stage" "no classes*.dex entries found in $dj_stock"
        return 1
    fi
    return 0
}

decode_target() {
    dt_stage=$1
    dt_kind=$2
    dt_stock=$3
    dt_dir=$4
    dt_fw=$5
    mkdir -p "$dt_dir" || { set_error "$dt_stage" "cannot create decode directory $dt_dir"; return 1; }
    case "$dt_kind" in
        xml)
            dt_base=$(basename -- "$dt_stock")
            run_tool "$dt_stage" cp "$dt_stock" "$dt_dir/$dt_base"
            ;;
        apk)
            run_tool "$dt_stage" "$JAVA_CMD" $JAVA_OPTS_APKTOOL -jar "$APKTOOL_JAR" d -f -p "$dt_fw" -o "$dt_dir" "$dt_stock"
            ;;
        jar)
            decode_jar "$dt_stage" "$dt_stock" "$dt_dir"
            ;;
        file)
            ;;
        *)
            set_error "$dt_stage" "unsupported target kind: $dt_kind"
            return 1
            ;;
    esac
}
