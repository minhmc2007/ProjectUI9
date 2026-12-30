# Shared helpers for the root boot-animation worker and installer.
# Sourced by POSIX sh / BusyBox ash; all paths are overridable for offline tests.

BOOTANIM_REQUEST_DIR=${BOOTANIM_REQUEST_DIR:-/data/user_de/0/com.android.settings/files/projectui-bootanim}
BOOTANIM_MODULE_DIR=${BOOTANIM_MODULE_DIR:-/data/adb/modules/projectui}
BOOTANIM_RUNTIME_DIR=${BOOTANIM_RUNTIME_DIR:-$BOOTANIM_MODULE_DIR/runtime}
BOOTANIM_BIN_DIR=${BOOTANIM_BIN_DIR:-$BOOTANIM_RUNTIME_DIR/bin}
BOOTANIM_STATE_DIR=${BOOTANIM_STATE_DIR:-$BOOTANIM_RUNTIME_DIR/state}
BOOTANIM_STOCK_DIR=${BOOTANIM_STOCK_DIR:-$BOOTANIM_RUNTIME_DIR/stock}
BOOTANIM_MEDIA_DIR=${BOOTANIM_MEDIA_DIR:-$BOOTANIM_MODULE_DIR/system/media}
BOOTANIM_PAIR_META=${BOOTANIM_PAIR_META:-$BOOTANIM_STATE_DIR/pair.meta}
BOOTANIM_LAST_ID_FILE=${BOOTANIM_LAST_ID_FILE:-$BOOTANIM_STATE_DIR/last_id}
BOOTANIM_MAIN_FILE=$BOOTANIM_MEDIA_DIR/bootsamsung.qmg
BOOTANIM_LOOP_FILE=$BOOTANIM_MEDIA_DIR/bootsamsungloop.qmg
BOOTANIM_LOCK_DIR=$BOOTANIM_REQUEST_DIR/work/worker.lock
BOOTANIM_MAX_INPUT_BYTES=${BOOTANIM_MAX_INPUT_BYTES:-536870912}
BOOTANIM_MIN_FREE_KB=${BOOTANIM_MIN_FREE_KB:-65536}

bootanim_log() {
    bootanim_log_dir=$BOOTANIM_STATE_DIR
    if [ -d "$bootanim_log_dir" ] || mkdir -p "$bootanim_log_dir" 2>/dev/null; then
        printf '%s %s\n' "$(date +%s 2>/dev/null || echo 0)" "$*" >> "$bootanim_log_dir/worker.log" 2>/dev/null || true
    fi
}

bootanim_is_uint() {
    case "${1:-}" in
        ''|*[!0-9]*) return 1 ;;
        *) return 0 ;;
    esac
}

bootanim_uint_gt() {
    # Android mksh test/arithmetic is 32-bit; compare decimal strings as text.
    bootanim_uint_gt_a=${1:-0}
    bootanim_uint_gt_b=${2:-0}
    awk -v a="$bootanim_uint_gt_a" -v b="$bootanim_uint_gt_b" 'BEGIN {
        gsub(/^0+/, "", a);
        gsub(/^0+/, "", b);
        if (a == "") a = "0";
        if (b == "") b = "0";
        if (length(a) != length(b)) exit !(length(a) > length(b));
        exit !(("x" a) > ("x" b));
    }'
}
bootanim_validate_fps() {
    bootanim_is_uint "${1:-}" || return 1
    [ "$1" -ge 1 ] && [ "$1" -le 120 ]
}

bootanim_validate_dims() {
    bootanim_is_uint "${1:-}" && bootanim_is_uint "${2:-}" || return 1
    [ "$1" -gt 0 ] && [ "$1" -le 65535 ] || return 1
    [ "$2" -gt 0 ] && [ "$2" -le 65535 ] || return 1
    [ $(( $1 % 4 )) -eq 0 ] && [ $(( $2 % 4 )) -eq 0 ]
}

bootanim_ensure_dirs() {
    mkdir -p "$BOOTANIM_REQUEST_DIR" "$BOOTANIM_REQUEST_DIR/preview" \
        "$BOOTANIM_REQUEST_DIR/work" "$BOOTANIM_STATE_DIR" 2>/dev/null || return 1
    chown 1000:1000 "$BOOTANIM_REQUEST_DIR" "$BOOTANIM_REQUEST_DIR/preview" 2>/dev/null || true
    chmod 700 "$BOOTANIM_REQUEST_DIR" "$BOOTANIM_REQUEST_DIR/preview" 2>/dev/null || true
    chcon u:object_r:system_app_data_file:s0 "$BOOTANIM_REQUEST_DIR" \
        "$BOOTANIM_REQUEST_DIR/preview" 2>/dev/null || true
    chown 0:0 "$BOOTANIM_REQUEST_DIR/work" 2>/dev/null || true
    chmod 700 "$BOOTANIM_REQUEST_DIR/work" 2>/dev/null || true
    mkdir -p "$BOOTANIM_STATE_DIR" 2>/dev/null || true
    chmod 700 "$BOOTANIM_STATE_DIR" 2>/dev/null || true
    return 0
}

bootanim_cleanup_stale() {
    [ -d "$BOOTANIM_REQUEST_DIR/work" ] || return 0
    for ba_stale in "$BOOTANIM_REQUEST_DIR/work"/* "$BOOTANIM_REQUEST_DIR/work"/.[!.]*; do
        [ -e "$ba_stale" ] || [ -L "$ba_stale" ] || continue
        [ "$ba_stale" = "$BOOTANIM_LOCK_DIR" ] && continue
        rm -rf "$ba_stale" 2>/dev/null || true
    done
    for ba_stale in "$BOOTANIM_REQUEST_DIR"/request.tmp.* \
        "$BOOTANIM_REQUEST_DIR"/response.tmp.* \
        "$BOOTANIM_REQUEST_DIR/preview"/.main.tmp.* \
        "$BOOTANIM_REQUEST_DIR/preview"/.loop.tmp.*; do
        [ -e "$ba_stale" ] || [ -L "$ba_stale" ] || continue
        rm -f "$ba_stale" 2>/dev/null || true
    done
    return 0
}

bootanim_lock_acquire() {
    bootanim_ensure_dirs || return 1
    bla_timeout=${BOOTANIM_LOCK_TIMEOUT:-120}
    bootanim_is_uint "$bla_timeout" || bla_timeout=120
    if [ "$bla_timeout" -le 0 ]; then
        bla_timeout=120
    fi
    bla_start=$(date +%s 2>/dev/null || echo 0)
    bla_tries=0
    while ! mkdir "$BOOTANIM_LOCK_DIR" 2>/dev/null; do
        [ -e "$BOOTANIM_LOCK_DIR" ] || return 1
        if [ -f "$BOOTANIM_LOCK_DIR/pid" ] && [ ! -L "$BOOTANIM_LOCK_DIR/pid" ]; then
            bla_pid=$(tr -d ' \r\n' < "$BOOTANIM_LOCK_DIR/pid" 2>/dev/null || true)
            case "$bla_pid" in
                ''|*[!0-9]*) ;;
                *)
                    if ! kill -0 "$bla_pid" 2>/dev/null; then
                        rm -rf "$BOOTANIM_LOCK_DIR" 2>/dev/null || true
                        continue
                    fi
                    ;;
            esac
        fi
        bla_tries=$((bla_tries + 1))
        bla_now=$(date +%s 2>/dev/null || echo 0)
        if [ "$bla_now" -gt 0 ] && [ "$bla_start" -gt 0 ]; then
            if [ $((bla_now - bla_start)) -ge "$bla_timeout" ]; then
                return 1
            fi
        elif [ "$bla_tries" -ge $((bla_timeout * 10)) ]; then
            return 1
        fi
        sleep 0.1 2>/dev/null || sleep 1 2>/dev/null || true
    done
    printf '%s\n' "$$" > "$BOOTANIM_LOCK_DIR/pid" 2>/dev/null || true
    return 0
}

bootanim_lock_release() {
    rm -rf "$BOOTANIM_LOCK_DIR" 2>/dev/null || true
}

bootanim_file_size() {
    if [ ! -f "$1" ] || [ -L "$1" ]; then
        printf '0\n'
        return 1
    fi
    wc -c < "$1" 2>/dev/null | tr -d ' \r\n'
}

bootanim_sha256() {
    sha256sum "$1" 2>/dev/null | awk '{print $1}'
}

bootanim_meta_get() {
    [ -f "$1" ] || return 1
    awk -F= -v key="$2" '$1 == key { sub(/^[^=]*=/, ""); print; exit }' "$1" 2>/dev/null
}

bootanim_validate_input_path() {
    ba_input=${1:-}
    case "$ba_input" in
        "$BOOTANIM_REQUEST_DIR"/*) ;;
        *) return 1 ;;
    esac
    ba_rest=${ba_input#"$BOOTANIM_REQUEST_DIR"/}
    case "$ba_rest" in
        ''|*/*|.*) return 1 ;;
    esac
    [ -e "$ba_input" ] || return 1
    [ -L "$ba_input" ] && return 1
    if [ -b "$ba_input" ] || [ -c "$ba_input" ] || [ -p "$ba_input" ] || [ -S "$ba_input" ]; then
        return 1
    fi
    [ -f "$ba_input" ] && [ -r "$ba_input" ] || return 1
    ba_size=$(bootanim_file_size "$ba_input") || return 1
    bootanim_is_uint "$ba_size" || return 1
    [ "$ba_size" -gt 0 ] || return 1
    [ "$ba_size" -le "$BOOTANIM_MAX_INPUT_BYTES" ] || return 1
    return 0
}

bootanim_check_free_space() {
    ba_df_path=${1:-$BOOTANIM_REQUEST_DIR}
    ba_avail=$(df -Pk "$ba_df_path" 2>/dev/null | awk 'NR == 2 { print $4 }')
    bootanim_is_uint "$ba_avail" || return 1
    [ "$ba_avail" -ge "$BOOTANIM_MIN_FREE_KB" ]
}

bootanim_screen_size() {
    ba_size=${BOOTANIM_SCREEN_SIZE:-}
    if [ -z "$ba_size" ]; then
        ba_wm=$(wm size 2>/dev/null || true)
        ba_size=$(printf '%s\n' "$ba_wm" | awk '
            /Override size:/ { o = $3 }
            /Physical size:/ { p = $3 }
            END { if (o != "") print o; else if (p != "") print p }
        ')
    fi
    [ -n "$ba_size" ] || return 1
    ba_w=${ba_size%x*}
    ba_h=${ba_size#*x}
    [ "$ba_w" != "$ba_size" ] || return 1
    bootanim_validate_dims "$ba_w" "$ba_h" || return 1
    BA_SCREEN_W=$ba_w
    BA_SCREEN_H=$ba_h
    return 0
}

bootanim_require_binaries() {
    for ba_bin in openqmg ffmpeg ffprobe; do
        [ -x "$BOOTANIM_BIN_DIR/$ba_bin" ] || return 1
    done
    return 0
}

bootanim_bin_env() {
    PATH="$BOOTANIM_BIN_DIR:${PATH:-/system/bin}"
    export PATH
}

bootanim_openqmg() {
    if [ -n "${BOOTANIM_OPENQMG:-}" ]; then
        ( bootanim_bin_env; exec "$BOOTANIM_OPENQMG" "$@" )
    else
        ( bootanim_bin_env; exec "$BOOTANIM_BIN_DIR/openqmg" "$@" )
    fi
}

bootanim_ffprobe() {
    if [ -n "${BOOTANIM_FFPROBE:-}" ]; then
        ( bootanim_bin_env; exec "$BOOTANIM_FFPROBE" "$@" )
    else
        ( bootanim_bin_env; exec "$BOOTANIM_BIN_DIR/ffprobe" "$@" )
    fi
}

bootanim_probe_input() {
    [ -x "$BOOTANIM_BIN_DIR/ffprobe" ] || [ -n "${BOOTANIM_FFPROBE:-}" ] || return 1
    ba_probe=$(bootanim_ffprobe -v error -select_streams v:0 \
        -show_entries stream=width,height -of default=nw=1:nk=1 "$1" 2>/dev/null) || return 1
    ba_pw=$(printf '%s\n' "$ba_probe" | sed -n '1p')
    ba_ph=$(printf '%s\n' "$ba_probe" | sed -n '2p')
    bootanim_is_uint "$ba_pw" && bootanim_is_uint "$ba_ph" || return 1
    [ "$ba_pw" -gt 0 ] && [ "$ba_ph" -gt 0 ]
}

bootanim_qmg_info() {
    BA_QMG_VERSION=""
    BA_QMG_WIDTH=""
    BA_QMG_HEIGHT=""
    BA_QMG_FRAMES=""
    BA_QMG_FPS=""
    BA_QMG_FLAGS=""
    [ -f "$1" ] && [ ! -L "$1" ] || return 1
    [ -x "$BOOTANIM_BIN_DIR/openqmg" ] || [ -n "${BOOTANIM_OPENQMG:-}" ] || return 3
    ba_info=$(bootanim_openqmg --info "$1" 2>/dev/null) || return 1
    BA_QMG_VERSION=$(printf '%s\n' "$ba_info" | awk -F': ' '$1 == "version" { print $2; exit }')
    BA_QMG_WIDTH=$(printf '%s\n' "$ba_info" | awk -F': ' '$1 == "width" { print $2; exit }')
    BA_QMG_HEIGHT=$(printf '%s\n' "$ba_info" | awk -F': ' '$1 == "height" { print $2; exit }')
    BA_QMG_FRAMES=$(printf '%s\n' "$ba_info" | awk -F': ' '$1 == "frames" { print $2; exit }')
    BA_QMG_FPS=$(printf '%s\n' "$ba_info" | awk -F': ' '$1 == "fps" { print $2; exit }')
    BA_QMG_FLAGS=$(printf '%s\n' "$ba_info" | awk -F': ' '$1 == "flags" { print $2; exit }')
    for ba_v in "$BA_QMG_VERSION" "$BA_QMG_WIDTH" "$BA_QMG_HEIGHT" "$BA_QMG_FRAMES" "$BA_QMG_FPS"; do
        bootanim_is_uint "$ba_v" || return 1
    done
    bootanim_is_uint "${BA_QMG_FPS:-}" || return 1
    return 0
}

bootanim_validate_qmg() {
    # $1 path, $2 custom (1 requires v15 and nonzero fps)
    [ -f "$1" ] && [ ! -L "$1" ] && [ -s "$1" ] || return 1
    bootanim_qmg_info "$1" || return $?
    [ "$BA_QMG_VERSION" = "15" ] || return 1
    bootanim_validate_dims "$BA_QMG_WIDTH" "$BA_QMG_HEIGHT" || return 1
    [ "$BA_QMG_FRAMES" -ge 1 ] && [ "$BA_QMG_FRAMES" -le 65535 ] || return 1
    [ "$BA_QMG_FPS" -le 65535 ] || return 1
    if [ "${2:-0}" = 1 ]; then
        [ "$BA_QMG_FPS" -ge 1 ] || return 1
    fi
    return 0
}

bootanim_pair_has_files() {
    [ -e "$BOOTANIM_MAIN_FILE" ] || [ -L "$BOOTANIM_MAIN_FILE" ] ||
        [ -e "$BOOTANIM_LOOP_FILE" ] || [ -L "$BOOTANIM_LOOP_FILE" ]
}

bootanim_inspect_pair() {
    # main loop meta; 0 = valid custom, 1 = damaged/partial, 2 = stock (absent)
    ba_ip_main=$1
    ba_ip_loop=$2
    ba_ip_meta=$3
    BA_MAIN_INFO_VERSION=""; BA_MAIN_INFO_WIDTH=""; BA_MAIN_INFO_HEIGHT=""
    BA_MAIN_INFO_FRAMES=""; BA_MAIN_INFO_FPS=""
    BA_LOOP_INFO_VERSION=""; BA_LOOP_INFO_WIDTH=""; BA_LOOP_INFO_HEIGHT=""
    BA_LOOP_INFO_FRAMES=""; BA_LOOP_INFO_FPS=""
    if [ ! -e "$ba_ip_main" ] && [ ! -L "$ba_ip_main" ] && \
       [ ! -e "$ba_ip_loop" ] && [ ! -L "$ba_ip_loop" ]; then
        return 2
    fi
    [ -f "$ba_ip_main" ] && [ ! -L "$ba_ip_main" ] && [ -s "$ba_ip_main" ] || return 1
    [ -f "$ba_ip_loop" ] && [ ! -L "$ba_ip_loop" ] && [ -s "$ba_ip_loop" ] || return 1
    bootanim_validate_qmg "$ba_ip_main" 0 || return 1
    ba_main_v=$BA_QMG_VERSION; ba_main_w=$BA_QMG_WIDTH; ba_main_h=$BA_QMG_HEIGHT
    ba_main_f=$BA_QMG_FRAMES; ba_main_fps=$BA_QMG_FPS
    bootanim_validate_qmg "$ba_ip_loop" 0 || return 1
    [ "$BA_QMG_VERSION" = "$ba_main_v" ] || return 1
    [ "$BA_QMG_WIDTH" = "$ba_main_w" ] && [ "$BA_QMG_HEIGHT" = "$ba_main_h" ] || return 1
    BA_MAIN_INFO_VERSION=$ba_main_v
    BA_MAIN_INFO_WIDTH=$ba_main_w
    BA_MAIN_INFO_HEIGHT=$ba_main_h
    BA_MAIN_INFO_FRAMES=$ba_main_f
    BA_MAIN_INFO_FPS=$ba_main_fps
    BA_LOOP_INFO_VERSION=$BA_QMG_VERSION
    BA_LOOP_INFO_WIDTH=$BA_QMG_WIDTH
    BA_LOOP_INFO_HEIGHT=$BA_QMG_HEIGHT
    BA_LOOP_INFO_FRAMES=$BA_QMG_FRAMES
    BA_LOOP_INFO_FPS=$BA_QMG_FPS
    if [ -f "$ba_ip_meta" ] && [ ! -L "$ba_ip_meta" ]; then
        ba_em=$(bootanim_meta_get "$ba_ip_meta" mainSha256 || true)
        ba_el=$(bootanim_meta_get "$ba_ip_meta" loopSha256 || true)
        [ -z "$ba_em" ] || [ "$ba_em" = "$(bootanim_sha256 "$ba_ip_main")" ] || return 1
        [ -z "$ba_el" ] || [ "$ba_el" = "$(bootanim_sha256 "$ba_ip_loop")" ] || return 1
        ba_v=$(bootanim_meta_get "$ba_ip_meta" width || true)
        [ -z "$ba_v" ] || [ "$ba_v" = "$BA_MAIN_INFO_WIDTH" ] || return 1
        ba_v=$(bootanim_meta_get "$ba_ip_meta" height || true)
        [ -z "$ba_v" ] || [ "$ba_v" = "$BA_MAIN_INFO_HEIGHT" ] || return 1
        ba_v=$(bootanim_meta_get "$ba_ip_meta" mainFrames || true)
        [ -z "$ba_v" ] || [ "$ba_v" = "$BA_MAIN_INFO_FRAMES" ] || return 1
        ba_v=$(bootanim_meta_get "$ba_ip_meta" loopFrames || true)
        [ -z "$ba_v" ] || [ "$ba_v" = "$BA_LOOP_INFO_FRAMES" ] || return 1
        ba_v=$(bootanim_meta_get "$ba_ip_meta" mainFps || true)
        [ -z "$ba_v" ] || [ "$ba_v" = "$BA_MAIN_INFO_FPS" ] || return 1
        ba_v=$(bootanim_meta_get "$ba_ip_meta" loopFps || true)
        [ -z "$ba_v" ] || [ "$ba_v" = "$BA_LOOP_INFO_FPS" ] || return 1
    fi
    return 0
}

bootanim_check_custom_pair() {
    bootanim_inspect_pair "$BOOTANIM_MAIN_FILE" "$BOOTANIM_LOOP_FILE" "$BOOTANIM_PAIR_META"
}

bootanim_remove_custom_pair() {
    rm -f "$BOOTANIM_MAIN_FILE" "$BOOTANIM_LOOP_FILE" "$BOOTANIM_PAIR_META" 2>/dev/null || return 1
    [ ! -e "$BOOTANIM_MAIN_FILE" ] && [ ! -L "$BOOTANIM_MAIN_FILE" ] && \
        [ ! -e "$BOOTANIM_LOOP_FILE" ] && [ ! -L "$BOOTANIM_LOOP_FILE" ]
}

bootanim_resolve_stock() {
    BA_STOCK_MAIN=""
    BA_STOCK_LOOP=""
    ba_sm="$BOOTANIM_STOCK_DIR/bootsamsung.qmg"
    ba_sl="$BOOTANIM_STOCK_DIR/bootsamsungloop.qmg"
    if bootanim_validate_qmg "$ba_sm" 0 && bootanim_validate_qmg "$ba_sl" 0; then
        BA_STOCK_MAIN=$ba_sm
        BA_STOCK_LOOP=$ba_sl
        return 0
    fi
    ba_lm=${BOOTANIM_LIVE_MEDIA_DIR:-/system/media}/bootsamsung.qmg
    ba_ll=${BOOTANIM_LIVE_MEDIA_DIR:-/system/media}/bootsamsungloop.qmg
    if bootanim_validate_qmg "$ba_lm" 0 && bootanim_validate_qmg "$ba_ll" 0; then
        BA_STOCK_MAIN=$ba_lm
        BA_STOCK_LOOP=$ba_ll
        return 0
    fi
    if bootanim_validate_qmg "$ba_sm" 0; then BA_STOCK_MAIN=$ba_sm; fi
    if bootanim_validate_qmg "$ba_sl" 0; then BA_STOCK_LOOP=$ba_sl; fi
    return 1
}

bootanim_capture_stock_snapshot() {
    mkdir -p "$BOOTANIM_STOCK_DIR" 2>/dev/null || return 1
    chmod 700 "$BOOTANIM_STOCK_DIR" 2>/dev/null || true
    chown 0:0 "$BOOTANIM_STOCK_DIR" 2>/dev/null || true
    ba_sm="$BOOTANIM_STOCK_DIR/bootsamsung.qmg"
    ba_sl="$BOOTANIM_STOCK_DIR/bootsamsungloop.qmg"
    if bootanim_validate_qmg "$ba_sm" 0 && bootanim_validate_qmg "$ba_sl" 0; then
        return 0
    fi
    ba_live=${BOOTANIM_LIVE_MEDIA_DIR:-/system/media}
    if [ -f "$ba_live/bootsamsung.qmg" ] && [ -f "$ba_live/bootsamsungloop.qmg" ]; then
        if bootanim_validate_qmg "$ba_live/bootsamsung.qmg" 0 && \
           bootanim_validate_qmg "$ba_live/bootsamsungloop.qmg" 0; then
            cp -p "$ba_live/bootsamsung.qmg" "$ba_sm.tmp.$$" 2>/dev/null && \
                cp -p "$ba_live/bootsamsungloop.qmg" "$ba_sl.tmp.$$" 2>/dev/null || {
                    rm -f "$ba_sm.tmp.$$" "$ba_sl.tmp.$$"
                    return 1
                }
            chmod 600 "$ba_sm.tmp.$$" "$ba_sl.tmp.$$" 2>/dev/null || true
            chown 0:0 "$ba_sm.tmp.$$" "$ba_sl.tmp.$$" 2>/dev/null || true
            mv -f "$ba_sm.tmp.$$" "$ba_sm" && mv -f "$ba_sl.tmp.$$" "$ba_sl" || {
                rm -f "$ba_sm.tmp.$$" "$ba_sl.tmp.$$"
                return 1
            }
            return 0
        fi
    fi
    return 1
}

bootanim_label_shared_file() {
    # path [mode]
    chown 1000:1000 "$1" 2>/dev/null || true
    chmod "${2:-600}" "$1" 2>/dev/null || true
    chcon u:object_r:system_app_data_file:s0 "$1" 2>/dev/null || true
}

bootanim_label_system_file() {
    chown 0:0 "$1" 2>/dev/null || true
    chmod 644 "$1" 2>/dev/null || true
    chcon u:object_r:system_file:s0 "$1" 2>/dev/null || true
}

bootanim_preview_dims() {
    ba_pw=$(( $1 / 2 ))
    ba_ph=$(( $2 / 2 ))
    ba_pw=$(( ba_pw - (ba_pw % 2) ))
    ba_ph=$(( ba_ph - (ba_ph % 2) ))
    [ "$ba_pw" -ge 2 ] || ba_pw=2
    [ "$ba_ph" -ge 2 ] || ba_ph=2
    BA_PREVIEW_W=$ba_pw
    BA_PREVIEW_H=$ba_ph
}

bootanim_preview_one() {
    # input qmg, prefix, frames, width, height; sets BA_PV_PATH BA_PV_TYPE
    ba_qmg=$1
    ba_prefix=$2
    ba_frames=$3
    ba_w=$4
    ba_h=$5
    BA_PV_PATH=""
    bootanim_preview_dims "$ba_w" "$ba_h"
    if [ "$ba_frames" = "1" ]; then
        BA_PV_TYPE=image
        ba_ext=png
    else
        BA_PV_TYPE=video
        ba_ext=mp4
    fi
    mkdir -p "$BOOTANIM_REQUEST_DIR/preview" 2>/dev/null || return 1
    ba_tmp="$BOOTANIM_REQUEST_DIR/preview/.${ba_prefix}.tmp.$$.$ba_ext"
    ba_final="$BOOTANIM_REQUEST_DIR/preview/$ba_prefix.$ba_ext"
    rm -f "$ba_tmp" 2>/dev/null || true
    if bootanim_openqmg --preview "${BA_PREVIEW_W}x${BA_PREVIEW_H}" "$ba_qmg" "$ba_tmp" \
        >/dev/null 2>&1 && [ -s "$ba_tmp" ]; then
        bootanim_label_shared_file "$ba_tmp" 600
        mv -f "$ba_tmp" "$ba_final" 2>/dev/null || {
            rm -f "$ba_tmp" 2>/dev/null || true
            return 1
        }
        BA_PV_PATH="preview/$ba_prefix.$ba_ext"
        return 0
    fi
    rm -f "$ba_tmp" 2>/dev/null || true
    return 1
}

bootanim_write_pair_meta() {
    # id kind width height main_sha loop_sha main_frames loop_frames main_fps loop_fps
    mkdir -p "$BOOTANIM_STATE_DIR" 2>/dev/null || return 1
    ba_meta_tmp="$BOOTANIM_PAIR_META.tmp.$$"
    {
        printf 'version=1\n'
        printf 'state=custom\n'
        printf 'requestId=%s\n' "$1"
        printf 'sourceKind=%s\n' "$2"
        printf 'width=%s\n' "$3"
        printf 'height=%s\n' "$4"
        printf 'mainSha256=%s\n' "$5"
        printf 'loopSha256=%s\n' "$6"
        printf 'mainFrames=%s\n' "$7"
        printf 'loopFrames=%s\n' "$8"
        printf 'mainFps=%s\n' "$9"
        shift 9
        printf 'loopFps=%s\n' "$1"
        printf 'installedAt=%s\n' "$(date +%s 2>/dev/null || echo 0)"
    } > "$ba_meta_tmp" 2>/dev/null || {
        rm -f "$ba_meta_tmp" 2>/dev/null || true
        return 1
    }
    chown 0:0 "$ba_meta_tmp" 2>/dev/null || true
    chmod 600 "$ba_meta_tmp" 2>/dev/null || true
    mv -f "$ba_meta_tmp" "$BOOTANIM_PAIR_META" 2>/dev/null || {
        rm -f "$ba_meta_tmp" 2>/dev/null || true
        return 1
    }
    return 0
}

bootanim_read_request() {
    ba_req_file=${1:-$BOOTANIM_REQUEST_DIR/request}
    BA_REQ_ID=""
    BA_REQ_COMMAND=""
    BA_REQ_KIND=""
    BA_REQ_FPS=""
    BA_REQ_INPUT=""
    BA_REQ_PART=""
    BA_REQ_CREATED_AT=""
    BA_REQ_VALID=1
    unset BA_REQ_KIND_SET BA_REQ_FPS_SET BA_REQ_INPUT_SET BA_REQ_PART_SET BA_REQ_CREATED_SET 2>/dev/null || true
    ba_req_unknown=""
    ba_req_dup=""
    [ -f "$ba_req_file" ] && [ ! -L "$ba_req_file" ] || {
        BA_REQ_VALID=0
        return 1
    }
    while IFS= read -r ba_line || [ -n "$ba_line" ]; do
        ba_line=${ba_line%$'\r'}
        case "$ba_line" in
            '') continue ;;
            *=*) ;;
            *) BA_REQ_VALID=0; return 1 ;;
        esac
        ba_key=${ba_line%%=*}
        ba_val=${ba_line#*=}
        case "$ba_key" in
            id)
                [ -z "$BA_REQ_ID" ] || { BA_REQ_VALID=0; return 1; }
                BA_REQ_ID=$ba_val
                ;;
            command)
                [ -z "$BA_REQ_COMMAND" ] || { BA_REQ_VALID=0; return 1; }
                BA_REQ_COMMAND=$ba_val
                ;;
            kind)
                [ -z "${BA_REQ_KIND_SET:-}" ] || { BA_REQ_VALID=0; return 1; }
                BA_REQ_KIND=$ba_val
                BA_REQ_KIND_SET=1
                ;;
            fps)
                [ -z "${BA_REQ_FPS_SET:-}" ] || { BA_REQ_VALID=0; return 1; }
                BA_REQ_FPS=$ba_val
                BA_REQ_FPS_SET=1
                ;;
            input)
                [ -z "${BA_REQ_INPUT_SET:-}" ] || { BA_REQ_VALID=0; return 1; }
                BA_REQ_INPUT=$ba_val
                BA_REQ_INPUT_SET=1
                ;;
            part)
                [ -z "${BA_REQ_PART_SET:-}" ] || { BA_REQ_VALID=0; return 1; }
                BA_REQ_PART=$ba_val
                BA_REQ_PART_SET=1
                ;;
            createdAt)
                [ -z "${BA_REQ_CREATED_SET:-}" ] || { BA_REQ_VALID=0; return 1; }
                BA_REQ_CREATED_AT=$ba_val
                BA_REQ_CREATED_SET=1
                ;;
            *)
                BA_REQ_VALID=0
                return 1
                ;;
        esac
    done < "$ba_req_file"
    unset BA_REQ_KIND_SET BA_REQ_FPS_SET BA_REQ_INPUT_SET BA_REQ_PART_SET BA_REQ_CREATED_SET 2>/dev/null || true
    if [ "$BA_REQ_VALID" != 1 ] || ! bootanim_is_uint "$BA_REQ_ID"; then
        BA_REQ_VALID=0
        return 1
    fi
    return 0
}

bootanim_current_request_id() {
    ba_cur_file=${1:-$BOOTANIM_REQUEST_DIR/request}
    [ -f "$ba_cur_file" ] && [ ! -L "$ba_cur_file" ] || return 1
    ba_cur_id=$(awk -F= '$1 == "id" { sub(/^[^=]*=/, ""); gsub(/\r$/, ""); print; exit }' "$ba_cur_file" 2>/dev/null)
    bootanim_is_uint "$ba_cur_id" || return 1
    printf '%s\n' "$ba_cur_id"
}

bootanim_read_last_id() {
    if [ -f "$BOOTANIM_LAST_ID_FILE" ]; then
        bootanim_meta_get "$BOOTANIM_LAST_ID_FILE" id 2>/dev/null || true
    fi
}

bootanim_write_last_id() {
    mkdir -p "$BOOTANIM_STATE_DIR" 2>/dev/null || return 1
    ba_lid_tmp="$BOOTANIM_LAST_ID_FILE.tmp.$$"
    printf 'id=%s\n' "$1" > "$ba_lid_tmp" 2>/dev/null || return 1
    chmod 600 "$ba_lid_tmp" 2>/dev/null || true
    chown 0:0 "$ba_lid_tmp" 2>/dev/null || true
    mv -f "$ba_lid_tmp" "$BOOTANIM_LAST_ID_FILE" 2>/dev/null || return 1
}

bootanim_write_response_atomic() {
    # $1 complete response text
    ba_resp_tmp="$BOOTANIM_REQUEST_DIR/response.tmp.$$"
    printf '%s' "$1" > "$ba_resp_tmp" 2>/dev/null || {
        rm -f "$ba_resp_tmp" 2>/dev/null || true
        return 1
    }
    bootanim_label_shared_file "$ba_resp_tmp" 600
    mv -f "$ba_resp_tmp" "$BOOTANIM_REQUEST_DIR/response" 2>/dev/null || {
        rm -f "$ba_resp_tmp" 2>/dev/null || true
        return 1
    }
    return 0
}

bootanim_install_log() {
    ba_ilog_mod=$1
    shift
    ba_ilog_msg=$*
    pu_log "bootanim: $ba_ilog_msg"
    if [ -d "$ba_ilog_mod/runtime" ] || mkdir -p "$ba_ilog_mod/runtime/state" 2>/dev/null; then
        mkdir -p "$ba_ilog_mod/runtime/state" 2>/dev/null || true
        chmod 700 "$ba_ilog_mod/runtime/state" 2>/dev/null || true
        printf '%s %s\n' "$(date +%s 2>/dev/null || echo 0)" "$ba_ilog_msg" \
            >> "$ba_ilog_mod/runtime/state/install.log" 2>/dev/null || true
    fi
    return 0
}

bootanim_install_prepare() {
    # new module dir, previous installed module dir, workspace preserve dir
    bir_new=$1
    bir_prev=$2
    bir_pres=$3
    rm -rf "$bir_pres" 2>/dev/null || true
    mkdir -p "$bir_pres" 2>/dev/null || return 1
    chmod 700 "$bir_pres" 2>/dev/null || true

    # Preserve a valid stock snapshot, or capture the live stock pair on a
    # fresh install / when no custom pair exists on the previous module.
    bir_stock_dir="$bir_new/runtime/stock"
    mkdir -p "$bir_stock_dir" 2>/dev/null || true
    chmod 700 "$bir_stock_dir" 2>/dev/null || true
    chown 0:0 "$bir_stock_dir" 2>/dev/null || true
    bir_sm="$bir_stock_dir/bootsamsung.qmg"
    bir_sl="$bir_stock_dir/bootsamsungloop.qmg"
    bir_have_stock=0
    if bootanim_validate_qmg "$bir_sm" 0 && bootanim_validate_qmg "$bir_sl" 0; then
        bir_have_stock=1
    fi
    if [ "$bir_have_stock" = 0 ] && [ -d "$bir_prev/runtime/stock" ]; then
        bir_psm="$bir_prev/runtime/stock/bootsamsung.qmg"
        bir_psl="$bir_prev/runtime/stock/bootsamsungloop.qmg"
        if bootanim_validate_qmg "$bir_psm" 0 && bootanim_validate_qmg "$bir_psl" 0; then
            if cp "$bir_psm" "$bir_sm.tmp.$$" 2>/dev/null && \
               cp "$bir_psl" "$bir_sl.tmp.$$" 2>/dev/null; then
                chmod 600 "$bir_sm.tmp.$$" "$bir_sl.tmp.$$" 2>/dev/null || true
                chown 0:0 "$bir_sm.tmp.$$" "$bir_sl.tmp.$$" 2>/dev/null || true
                if mv -f "$bir_sm.tmp.$$" "$bir_sm" 2>/dev/null && \
                   mv -f "$bir_sl.tmp.$$" "$bir_sl" 2>/dev/null; then
                    bir_have_stock=1
                else
                    rm -f "$bir_sm.tmp.$$" "$bir_sl.tmp.$$" 2>/dev/null || true
                fi
            else
                rm -f "$bir_sm.tmp.$$" "$bir_sl.tmp.$$" 2>/dev/null || true
            fi
        fi
    fi

    bir_prev_main="$bir_prev/system/media/bootsamsung.qmg"
    bir_prev_loop="$bir_prev/system/media/bootsamsungloop.qmg"
    bir_prev_meta="$bir_prev/runtime/state/pair.meta"
    bir_prev_has_custom=0
    if [ -e "$bir_prev_main" ] || [ -L "$bir_prev_main" ] || \
       [ -e "$bir_prev_loop" ] || [ -L "$bir_prev_loop" ]; then
        bir_prev_has_custom=1
    fi
    if [ "$bir_have_stock" = 0 ] && [ "$bir_prev_has_custom" = 0 ]; then
        bir_saved_stock_dir=$BOOTANIM_STOCK_DIR
        BOOTANIM_STOCK_DIR=$bir_stock_dir
        if bootanim_capture_stock_snapshot; then
            bir_have_stock=1
        fi
        BOOTANIM_STOCK_DIR=$bir_saved_stock_dir
    fi

    # Preserve the previous module's valid custom pair and runtime state.
    if [ -d "$bir_prev" ]; then
        if [ -f "$bir_prev/runtime/state/last_id" ] && \
           [ ! -L "$bir_prev/runtime/state/last_id" ]; then
            cp "$bir_prev/runtime/state/last_id" "$bir_pres/last_id" 2>/dev/null || true
        fi
        bootanim_inspect_pair "$bir_prev_main" "$bir_prev_loop" "$bir_prev_meta"
        bir_pair_rc=$?
        if [ "$bir_pair_rc" -eq 0 ]; then
            mkdir -p "$bir_pres/pair" 2>/dev/null || {
                bootanim_install_log "$bir_new" "failed to create pair preservation dir"
                return 1
            }
            if cp "$bir_prev_main" "$bir_pres/pair/main.qmg" 2>/dev/null && \
               cp "$bir_prev_loop" "$bir_pres/pair/loop.qmg" 2>/dev/null; then
                if [ -f "$bir_prev_meta" ] && [ ! -L "$bir_prev_meta" ]; then
                    cp "$bir_prev_meta" "$bir_pres/pair/meta" 2>/dev/null || true
                fi
                if [ -f "$bir_pres/pair/meta" ]; then
                    bootanim_inspect_pair "$bir_pres/pair/main.qmg" \
                        "$bir_pres/pair/loop.qmg" "$bir_pres/pair/meta"
                    bir_copy_rc=$?
                else
                    bootanim_inspect_pair "$bir_pres/pair/main.qmg" \
                        "$bir_pres/pair/loop.qmg" "$bir_pres/no-meta"
                    bir_copy_rc=$?
                fi
                if [ "$bir_copy_rc" -eq 0 ]; then
                    : > "$bir_pres/pair.ready" 2>/dev/null || true
                else
                    bootanim_install_log "$bir_new" "copied custom pair failed validation; skipping preservation"
                    rm -rf "$bir_pres/pair" 2>/dev/null || true
                fi
            else
                rm -rf "$bir_pres/pair" 2>/dev/null || true
                bootanim_install_log "$bir_new" "failed to copy custom pair; skipping preservation"
            fi
        elif [ "$bir_pair_rc" -eq 1 ]; then
            bootanim_install_log "$bir_new" "previous custom pair is damaged/partial; not preserved"
        fi
    fi
    return 0
}

bootanim_install_commit() {
    # new module dir, workspace preserve dir
    bic_new=$1
    bic_pres=$2
    bic_ok=0

    if [ -f "$bic_pres/last_id" ]; then
        mkdir -p "$bic_new/runtime/state" 2>/dev/null || true
        chmod 700 "$bic_new/runtime/state" 2>/dev/null || true
        if cp "$bic_pres/last_id" "$bic_new/runtime/state/last_id.tmp.$$" 2>/dev/null; then
            chmod 600 "$bic_new/runtime/state/last_id.tmp.$$" 2>/dev/null || true
            chown 0:0 "$bic_new/runtime/state/last_id.tmp.$$" 2>/dev/null || true
            mv -f "$bic_new/runtime/state/last_id.tmp.$$" \
                "$bic_new/runtime/state/last_id" 2>/dev/null || \
                rm -f "$bic_new/runtime/state/last_id.tmp.$$" 2>/dev/null || true
        fi
    fi

    [ -f "$bic_pres/pair.ready" ] || return 0
    bic_media="$bic_new/system/media"
    bic_main="$bic_media/bootsamsung.qmg"
    bic_loop="$bic_media/bootsamsungloop.qmg"
    bic_meta="$bic_new/runtime/state/pair.meta"
    mkdir -p "$bic_media" "$bic_new/runtime/state" 2>/dev/null || {
        bootanim_install_log "$bic_new" "failed to create media/state directories"
        return 1
    }
    chmod 700 "$bic_new/runtime/state" 2>/dev/null || true

    bic_meta_arg="$bic_pres/no-meta"
    if [ -f "$bic_pres/pair/meta" ]; then
        bic_meta_arg="$bic_pres/pair/meta"
    fi
    if ! bootanim_inspect_pair "$bic_pres/pair/main.qmg" \
        "$bic_pres/pair/loop.qmg" "$bic_meta_arg"; then
        bootanim_install_log "$bic_new" "preserved custom pair revalidation failed; keeping stock"
        return 1
    fi
    bic_mf=$BA_MAIN_INFO_FRAMES
    bic_mfps=$BA_MAIN_INFO_FPS
    bic_lf=$BA_LOOP_INFO_FRAMES
    bic_lfps=$BA_LOOP_INFO_FPS
    bic_w=$BA_MAIN_INFO_WIDTH
    bic_h=$BA_MAIN_INFO_HEIGHT

    bic_tm="$bic_media/.bootsamsung.qmg.new.$$"
    bic_tl="$bic_media/.bootsamsungloop.qmg.new.$$"
    rm -f "$bic_tm" "$bic_tl" 2>/dev/null || true
    if ! cp "$bic_pres/pair/main.qmg" "$bic_tm" 2>/dev/null || \
       ! cp "$bic_pres/pair/loop.qmg" "$bic_tl" 2>/dev/null; then
        rm -f "$bic_tm" "$bic_tl" 2>/dev/null || true
        bootanim_install_log "$bic_new" "failed to stage preserved custom pair"
        return 1
    fi
    bootanim_label_system_file "$bic_tm"
    bootanim_label_system_file "$bic_tl"
    if ! rm -f "$bic_main" "$bic_loop" 2>/dev/null; then
        rm -f "$bic_tm" "$bic_tl" 2>/dev/null || true
        bootanim_install_log "$bic_new" "failed to clear existing custom pair paths"
        return 1
    fi
    if ! mv -f "$bic_tm" "$bic_main" 2>/dev/null; then
        rm -f "$bic_tm" "$bic_tl" 2>/dev/null || true
        bootanim_install_log "$bic_new" "failed to install preserved main QMG"
        return 1
    fi
    if ! mv -f "$bic_tl" "$bic_loop" 2>/dev/null; then
        rm -f "$bic_main" "$bic_tl" 2>/dev/null || true
        bootanim_install_log "$bic_new" "failed to install preserved loop QMG"
        return 1
    fi
    bootanim_label_system_file "$bic_main"
    bootanim_label_system_file "$bic_loop"
    if [ ! -s "$bic_main" ] || [ ! -s "$bic_loop" ]; then
        rm -f "$bic_main" "$bic_loop" 2>/dev/null || true
        bootanim_install_log "$bic_new" "installed preserved pair is empty; keeping stock"
        return 1
    fi

    bic_meta_done=0
    if [ -f "$bic_pres/pair/meta" ]; then
        if cp "$bic_pres/pair/meta" "$bic_meta.tmp.$$" 2>/dev/null; then
            chmod 600 "$bic_meta.tmp.$$" 2>/dev/null || true
            chown 0:0 "$bic_meta.tmp.$$" 2>/dev/null || true
            if mv -f "$bic_meta.tmp.$$" "$bic_meta" 2>/dev/null; then
                bic_meta_done=1
            else
                rm -f "$bic_meta.tmp.$$" 2>/dev/null || true
            fi
        fi
    fi
    if [ "$bic_meta_done" = 0 ]; then
        bic_rid=0
        bic_kind=video
        if [ -f "$bic_pres/pair/meta" ]; then
            bic_tmp=$(bootanim_meta_get "$bic_pres/pair/meta" requestId 2>/dev/null || true)
            bootanim_is_uint "$bic_tmp" && bic_rid=$bic_tmp
            bic_tmp=$(bootanim_meta_get "$bic_pres/pair/meta" sourceKind 2>/dev/null || true)
            [ -n "$bic_tmp" ] && bic_kind=$bic_tmp
        elif [ "$bic_mf" = 1 ] && [ "$bic_lf" = 1 ]; then
            bic_kind=image
        fi
        bic_saved_meta_global=$BOOTANIM_PAIR_META
        BOOTANIM_PAIR_META=$bic_meta
        if bootanim_write_pair_meta "$bic_rid" "$bic_kind" "$bic_w" "$bic_h" \
            "$(bootanim_sha256 "$bic_main")" "$(bootanim_sha256 "$bic_loop")" \
            "$bic_mf" "$bic_lf" "$bic_mfps" "$bic_lfps"; then
            bic_meta_done=1
        fi
        BOOTANIM_PAIR_META=$bic_saved_meta_global
    fi
    if [ "$bic_meta_done" != 1 ]; then
        rm -f "$bic_main" "$bic_loop" "$bic_meta" 2>/dev/null || true
        bootanim_install_log "$bic_new" "failed to restore pair metadata; keeping stock"
        return 1
    fi
    bootanim_install_log "$bic_new" "preserved valid custom bootanimation pair"
    return 0
}
