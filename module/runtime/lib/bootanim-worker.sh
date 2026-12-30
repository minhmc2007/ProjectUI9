#!/system/bin/sh
# Root worker for Custom bootanimation requests.
set -u

# When invoked by inotifyd, arguments are: event path filename.
# Ignore events for response/temp files; only the atomic request matters.
case "${3:-}" in
    '') ;;
    request) ;;
    *) exit 0 ;;
esac

WORKER_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
DETECTED_MODULE_DIR=$(CDPATH= cd -- "$WORKER_DIR/../.." && pwd)
BOOTANIM_MODULE_DIR=${BOOTANIM_MODULE_DIR:-$DETECTED_MODULE_DIR}
export BOOTANIM_MODULE_DIR

if [ -f "$WORKER_DIR/bootanim.sh" ]; then
    # shellcheck disable=SC1091
    . "$WORKER_DIR/bootanim.sh"
elif [ -f "$WORKER_DIR/../../lib/bootanim.sh" ]; then
    # shellcheck disable=SC1091
    . "$WORKER_DIR/../../lib/bootanim.sh"
else
    printf 'bootanim-worker: shared helper bootanim.sh not found\n' >&2
    exit 1
fi

R_MAIN_PREVIEW=""
R_MAIN_TYPE="image"
R_MAIN_FRAMES=0
R_MAIN_FPS=0
R_MAIN_PLAY_FPS=30
R_MAIN_W=0
R_MAIN_H=0
R_LOOP_PREVIEW=""
R_LOOP_TYPE="image"
R_LOOP_FRAMES=0
R_LOOP_FPS=0
R_LOOP_PLAY_FPS=30
R_LOOP_W=0
R_LOOP_H=0

worker_reset_result() {
    R_MAIN_PREVIEW=""
    R_MAIN_TYPE="image"
    R_MAIN_FRAMES=0
    R_MAIN_FPS=0
    R_MAIN_PLAY_FPS=30
    R_MAIN_W=0
    R_MAIN_H=0
    R_LOOP_PREVIEW=""
    R_LOOP_TYPE="image"
    R_LOOP_FRAMES=0
    R_LOOP_FPS=0
    R_LOOP_PLAY_FPS=30
    R_LOOP_W=0
    R_LOOP_H=0
}

worker_emit_response() {
    we_id=$1
    we_state=$2
    we_error=$3
    we_show=$4
    we_width=$R_MAIN_W
    if [ "$we_width" -le 0 ]; then we_width=$R_LOOP_W; fi
    we_height=$R_MAIN_H
    if [ "$we_height" -le 0 ]; then we_height=$R_LOOP_H; fi
    we_pw=0
    we_ph=0
    if [ "$we_width" -gt 0 ] && [ "$we_height" -gt 0 ]; then
        bootanim_preview_dims "$we_width" "$we_height"
        we_pw=$BA_PREVIEW_W
        we_ph=$BA_PREVIEW_H
    fi
    we_updated=$(date +%s 2>/dev/null || echo 0)
    we_content=$(printf '%s\n' \
        "id=$we_id" \
        "state=$we_state" \
        "error=$we_error" \
        "showRestore=$we_show" \
        "mainPreview=$R_MAIN_PREVIEW" \
        "loopPreview=$R_LOOP_PREVIEW" \
        "mainType=$R_MAIN_TYPE" \
        "loopType=$R_LOOP_TYPE" \
        "mainFrames=$R_MAIN_FRAMES" \
        "loopFrames=$R_LOOP_FRAMES" \
        "mainFps=$R_MAIN_FPS" \
        "loopFps=$R_LOOP_FPS" \
        "mainPlayFps=$R_MAIN_PLAY_FPS" \
        "loopPlayFps=$R_LOOP_PLAY_FPS" \
        "width=$we_width" \
        "height=$we_height" \
        "previewWidth=$we_pw" \
        "previewHeight=$we_ph" \
        "updatedAt=$we_updated")
    bootanim_write_response_atomic "$we_content"
}

worker_emit_error() {
    worker_reset_result
    worker_emit_response "$1" error "$2" false
}

worker_set_part() {
    wsp_part=$1
    wsp_qmg=$2
    wsp_frames=$3
    wsp_fps=$4
    wsp_w=$5
    wsp_h=$6
    if [ "$wsp_frames" = "1" ]; then
        wsp_type=image
    else
        wsp_type=video
    fi
    wsp_play_fps=30
    if [ "$wsp_fps" -gt 0 ]; then wsp_play_fps=$wsp_fps; fi
    BA_PV_PATH=""
    if [ -n "$wsp_qmg" ] && [ "$wsp_frames" -gt 0 ] && [ "$wsp_w" -gt 0 ] && [ "$wsp_h" -gt 0 ]; then
        bootanim_preview_one "$wsp_qmg" "$wsp_part" "$wsp_frames" "$wsp_w" "$wsp_h" >/dev/null 2>&1 || true
    fi
    if [ "$wsp_part" = "main" ]; then
        R_MAIN_PREVIEW=$BA_PV_PATH
        R_MAIN_TYPE=$wsp_type
        R_MAIN_FRAMES=$wsp_frames
        R_MAIN_FPS=$wsp_fps
        R_MAIN_PLAY_FPS=$wsp_play_fps
        R_MAIN_W=$wsp_w
        R_MAIN_H=$wsp_h
    else
        R_LOOP_PREVIEW=$BA_PV_PATH
        R_LOOP_TYPE=$wsp_type
        R_LOOP_FRAMES=$wsp_frames
        R_LOOP_FPS=$wsp_fps
        R_LOOP_PLAY_FPS=$wsp_play_fps
        R_LOOP_W=$wsp_w
        R_LOOP_H=$wsp_h
    fi
}

worker_emit_stock_state() {
    wes_id=$1
    worker_reset_result
    bootanim_resolve_stock >/dev/null 2>&1 || true
    wes_mframes=0; wes_mfps=0; wes_mw=0; wes_mh=0; wes_mqmg=""
    if [ -n "${BA_STOCK_MAIN:-}" ] && bootanim_validate_qmg "$BA_STOCK_MAIN" 0; then
        wes_mqmg=$BA_STOCK_MAIN
        wes_mframes=$BA_QMG_FRAMES
        wes_mfps=$BA_QMG_FPS
        wes_mw=$BA_QMG_WIDTH
        wes_mh=$BA_QMG_HEIGHT
    fi
    wes_lframes=0; wes_lfps=0; wes_lw=0; wes_lh=0; wes_lqmg=""
    if [ -n "${BA_STOCK_LOOP:-}" ] && bootanim_validate_qmg "$BA_STOCK_LOOP" 0; then
        wes_lqmg=$BA_STOCK_LOOP
        wes_lframes=$BA_QMG_FRAMES
        wes_lfps=$BA_QMG_FPS
        wes_lw=$BA_QMG_WIDTH
        wes_lh=$BA_QMG_HEIGHT
    fi
    worker_set_part main "$wes_mqmg" "$wes_mframes" "$wes_mfps" "$wes_mw" "$wes_mh"
    worker_set_part loop "$wes_lqmg" "$wes_lframes" "$wes_lfps" "$wes_lw" "$wes_lh"
    worker_emit_response "$wes_id" stock "" false
}

worker_emit_custom_state() {
    wec_id=$1
    worker_reset_result
    worker_set_part main "$BOOTANIM_MAIN_FILE" "$BA_MAIN_INFO_FRAMES" \
        "$BA_MAIN_INFO_FPS" "$BA_MAIN_INFO_WIDTH" "$BA_MAIN_INFO_HEIGHT"
    worker_set_part loop "$BOOTANIM_LOOP_FILE" "$BA_LOOP_INFO_FRAMES" \
        "$BA_LOOP_INFO_FPS" "$BA_LOOP_INFO_WIDTH" "$BA_LOOP_INFO_HEIGHT"
    worker_emit_response "$wec_id" custom "" true
}

worker_handle_status() {
    whs_id=$1
    if ! bootanim_require_binaries; then
        worker_emit_error "$whs_id" convert_failed
        return 0
    fi
    bootanim_check_custom_pair >/dev/null 2>&1
    whs_pair=$?
    if [ "$whs_pair" -eq 0 ]; then
        worker_emit_custom_state "$whs_id"
        return 0
    fi
    if [ "$whs_pair" -eq 2 ]; then
        worker_emit_stock_state "$whs_id"
        return 0
    fi
    if ! bootanim_remove_custom_pair >/dev/null 2>&1; then
        worker_emit_error "$whs_id" restore_failed
        return 0
    fi
    worker_emit_stock_state "$whs_id"
    return 0
}

worker_cleanup_input_for_request() {
    wci_id=$1
    wci_input=$2
    wci_cur=$(bootanim_current_request_id 2>/dev/null || true)
    if [ -n "$wci_cur" ] && [ "$wci_cur" != "$wci_id" ]; then
        return 0
    fi
    case "$wci_input" in
        "$BOOTANIM_REQUEST_DIR"/*)
            wci_rest=${wci_input#"$BOOTANIM_REQUEST_DIR"/}
            case "$wci_rest" in
                ''|*/*|.*) return 0 ;;
            esac
            if [ -f "$wci_input" ] && [ ! -L "$wci_input" ]; then
                rm -f "$wci_input" 2>/dev/null || true
            fi
            ;;
    esac
    return 0
}

worker_rollback_pair() {
    wrb_backup=$1
    wrb_had_main=$2
    wrb_had_loop=$3
    wrb_had_meta=$4
    rm -f "$BOOTANIM_MAIN_FILE" "$BOOTANIM_LOOP_FILE" "$BOOTANIM_PAIR_META" 2>/dev/null || true
    if [ "$wrb_had_main" = 1 ] && [ -f "$wrb_backup/main" ]; then
        cp -p "$wrb_backup/main" "$BOOTANIM_MAIN_FILE" 2>/dev/null || true
        bootanim_label_system_file "$BOOTANIM_MAIN_FILE"
    fi
    if [ "$wrb_had_loop" = 1 ] && [ -f "$wrb_backup/loop" ]; then
        cp -p "$wrb_backup/loop" "$BOOTANIM_LOOP_FILE" 2>/dev/null || true
        bootanim_label_system_file "$BOOTANIM_LOOP_FILE"
    fi
    if [ "$wrb_had_meta" = 1 ] && [ -f "$wrb_backup/meta" ]; then
        cp -p "$wrb_backup/meta" "$BOOTANIM_PAIR_META" 2>/dev/null || true
    fi
    return 0
}

worker_convert_fail() {
    wcf_id=$1
    wcf_tmp=$2
    wcf_input=$3
    rm -rf "$wcf_tmp" 2>/dev/null || true
    worker_emit_error "$wcf_id" convert_failed
    worker_cleanup_input_for_request "$wcf_id" "$wcf_input"
    return 0
}

worker_handle_convert() {
    whc_id=$1
    whc_kind=$BA_REQ_KIND
    whc_fps=$BA_REQ_FPS
    whc_input=$BA_REQ_INPUT
    whc_part=$BA_REQ_PART
    [ -n "$whc_part" ] || whc_part=both

    if ! bootanim_require_binaries; then
        worker_emit_error "$whc_id" convert_failed
        return 0
    fi
    case "$whc_kind" in
        image)
            if [ -n "$whc_fps" ]; then
                worker_emit_error "$whc_id" invalid_fps
                worker_cleanup_input_for_request "$whc_id" "$whc_input"
                return 0
            fi
            ;;
        video)
            if ! bootanim_validate_fps "$whc_fps"; then
                worker_emit_error "$whc_id" invalid_fps
                worker_cleanup_input_for_request "$whc_id" "$whc_input"
                return 0
            fi
            ;;
        *)
            worker_emit_error "$whc_id" unsupported_media
            worker_cleanup_input_for_request "$whc_id" "$whc_input"
            return 0
            ;;
    esac
    case "$whc_part" in
        both|main|loop) ;;
        *)
            worker_emit_error "$whc_id" unsupported_media
            worker_cleanup_input_for_request "$whc_id" "$whc_input"
            return 0
            ;;
    esac

    if ! bootanim_validate_input_path "$whc_input"; then
        worker_emit_error "$whc_id" unsupported_media
        worker_cleanup_input_for_request "$whc_id" "$whc_input"
        return 0
    fi
    if ! bootanim_probe_input "$whc_input"; then
        worker_emit_error "$whc_id" unsupported_media
        worker_cleanup_input_for_request "$whc_id" "$whc_input"
        return 0
    fi
    if ! bootanim_screen_size; then
        worker_emit_error "$whc_id" unsupported_media
        worker_cleanup_input_for_request "$whc_id" "$whc_input"
        return 0
    fi
    whc_w=$BA_SCREEN_W
    whc_h=$BA_SCREEN_H
    if ! bootanim_check_free_space "$BOOTANIM_REQUEST_DIR/work"; then
        worker_emit_error "$whc_id" no_space
        worker_cleanup_input_for_request "$whc_id" "$whc_input"
        return 0
    fi

    whc_tmp="$BOOTANIM_REQUEST_DIR/work/convert-$whc_id-$$"
    rm -rf "$whc_tmp" 2>/dev/null || true
    if ! mkdir -p "$whc_tmp" 2>/dev/null; then
        worker_emit_error "$whc_id" convert_failed
        worker_cleanup_input_for_request "$whc_id" "$whc_input"
        return 0
    fi

    whc_mrc=0
    whc_lrc=0
    if [ "$whc_kind" = image ]; then
        if [ "$whc_part" != loop ]; then
            bootanim_openqmg --image --fit --width "$whc_w" --height "$whc_h" \
                --fps 1 --qmg-version 15 "$whc_input" "$whc_tmp/main.qmg" >/dev/null 2>&1
            whc_mrc=$?
        fi
        if [ "$whc_part" != main ]; then
            bootanim_openqmg --image --fit --width "$whc_w" --height "$whc_h" \
                --fps 1 --qmg-version 15 "$whc_input" "$whc_tmp/loop.qmg" >/dev/null 2>&1
            whc_lrc=$?
        fi
    else
        if [ "$whc_part" != loop ]; then
            bootanim_openqmg --fit --width "$whc_w" --height "$whc_h" \
                --fps "$whc_fps" --qmg-version 15 "$whc_input" "$whc_tmp/main.qmg" >/dev/null 2>&1
            whc_mrc=$?
        fi
        if [ "$whc_part" != main ]; then
            bootanim_openqmg --fit --width "$whc_w" --height "$whc_h" \
                --fps "$whc_fps" --qmg-version 15 "$whc_input" "$whc_tmp/loop.qmg" >/dev/null 2>&1
            whc_lrc=$?
        fi
    fi
    if [ "$whc_mrc" -ne 0 ] || [ "$whc_lrc" -ne 0 ]; then
        worker_convert_fail "$whc_id" "$whc_tmp" "$whc_input"
        return 0
    fi

    whc_mf=0; whc_mfps=0; whc_mw=0; whc_mh=0
    whc_lf=0; whc_lfps=0
    if [ "$whc_part" != loop ]; then
        if ! bootanim_validate_qmg "$whc_tmp/main.qmg" 1; then
            worker_convert_fail "$whc_id" "$whc_tmp" "$whc_input"
            return 0
        fi
        whc_mf=$BA_QMG_FRAMES
        whc_mfps=$BA_QMG_FPS
        whc_mw=$BA_QMG_WIDTH
        whc_mh=$BA_QMG_HEIGHT
        if [ "$whc_mw" != "$whc_w" ] || [ "$whc_mh" != "$whc_h" ]; then
            worker_convert_fail "$whc_id" "$whc_tmp" "$whc_input"
            return 0
        fi
        if [ "$whc_kind" = image ] && [ "$whc_mf" != 1 ]; then
            worker_convert_fail "$whc_id" "$whc_tmp" "$whc_input"
            return 0
        fi
        if [ "$whc_kind" = video ] && [ "$whc_mfps" != "$whc_fps" ]; then
            worker_convert_fail "$whc_id" "$whc_tmp" "$whc_input"
            return 0
        fi
    fi
    if [ "$whc_part" != main ]; then
        if ! bootanim_validate_qmg "$whc_tmp/loop.qmg" 1; then
            worker_convert_fail "$whc_id" "$whc_tmp" "$whc_input"
            return 0
        fi
        whc_lf=$BA_QMG_FRAMES
        whc_lfps=$BA_QMG_FPS
        whc_lw=$BA_QMG_WIDTH
        whc_lh=$BA_QMG_HEIGHT
        if [ "$whc_lw" != "$whc_w" ] || [ "$whc_lh" != "$whc_h" ]; then
            worker_convert_fail "$whc_id" "$whc_tmp" "$whc_input"
            return 0
        fi
        if [ "$whc_kind" = image ] && [ "$whc_lf" != 1 ]; then
            worker_convert_fail "$whc_id" "$whc_tmp" "$whc_input"
            return 0
        fi
        if [ "$whc_kind" = video ] && [ "$whc_lfps" != "$whc_fps" ]; then
            worker_convert_fail "$whc_id" "$whc_tmp" "$whc_input"
            return 0
        fi
    fi

    if [ "$whc_part" = main ]; then
        whc_fb=""
        if [ -f "$BOOTANIM_LOOP_FILE" ] && [ ! -L "$BOOTANIM_LOOP_FILE" ] && \
           bootanim_validate_qmg "$BOOTANIM_LOOP_FILE" 0 && \
           [ "$BA_QMG_WIDTH" = "$whc_w" ] && [ "$BA_QMG_HEIGHT" = "$whc_h" ]; then
            whc_fb=$BOOTANIM_LOOP_FILE
        else
            bootanim_resolve_stock >/dev/null 2>&1 || true
            if [ -n "${BA_STOCK_LOOP:-}" ] && bootanim_validate_qmg "$BA_STOCK_LOOP" 0 && \
               [ "$BA_QMG_WIDTH" = "$whc_w" ] && [ "$BA_QMG_HEIGHT" = "$whc_h" ]; then
                whc_fb=$BA_STOCK_LOOP
            fi
        fi
        if [ -z "$whc_fb" ] || ! cp "$whc_fb" "$whc_tmp/loop.qmg" 2>/dev/null || \
           ! bootanim_validate_qmg "$whc_tmp/loop.qmg" 0; then
            worker_convert_fail "$whc_id" "$whc_tmp" "$whc_input"
            return 0
        fi
        whc_lf=$BA_QMG_FRAMES
        whc_lfps=$BA_QMG_FPS
    fi
    if [ "$whc_part" = loop ]; then
        whc_fb=""
        if [ -f "$BOOTANIM_MAIN_FILE" ] && [ ! -L "$BOOTANIM_MAIN_FILE" ] && \
           bootanim_validate_qmg "$BOOTANIM_MAIN_FILE" 0 && \
           [ "$BA_QMG_WIDTH" = "$whc_w" ] && [ "$BA_QMG_HEIGHT" = "$whc_h" ]; then
            whc_fb=$BOOTANIM_MAIN_FILE
        else
            bootanim_resolve_stock >/dev/null 2>&1 || true
            if [ -n "${BA_STOCK_MAIN:-}" ] && bootanim_validate_qmg "$BA_STOCK_MAIN" 0 && \
               [ "$BA_QMG_WIDTH" = "$whc_w" ] && [ "$BA_QMG_HEIGHT" = "$whc_h" ]; then
                whc_fb=$BA_STOCK_MAIN
            fi
        fi
        if [ -z "$whc_fb" ] || ! cp "$whc_fb" "$whc_tmp/main.qmg" 2>/dev/null || \
           ! bootanim_validate_qmg "$whc_tmp/main.qmg" 0; then
            worker_convert_fail "$whc_id" "$whc_tmp" "$whc_input"
            return 0
        fi
        whc_mf=$BA_QMG_FRAMES
        whc_mfps=$BA_QMG_FPS
    fi

    whc_cur=$(bootanim_current_request_id 2>/dev/null || true)
    if [ -n "$whc_cur" ] && [ "$whc_cur" -gt "$whc_id" ]; then
        rm -rf "$whc_tmp" 2>/dev/null || true
        return 10
    fi

    whc_backup="$whc_tmp/backup"
    mkdir -p "$whc_backup" 2>/dev/null || {
        rm -rf "$whc_tmp" 2>/dev/null || true
        worker_emit_error "$whc_id" convert_failed
        worker_cleanup_input_for_request "$whc_id" "$whc_input"
        return 0
    }
    whc_had_main=0; whc_had_loop=0; whc_had_meta=0
    if [ -e "$BOOTANIM_MAIN_FILE" ] || [ -L "$BOOTANIM_MAIN_FILE" ]; then
        if [ -f "$BOOTANIM_MAIN_FILE" ] && [ ! -L "$BOOTANIM_MAIN_FILE" ]; then
            cp -p "$BOOTANIM_MAIN_FILE" "$whc_backup/main" 2>/dev/null || {
                rm -rf "$whc_tmp"; worker_emit_error "$whc_id" convert_failed
                worker_cleanup_input_for_request "$whc_id" "$whc_input"; return 0
            }
            whc_had_main=1
        fi
    fi
    if [ -e "$BOOTANIM_LOOP_FILE" ] || [ -L "$BOOTANIM_LOOP_FILE" ]; then
        if [ -f "$BOOTANIM_LOOP_FILE" ] && [ ! -L "$BOOTANIM_LOOP_FILE" ]; then
            cp -p "$BOOTANIM_LOOP_FILE" "$whc_backup/loop" 2>/dev/null || {
                rm -rf "$whc_tmp"; worker_emit_error "$whc_id" convert_failed
                worker_cleanup_input_for_request "$whc_id" "$whc_input"; return 0
            }
            whc_had_loop=1
        fi
    fi
    if [ -f "$BOOTANIM_PAIR_META" ] && [ ! -L "$BOOTANIM_PAIR_META" ]; then
        if cp -p "$BOOTANIM_PAIR_META" "$whc_backup/meta" 2>/dev/null; then
            whc_had_meta=1
        fi
    fi

    mkdir -p "$BOOTANIM_MEDIA_DIR" 2>/dev/null || {
        rm -rf "$whc_tmp"; worker_emit_error "$whc_id" convert_failed
        worker_cleanup_input_for_request "$whc_id" "$whc_input"; return 0
    }
    whc_new_main="$BOOTANIM_MEDIA_DIR/.bootsamsung.qmg.new.$$"
    whc_new_loop="$BOOTANIM_MEDIA_DIR/.bootsamsungloop.qmg.new.$$"
    rm -f "$whc_new_main" "$whc_new_loop" 2>/dev/null || true
    if ! cp "$whc_tmp/main.qmg" "$whc_new_main" 2>/dev/null || \
       ! cp "$whc_tmp/loop.qmg" "$whc_new_loop" 2>/dev/null; then
        rm -f "$whc_new_main" "$whc_new_loop" 2>/dev/null || true
        rm -rf "$whc_tmp" 2>/dev/null || true
        worker_emit_error "$whc_id" convert_failed
        worker_cleanup_input_for_request "$whc_id" "$whc_input"
        return 0
    fi
    bootanim_label_system_file "$whc_new_main"
    bootanim_label_system_file "$whc_new_loop"

    whc_cur=$(bootanim_current_request_id 2>/dev/null || true)
    if [ -n "$whc_cur" ] && [ "$whc_cur" -gt "$whc_id" ]; then
        rm -f "$whc_new_main" "$whc_new_loop" 2>/dev/null || true
        rm -rf "$whc_tmp" 2>/dev/null || true
        return 10
    fi

    whc_commit_ok=1
    if [ -d "$BOOTANIM_MAIN_FILE" ] || [ -L "$BOOTANIM_MAIN_FILE" ]; then
        rm -rf "$BOOTANIM_MAIN_FILE" 2>/dev/null || whc_commit_ok=0
    fi
    if [ "$whc_commit_ok" = 1 ] && ! mv -f "$whc_new_main" "$BOOTANIM_MAIN_FILE" 2>/dev/null; then
        whc_commit_ok=0
    fi
    if [ "$whc_commit_ok" = 1 ]; then
        if [ -d "$BOOTANIM_LOOP_FILE" ] || [ -L "$BOOTANIM_LOOP_FILE" ]; then
            rm -rf "$BOOTANIM_LOOP_FILE" 2>/dev/null || whc_commit_ok=0
        fi
    fi
    if [ "$whc_commit_ok" = 1 ] && ! mv -f "$whc_new_loop" "$BOOTANIM_LOOP_FILE" 2>/dev/null; then
        whc_commit_ok=0
    fi
    if [ "$whc_commit_ok" = 1 ]; then
        bootanim_label_system_file "$BOOTANIM_MAIN_FILE"
        bootanim_label_system_file "$BOOTANIM_LOOP_FILE"
        if [ ! -f "$BOOTANIM_MAIN_FILE" ] || [ ! -f "$BOOTANIM_LOOP_FILE" ] || \
           [ ! -s "$BOOTANIM_MAIN_FILE" ] || [ ! -s "$BOOTANIM_LOOP_FILE" ]; then
            whc_commit_ok=0
        fi
    fi
    if [ "$whc_commit_ok" = 1 ]; then
        if ! bootanim_write_pair_meta "$whc_id" "$whc_kind" "$whc_w" "$whc_h" \
            "$(bootanim_sha256 "$BOOTANIM_MAIN_FILE")" \
            "$(bootanim_sha256 "$BOOTANIM_LOOP_FILE")" \
            "$whc_mf" "$whc_lf" "$whc_mfps" "$whc_lfps"; then
            whc_commit_ok=0
        fi
    fi
    if [ "$whc_commit_ok" != 1 ]; then
        rm -f "$whc_new_main" "$whc_new_loop" 2>/dev/null || true
        worker_rollback_pair "$whc_backup" "$whc_had_main" "$whc_had_loop" "$whc_had_meta"
        rm -rf "$whc_tmp" 2>/dev/null || true
        worker_emit_error "$whc_id" convert_failed
        worker_cleanup_input_for_request "$whc_id" "$whc_input"
        return 0
    fi

    rm -f "$whc_new_main" "$whc_new_loop" 2>/dev/null || true
    rm -rf "$whc_tmp" 2>/dev/null || true
    worker_reset_result
    worker_set_part main "$BOOTANIM_MAIN_FILE" "$whc_mf" "$whc_mfps" "$whc_w" "$whc_h"
    worker_set_part loop "$BOOTANIM_LOOP_FILE" "$whc_lf" "$whc_lfps" "$whc_w" "$whc_h"
    worker_emit_response "$whc_id" custom "" true
    worker_cleanup_input_for_request "$whc_id" "$whc_input"
    return 0
}

worker_handle_restore() {
    whr_id=$1
    whr_tmp="$BOOTANIM_REQUEST_DIR/work/restore-$whr_id-$$"
    rm -rf "$whr_tmp" 2>/dev/null || true
    mkdir -p "$whr_tmp" 2>/dev/null || {
        worker_emit_error "$whr_id" restore_failed
        return 0
    }
    whr_cur=$(bootanim_current_request_id 2>/dev/null || true)
    if [ -n "$whr_cur" ] && [ "$whr_cur" -gt "$whr_id" ]; then
        rm -rf "$whr_tmp" 2>/dev/null || true
        return 10
    fi
    whr_had_main=0; whr_had_loop=0; whr_had_meta=0
    if [ -f "$BOOTANIM_MAIN_FILE" ] && [ ! -L "$BOOTANIM_MAIN_FILE" ]; then
        if cp -p "$BOOTANIM_MAIN_FILE" "$whr_tmp/main" 2>/dev/null; then
            whr_had_main=1
        else
            rm -rf "$whr_tmp"; worker_emit_error "$whr_id" restore_failed; return 0
        fi
    fi
    if [ -f "$BOOTANIM_LOOP_FILE" ] && [ ! -L "$BOOTANIM_LOOP_FILE" ]; then
        if cp -p "$BOOTANIM_LOOP_FILE" "$whr_tmp/loop" 2>/dev/null; then
            whr_had_loop=1
        else
            rm -rf "$whr_tmp"; worker_emit_error "$whr_id" restore_failed; return 0
        fi
    fi
    if [ -f "$BOOTANIM_PAIR_META" ] && [ ! -L "$BOOTANIM_PAIR_META" ]; then
        if cp -p "$BOOTANIM_PAIR_META" "$whr_tmp/meta" 2>/dev/null; then
            whr_had_meta=1
        fi
    fi
    whr_cur=$(bootanim_current_request_id 2>/dev/null || true)
    if [ -n "$whr_cur" ] && [ "$whr_cur" -gt "$whr_id" ]; then
        rm -rf "$whr_tmp" 2>/dev/null || true
        return 10
    fi
    whr_rm_ok=1
    if [ -e "$BOOTANIM_MAIN_FILE" ] || [ -L "$BOOTANIM_MAIN_FILE" ]; then
        rm -f "$BOOTANIM_MAIN_FILE" 2>/dev/null || whr_rm_ok=0
    fi
    if [ -e "$BOOTANIM_LOOP_FILE" ] || [ -L "$BOOTANIM_LOOP_FILE" ]; then
        rm -f "$BOOTANIM_LOOP_FILE" 2>/dev/null || whr_rm_ok=0
    fi
    if [ -e "$BOOTANIM_PAIR_META" ] || [ -L "$BOOTANIM_PAIR_META" ]; then
        rm -f "$BOOTANIM_PAIR_META" 2>/dev/null || whr_rm_ok=0
    fi
    if [ "$whr_rm_ok" != 1 ] || [ -e "$BOOTANIM_MAIN_FILE" ] || [ -L "$BOOTANIM_MAIN_FILE" ] || \
       [ -e "$BOOTANIM_LOOP_FILE" ] || [ -L "$BOOTANIM_LOOP_FILE" ]; then
        rm -f "$BOOTANIM_MAIN_FILE" "$BOOTANIM_LOOP_FILE" "$BOOTANIM_PAIR_META" 2>/dev/null || true
        if [ "$whr_had_main" = 1 ] && [ -f "$whr_tmp/main" ]; then
            cp -p "$whr_tmp/main" "$BOOTANIM_MAIN_FILE" 2>/dev/null || true
            bootanim_label_system_file "$BOOTANIM_MAIN_FILE"
        fi
        if [ "$whr_had_loop" = 1 ] && [ -f "$whr_tmp/loop" ]; then
            cp -p "$whr_tmp/loop" "$BOOTANIM_LOOP_FILE" 2>/dev/null || true
            bootanim_label_system_file "$BOOTANIM_LOOP_FILE"
        fi
        if [ "$whr_had_meta" = 1 ] && [ -f "$whr_tmp/meta" ]; then
            cp -p "$whr_tmp/meta" "$BOOTANIM_PAIR_META" 2>/dev/null || true
        fi
        rm -rf "$whr_tmp" 2>/dev/null || true
        worker_emit_error "$whr_id" restore_failed
        return 0
    fi
    rm -rf "$whr_tmp" 2>/dev/null || true
    worker_emit_stock_state "$whr_id"
    return 0
}

worker_process_request() {
    wpr_rc=0
    case "$BA_REQ_COMMAND" in
        status)
            worker_handle_status "$BA_REQ_ID"
            ;;
        convert)
            worker_handle_convert "$BA_REQ_ID"
            wpr_rc=$?
            ;;
        restore)
            worker_handle_restore "$BA_REQ_ID"
            wpr_rc=$?
            ;;
        *)
            worker_emit_error "$BA_REQ_ID" unsupported_media
            ;;
    esac
    return "$wpr_rc"
}

bootanim_ensure_dirs || exit 1
if ! bootanim_lock_acquire; then
    if bootanim_read_request >/dev/null 2>&1; then
        w_last=$(bootanim_read_last_id 2>/dev/null || true)
        bootanim_is_uint "$w_last" || w_last=0
        if bootanim_uint_gt "$BA_REQ_ID" "$w_last"; then
            worker_emit_error "$BA_REQ_ID" busy
        fi
    fi
    exit 0
fi
trap 'bootanim_lock_release' 0 1 2 15
bootanim_cleanup_stale

while :; do
    if ! bootanim_read_request; then
        w_id=$(awk -F= '$1 == "id" { sub(/^[^=]*=/, ""); gsub(/\r$/, ""); print; exit }' \
            "$BOOTANIM_REQUEST_DIR/request" 2>/dev/null || true)
        bootanim_is_uint "$w_id" || w_id=0
        worker_emit_error "$w_id" unsupported_media
        break
    fi
    w_req=$BA_REQ_ID
    w_last=$(bootanim_read_last_id 2>/dev/null || true)
    bootanim_is_uint "$w_last" || w_last=0
    if ! bootanim_uint_gt "$w_req" "$w_last"; then
        break
    fi
    w_cur=$(bootanim_current_request_id 2>/dev/null || true)
    if [ -n "$w_cur" ] && bootanim_uint_gt "$w_cur" "$w_req"; then
        continue
    fi
    worker_process_request
    w_rc=$?
    if [ "$w_rc" = 10 ]; then
        continue
    fi
    bootanim_write_last_id "$w_req" 2>/dev/null || true
    w_cur=$(bootanim_current_request_id 2>/dev/null || true)
    if [ -n "$w_cur" ] && bootanim_uint_gt "$w_cur" "$w_req"; then
        continue
    fi
    break
done
exit 0
