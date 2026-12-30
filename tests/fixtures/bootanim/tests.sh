# Offline boot animation tests, sourced by tests/run.sh.
BA_FIX="$ROOT/tests/fixtures/bootanim"
BA_CNT=0

ba_case() {
    BA_CNT=$((BA_CNT + 1))
    BA_DIR="$TMP/bootanim-$BA_CNT"
    rm -rf "$BA_DIR"
    mkdir -p "$BA_DIR/request/preview" "$BA_DIR/module/runtime/bin" \
        "$BA_DIR/module/runtime/state" "$BA_DIR/module/runtime/stock" \
        "$BA_DIR/module/system/media" "$BA_DIR/live"
    cp "$BA_FIX/bin/"* "$BA_DIR/module/runtime/bin/"
    chmod 755 "$BA_DIR/module/runtime/bin/"*
    cp "$BA_FIX/pairs/stock-main.qmg" "$BA_DIR/module/runtime/stock/bootsamsung.qmg"
    cp "$BA_FIX/pairs/stock-loop.qmg" "$BA_DIR/module/runtime/stock/bootsamsungloop.qmg"
    cp "$BA_FIX/pairs/stock-main.qmg" "$BA_DIR/live/bootsamsung.qmg"
    cp "$BA_FIX/pairs/stock-loop.qmg" "$BA_DIR/live/bootsamsungloop.qmg"
    BA_SHIM_LOG="$BA_DIR/shim.log"
}

ba_worker_env() {
    ba_req_text=$1
    shift
    printf '%s' "$ba_req_text" > "$BA_DIR/request/request"
    env BOOTANIM_REQUEST_DIR="$BA_DIR/request" \
        BOOTANIM_MODULE_DIR="$BA_DIR/module" \
        BOOTANIM_LIVE_MEDIA_DIR="$BA_DIR/live" \
        BOOTANIM_SCREEN_SIZE=1080x2340 \
        BOOTANIM_SHIM_LOG="$BA_SHIM_LOG" \
        "$@" sh "$ROOT/module/runtime/lib/bootanim-worker.sh"
}

ba_worker() {
    ba_worker_env "$1"
}

ba_main_path() {
    printf '%s\n' "$BA_DIR/module/system/media/bootsamsung.qmg"
}
ba_loop_path() {
    printf '%s\n' "$BA_DIR/module/system/media/bootsamsungloop.qmg"
}

ba_resp() {
    awk -F= -v k="$1" '$1 == k { sub(/^[^=]*=/, ""); print; exit }' \
        "$BA_DIR/request/response" 2>/dev/null
}

ba_req_status() {
    printf 'id=%s\ncommand=status\n' "$1"
}

ba_place_custom() {
    mkdir -p "$BA_DIR/module/system/media"
    cp "$BA_FIX/pairs/custom-main.qmg" "$(ba_main_path)"
    cp "$BA_FIX/pairs/custom-loop.qmg" "$(ba_loop_path)"
    chmod 644 "$(ba_main_path)" "$(ba_loop_path)"
}

# Repository and patch invariants.
seq_expected=$(printf '%s\n' \
    'patch=settings-projectui/res/0006-add-unlock-animation-options.patch' \
    'patch=settings-projectui/smali/0006-add-unlock-animation-choices.patch' \
    'patch=settings-projectui/res/0007-add-more-and-boot-animation-entry.patch' \
    'patch=settings-projectui/smali/0007-add-more-fragment.patch' \
    'patch=settings-projectui/res/0008-add-boot-animation-page.patch' \
    'patch=settings-projectui/smali/0008-add-boot-animation-fragment.patch')
seq_actual=$(grep -E '^patch=settings-projectui/(res|smali)/000[678]' \
    "$ROOT/module/patches/oneui9/manifest.conf" | head -6)
check "bootanim manifest 0007/0008 follow 0006 in order" [ "$seq_actual" = "$seq_expected" ]
for ba_patch in \
    settings-projectui/res/0007-add-more-and-boot-animation-entry.patch \
    settings-projectui/smali/0007-add-more-fragment.patch \
    settings-projectui/res/0008-add-boot-animation-page.patch \
    settings-projectui/smali/0008-add-boot-animation-fragment.patch; do
    check "bootanim patch exists: $ba_patch" [ -s "$ROOT/module/patches/oneui9/$ba_patch" ]
done
ba_res7="$ROOT/module/patches/oneui9/settings-projectui/res/0007-add-more-and-boot-animation-entry.patch"
ba_res8="$ROOT/module/patches/oneui9/settings-projectui/res/0008-add-boot-animation-page.patch"
ba_sm8="$ROOT/module/patches/oneui9/settings-projectui/smali/0008-add-boot-animation-fragment.patch"
check_contains "bootanim reuses stock More resource" "$(cat "$ba_res7")" '0x7f152c5f'
check_contains "bootanim names Custom bootanimation" "$(cat "$ba_res7")" 'Custom bootanimation'
check_contains "bootanim reuses stock Restore resource" "$(cat "$ba_res8")" '0x7f152584'
check_contains "bootanim exact success toast string" "$(cat "$ba_res8")" 'Will be apply in the next boot'
check_contains "bootanim opening choose label" "$(cat "$ba_res8")" 'Choose opening'
check_contains "bootanim loop choose label" "$(cat "$ba_res8")" 'Choose loop'
check_contains "bootanim layout has main preview" "$(cat "$ba_res8")" 'projectui_preview_main'
check_contains "bootanim layout has loop preview" "$(cat "$ba_res8")" 'projectui_preview_loop'
check_contains "bootanim layout has opening choose action" "$(cat "$ba_res8")" 'projectui_choose_main'
check_contains "bootanim layout has loop choose action" "$(cat "$ba_res8")" 'projectui_choose_loop'
check_contains "bootanim layout has restore action" "$(cat "$ba_res8")" 'projectui_restore'
check_contains "bootanim choose action uses One UI primary round button" "$(cat "$ba_res8")" 'style="@style/ColorRoundButtonStyle"'
check_contains "bootanim restore action uses One UI secondary round button" "$(cat "$ba_res8")" 'style="@style/RoundButtonStyle"'
if grep -Eq '<string name="(more|restore)">' "$ba_res8"; then
    bad "bootanim does not duplicate stock More/Restore strings"
else
    ok "bootanim does not duplicate stock More/Restore strings"
fi
check_contains "bootanim fragment has opening choose button" "$(cat "$ba_sm8")" 'mChooseMainButton'
check_contains "bootanim fragment has loop choose button" "$(cat "$ba_sm8")" 'mChooseLoopButton'
check_contains "bootanim fragment sends selected part" "$(cat "$ba_sm8")" '"\npart="'
check_contains "bootanim fragment uses FileObserver" "$(cat "$ba_sm8")" 'Landroid/os/FileObserver;'
check_contains "bootanim observer removeCallbacks uses void signature" "$(cat "$ba_sm8")" 'removeCallbacks(Ljava/lang/Runnable;)V'
check_contains "bootanim fragment fits its layout inside the visible window" "$(cat "$ba_sm8")" 'onGlobalLayout()V'
check_contains "bootanim fragment fits on layout changes" "$(cat "$ba_sm8")" 'OnLayoutChangeListener;'
if grep -q 'bootanim_preview_clean' "$ROOT/module/runtime/lib/bootanim-worker.sh" "$ROOT/module/lib/bootanim.sh"; then
    bad "bootanim does not delete live previews before replacement"
else
    ok "bootanim does not delete live previews before replacement"
fi
check_contains "bootanim fragment uses document picker" "$(cat "$ba_sm8")" 'android.intent.action.OPEN_DOCUMENT'
check_contains "bootanim staged media keeps picked extension" "$(cat "$ba_sm8")" 'const/4 v7, 0x1'
check_contains "bootanim staged media falls back to kind extension only when missing" "$(cat "$ba_sm8")" 'if-nez v7, :kind_done'
if grep -q -- '--enable-muxer=.*rawvideo' "$ROOT/scripts/native.sh" && \
   grep -q -- '--enable-encoder=.*rawvideo' "$ROOT/scripts/native.sh"; then
    ok "bootanim native ffmpeg enables rawvideo muxer and encoder"
else
    bad "bootanim native ffmpeg enables rawvideo muxer and encoder"
fi
if grep -q -- '--enable-demuxer=.*image_jpeg_pipe.*image_png_pipe.*image_webp_pipe' "$ROOT/scripts/native.sh"; then
    ok "bootanim native ffmpeg enables content-probed image demuxers"
else
    bad "bootanim native ffmpeg enables content-probed image demuxers"
fi
if grep -Eq 'Thread;->sleep|while.*(request|response)' "$ba_sm8"; then
    bad "bootanim fragment avoids polling loops"
else
    ok "bootanim fragment avoids polling loops"
fi
for ba_sh in "$ROOT/module/lib/bootanim.sh" \
    "$ROOT/module/runtime/lib/bootanim-worker.sh" \
    "$ROOT/module/service.sh" "$ROOT/module/post-fs-data.sh" \
    "$ROOT/module/customize.sh" "$ROOT/scripts/native.sh" \
    "$ROOT/scripts/build.sh"; do
    if sh -n "$ba_sh" 2>/dev/null; then
        ok "sh syntax: ${ba_sh#"$ROOT/"}"
    else
        bad "sh syntax: ${ba_sh#"$ROOT/"}"
    fi
done
check_contains "service watcher uses inotifyd" "$(cat "$ROOT/module/service.sh")" 'inotifyd'
check_contains "post-fs-data labels custom main" \
    "$(cat "$ROOT/module/post-fs-data.sh")" \
    'relabel "$MODDIR/system/media/bootsamsung.qmg" u:object_r:system_file:s0'
check_contains "post-fs-data labels custom loop" \
    "$(cat "$ROOT/module/post-fs-data.sh")" \
    'relabel "$MODDIR/system/media/bootsamsungloop.qmg" u:object_r:system_file:s0'

# post-fs-data runtime behavior with a logging chcon.
PFD_DIR="$TMP/bootanim-pfd"
PFD_BIN="$PFD_DIR/bin"
PFD_LOG="$PFD_DIR/chcon.log"
rm -rf "$PFD_DIR"
mkdir -p "$PFD_BIN" "$PFD_DIR/system/media"
cp "$ROOT/module/post-fs-data.sh" "$PFD_DIR/post-fs-data.sh"
printf 'QMG15\n' > "$PFD_DIR/system/media/bootsamsung.qmg"
printf 'QMG15\n' > "$PFD_DIR/system/media/bootsamsungloop.qmg"
printf '#!/bin/sh\nprintf "%%s\\n" "$*" >> "%s"\nexit 0\n' "$PFD_LOG" > "$PFD_BIN/chcon"
chmod 755 "$PFD_BIN/chcon"
if PATH="$PFD_BIN:$PATH" sh "$PFD_DIR/post-fs-data.sh" >/dev/null 2>&1; then
    ok "post-fs-data exits cleanly with custom files"
else
    bad "post-fs-data exits cleanly with custom files"
fi
check_contains "post-fs-data labels main QMG system_file" "$(cat "$PFD_LOG")" \
    "u:object_r:system_file:s0 $PFD_DIR/system/media/bootsamsung.qmg"
check_contains "post-fs-data labels loop QMG system_file" "$(cat "$PFD_LOG")" \
    "u:object_r:system_file:s0 $PFD_DIR/system/media/bootsamsungloop.qmg"
rm -f "$PFD_DIR/system/media/"*.qmg
if PATH="$PFD_BIN:$PATH" sh "$PFD_DIR/post-fs-data.sh" >/dev/null 2>&1; then
    ok "post-fs-data tolerates absent custom files"
else
    bad "post-fs-data tolerates absent custom files"
fi

# Service watcher launch with fake inotifyd/setsid.
SVC_DIR="$TMP/bootanim-service"
SVC_BIN="$SVC_DIR/bin"
SVC_LOG="$SVC_DIR/inotify.log"
rm -rf "$SVC_DIR"
mkdir -p "$SVC_BIN" "$SVC_DIR/module/lib" "$SVC_DIR/module/runtime/lib" \
    "$SVC_DIR/module/runtime/state" "$SVC_DIR/req"
cp "$ROOT/module/service.sh" "$SVC_DIR/module/service.sh"
cp "$ROOT/module/lib/bootanim.sh" "$SVC_DIR/module/lib/bootanim.sh"
cp "$ROOT/module/runtime/lib/bootanim-worker.sh" "$SVC_DIR/module/runtime/lib/"
printf '#!/bin/sh\nprintf "%%s\\n" "$*" >> "%s"\nexit 0\n' "$SVC_LOG" > "$SVC_BIN/inotifyd"
printf '#!/bin/sh\nexec "$@"\n' > "$SVC_BIN/setsid"
chmod 755 "$SVC_BIN/inotifyd" "$SVC_BIN/setsid"
if PATH="$SVC_BIN:$PATH" BOOTANIM_REQUEST_DIR="$SVC_DIR/req" \
    BOOTANIM_STATE_DIR="$SVC_DIR/module/runtime/state" \
    BOOTANIM_MODULE_DIR="$SVC_DIR/module" \
    sh "$SVC_DIR/module/service.sh" >/dev/null 2>&1; then
    ok "service watcher launches cleanly"
else
    bad "service watcher launches cleanly"
fi
svc_i=0
while [ ! -s "$SVC_LOG" ] && [ "$svc_i" -lt 100 ]; do
    svc_i=$((svc_i + 1))
    sleep 0.02
done
check_contains "service watcher invokes inotifyd with worker and request dir" \
    "$(cat "$SVC_LOG" 2>/dev/null)" "$SVC_DIR/module/runtime/lib/bootanim-worker.sh $SVC_DIR/req:nmwy"
check "service watcher mode on request dir is 700" [ "$(stat -c '%a' "$SVC_DIR/req" 2>/dev/null)" = "700" ]
svc_pid=$(cat "$SVC_DIR/module/runtime/state/watcher.pid" 2>/dev/null || true)
case "$svc_pid" in
    ''|*[!0-9]*) bad "service watcher writes numeric pid" ;;
    *) ok "service watcher writes numeric pid" ;;
esac

# Worker inotifyd filename filter.
ba_case
printf 'id=5\ncommand=status\n' > "$BA_DIR/request/request"
env BOOTANIM_REQUEST_DIR="$BA_DIR/request" BOOTANIM_MODULE_DIR="$BA_DIR/module" \
    BOOTANIM_LIVE_MEDIA_DIR="$BA_DIR/live" BOOTANIM_SCREEN_SIZE=1080x2340 \
    BOOTANIM_SHIM_LOG="$BA_SHIM_LOG" \
    sh "$ROOT/module/runtime/lib/bootanim-worker.sh" w "$BA_DIR/request/request" create
check "worker ignores non-request inotifyd events" [ ! -e "$BA_DIR/request/response" ]
env BOOTANIM_REQUEST_DIR="$BA_DIR/request" BOOTANIM_MODULE_DIR="$BA_DIR/module" \
    BOOTANIM_LIVE_MEDIA_DIR="$BA_DIR/live" BOOTANIM_SCREEN_SIZE=1080x2340 \
    BOOTANIM_SHIM_LOG="$BA_SHIM_LOG" \
    sh "$ROOT/module/runtime/lib/bootanim-worker.sh" w "$BA_DIR/request/request" request
check "worker handles request filename events" [ -s "$BA_DIR/request/response" ]

# Shared helper protocol validation.
ba_case
cat > "$BA_DIR/request/request" <<EOF
id=17
command=convert
kind=video
fps=30
input=$BA_DIR/request/input.mp4
EOF
: > "$BA_DIR/request/input.mp4"
out=$(env BOOTANIM_REQUEST_DIR="$BA_DIR/request" BOOTANIM_MODULE_DIR="$BA_DIR/module" \
    sh -c '. "$1"; bootanim_read_request && printf "%s|%s|%s|%s|%s" "$BA_REQ_ID" "$BA_REQ_COMMAND" "$BA_REQ_KIND" "$BA_REQ_FPS" "$BA_REQ_INPUT"' \
    sh "$ROOT/module/lib/bootanim.sh" 2>/dev/null)
check "request parser reads valid fields" [ "$out" = "17|convert|video|30|$BA_DIR/request/input.mp4" ]
cat > "$BA_DIR/request/request" <<EOF
id=170
command=convert
kind=video
fps=30
part=loop
input=$BA_DIR/request/input.mp4
EOF
out=$(env BOOTANIM_REQUEST_DIR="$BA_DIR/request" BOOTANIM_MODULE_DIR="$BA_DIR/module" \
    sh -c '. "$1"; bootanim_read_request && printf "%s|%s" "$BA_REQ_ID" "$BA_REQ_PART"' \
    sh "$ROOT/module/lib/bootanim.sh" 2>/dev/null)
check "request parser reads selected part" [ "$out" = "170|loop" ]
printf 'id=18\ncommand=status\ncommand=restore\n' > "$BA_DIR/request/request"
if env BOOTANIM_REQUEST_DIR="$BA_DIR/request" BOOTANIM_MODULE_DIR="$BA_DIR/module" \
    sh -c '. "$1"; bootanim_read_request' sh "$ROOT/module/lib/bootanim.sh" >/dev/null 2>&1; then
    bad "request parser rejects duplicate fields"
else
    ok "request parser rejects duplicate fields"
fi
printf 'id=19\ncommand=status\nextra=1\n' > "$BA_DIR/request/request"
if env BOOTANIM_REQUEST_DIR="$BA_DIR/request" BOOTANIM_MODULE_DIR="$BA_DIR/module" \
    sh -c '. "$1"; bootanim_read_request' sh "$ROOT/module/lib/bootanim.sh" >/dev/null 2>&1; then
    bad "request parser rejects unknown fields"
else
    ok "request parser rejects unknown fields"
fi
printf 'xx' > "$BA_DIR/request/input.mp4"
touch -d '2020-01-01' "$BA_DIR/request/input.mp4"
ln -s "$BA_DIR/request/input.mp4" "$BA_DIR/request/link.mp4"
mkdir -p "$BA_DIR/request/sub"
mkfifo "$BA_DIR/request/pipe"
ba_validate() {
    env BOOTANIM_REQUEST_DIR="$BA_DIR/request" BOOTANIM_MODULE_DIR="$BA_DIR/module" \
        sh -c '. "$1"; bootanim_validate_input_path "$2"' sh \
        "$ROOT/module/lib/bootanim.sh" "$1" >/dev/null 2>&1
}
if ba_validate "$BA_DIR/request/input.mp4"; then
    ok "input validator accepts regular staged file"
else
    bad "input validator accepts regular staged file"
fi
for bad_input in "$BA_DIR/request/link.mp4" "$BA_DIR/request/sub" \
    "$BA_DIR/request/missing.mp4" "$BA_DIR/request/pipe" \
    "/dev/null" "$BA_DIR/live/../live/bootsamsung.qmg"; do
    if ba_validate "$bad_input"; then
        bad "input validator rejects $bad_input"
    else
        ok "input validator rejects $bad_input"
    fi
done
if env BOOTANIM_REQUEST_DIR="$BA_DIR/request" BOOTANIM_MODULE_DIR="$BA_DIR/module" \
    BOOTANIM_MAX_INPUT_BYTES=1 sh -c '. "$1"; bootanim_validate_input_path "$2"' \
    sh "$ROOT/module/lib/bootanim.sh" "$BA_DIR/request/input.mp4" >/dev/null 2>&1; then
    bad "input validator rejects oversized file"
else
    ok "input validator rejects oversized file"
fi
if env BOOTANIM_MODULE_DIR="$BA_DIR/module" BOOTANIM_REQUEST_DIR="$BA_DIR/request" \
    BOOTANIM_MIN_FREE_KB=999999999999 \
    sh -c '. "$1"; bootanim_check_free_space "$2"' sh \
    "$ROOT/module/lib/bootanim.sh" "$BA_DIR/request" >/dev/null 2>&1; then
    bad "free space check rejects insufficient space"
else
    ok "free space check rejects insufficient space"
fi
if env BOOTANIM_MODULE_DIR="$BA_DIR/module" BOOTANIM_REQUEST_DIR="$BA_DIR/request" \
    BOOTANIM_MIN_FREE_KB=1 \
    sh -c '. "$1"; bootanim_check_free_space "$2"' sh \
    "$ROOT/module/lib/bootanim.sh" "$BA_DIR/request" >/dev/null 2>&1; then
    ok "free space check accepts sufficient space"
else
    bad "free space check accepts sufficient space"
fi
out=$(env BOOTANIM_REQUEST_DIR="$BA_DIR/request" \
    sh -c '. "$1"; bootanim_write_response_atomic "id=9\nstate=stock\n" && cat "$BOOTANIM_REQUEST_DIR/response"' \
    sh "$ROOT/module/lib/bootanim.sh" 2>/dev/null)
check "atomic response writer stores complete content" [ "$out" = 'id=9\nstate=stock\n' ]
check "response file mode is 600" [ "$(stat -c '%a' "$BA_DIR/request/response" 2>/dev/null)" = "600" ]

# Worker status: stock, custom, damaged, missing binaries, preview failure.
ba_case
ba_worker "$(ba_req_status 1)"
check "stock status state" [ "$(ba_resp state)" = "stock" ]
check "stock status hides restore" [ "$(ba_resp showRestore)" = "false" ]
check "stock status empty error" [ -z "$(ba_resp error)" ]
check "stock status main descriptor" [ "$(ba_resp mainType)/$(ba_resp mainFrames)/$(ba_resp mainFps)/$(ba_resp mainPlayFps)" = "video/36/0/30" ]
check "stock status loop descriptor" [ "$(ba_resp loopType)/$(ba_resp loopFrames)/$(ba_resp loopFps)/$(ba_resp loopPlayFps)" = "video/2/0/30" ]
check "stock status dimensions" [ "$(ba_resp width)x$(ba_resp height)/$(ba_resp previewWidth)x$(ba_resp previewHeight)" = "1080x2340/540x1170" ]
check "stock status preview assets exist (part 1)" [ -s "$BA_DIR/request/preview/main.mp4" ]
check "stock status preview assets exist (part 2)" [ -s "$BA_DIR/request/preview/loop.mp4" ]
check "stock status response has id" [ "$(ba_resp id)" = "1" ]
check "stock status updates last_id" [ "$(cat "$BA_DIR/module/runtime/state/last_id")" = "id=1" ]
check_contains "stock preview encoded by shim at half size" \
    "$(cat "$BA_DIR/request/preview/main.mp4")" "FAKEPREVIEW 540x1170"

ba_case
ba_place_custom
ba_worker "$(ba_req_status 2)"
check "custom status state" [ "$(ba_resp state)" = "custom" ]
check "custom status shows restore" [ "$(ba_resp showRestore)" = "true" ]
check "custom status descriptors" [ "$(ba_resp mainType)/$(ba_resp mainFrames)/$(ba_resp mainFps)/$(ba_resp mainPlayFps)" = "video/120/30/30" ]
check "custom status loop descriptor" [ "$(ba_resp loopType)/$(ba_resp loopFrames)/$(ba_resp loopFps)/$(ba_resp loopPlayFps)" = "video/120/30/30" ]
check "custom status preview exists (part 1)" [ -s "$BA_DIR/request/preview/main.mp4" ]
check "custom status preview exists (part 2)" [ -s "$BA_DIR/request/preview/loop.mp4" ]

ba_case
mkdir -p "$BA_DIR/module/system/media"
cp "$BA_FIX/pairs/custom-main.qmg" "$(ba_main_path)"
ba_worker "$(ba_req_status 3)"
check "partial pair resolves to stock" [ "$(ba_resp state)" = "stock" ]
check "partial pair hides restore" [ "$(ba_resp showRestore)" = "false" ]
check "partial pair removes remaining custom file" [ ! -e "$(ba_main_path)" ]

ba_case
ba_place_custom
cp "$BA_FIX/pairs/bad-version.qmg" "$(ba_main_path)"
ba_worker "$(ba_req_status 4)"
check "corrupt pair resolves to stock" [ "$(ba_resp state)" = "stock" ]
check "corrupt pair removes both files (part 1)" [ ! -e "$(ba_main_path)" ]
check "corrupt pair removes both files (part 2)" [ ! -e "$(ba_loop_path)" ]

ba_case
rm -f "$BA_DIR/module/runtime/bin/openqmg"
ba_worker "$(ba_req_status 5)"
check "status reports error when runtime binary missing (part 1)" [ "$(ba_resp state)" = "error" ]
check "status reports error when runtime binary missing (part 2)" [ -n "$(ba_resp error)" ]

ba_case
ba_place_custom
ba_worker_env "$(ba_req_status 6)" BOOTANIM_SHIM_FAIL=preview
check "preview failure keeps custom state" [ "$(ba_resp state)" = "custom" ]
check "preview failure keeps restore visible" [ "$(ba_resp showRestore)" = "true" ]
check "preview failure leaves preview fields empty (part 1)" [ -z "$(ba_resp mainPreview)" ]
check "preview failure leaves preview fields empty (part 2)" [ -z "$(ba_resp loopPreview)" ]
check "preview failure keeps custom files (part 1)" [ -s "$(ba_main_path)" ]
check "preview failure keeps custom files (part 2)" [ -s "$(ba_loop_path)" ]

ba_case
ba_worker "$(ba_req_status 2)"
cp "$BA_DIR/request/response" "$BA_DIR/response-old"
ba_worker "$(ba_req_status 1)"
if cmp -s "$BA_DIR/request/response" "$BA_DIR/response-old"; then
    ok "stale lower request id leaves existing response"
else
    bad "stale lower request id leaves existing response"
fi
ba_case
ba_worker "$(ba_req_status 1798460188849001)"
check "large request id processes status response" [ "$(ba_resp id)" = "1798460188849001" ]
check "large request id updates last_id" [ "$(cat "$BA_DIR/module/runtime/state/last_id")" = "id=1798460188849001" ]
ba_worker "$(ba_req_status 1798460188849000)"
check "stale large request id leaves existing response" [ "$(ba_resp id)" = "1798460188849001" ]

# Lock waits for an active worker instead of reporting busy prematurely.
ba_case
sleep 30 &
ba_holder=$!
mkdir -p "$BA_DIR/request/work/worker.lock"
printf '%s\n' "$ba_holder" > "$BA_DIR/request/work/worker.lock/pid"
(
    sleep 0.5
    rm -rf "$BA_DIR/request/work/worker.lock"
) &
ba_releaser=$!
ba_worker_env "$(ba_req_status 7)" BOOTANIM_LOCK_TIMEOUT=5
kill "$ba_holder" 2>/dev/null || true
wait "$ba_holder" 2>/dev/null || true
wait "$ba_releaser" 2>/dev/null || true
check "worker waits for active lock before processing" [ "$(ba_resp id)" = "7" ]
check "worker waiting on active lock reports stock" [ "$(ba_resp state)" = "stock" ]
check "worker waiting on active lock reports no busy" [ -z "$(ba_resp error)" ]
# A genuinely occupied lock still times out with busy and keeps active temp work.
ba_case
sleep 30 &
ba_holder=$!
mkdir -p "$BA_DIR/request/work/worker.lock" "$BA_DIR/request/work/convert-live"
printf '%s\n' "$ba_holder" > "$BA_DIR/request/work/worker.lock/pid"
ba_worker_env "$(ba_req_status 8)" BOOTANIM_LOCK_TIMEOUT=1
kill "$ba_holder" 2>/dev/null || true
wait "$ba_holder" 2>/dev/null || true
check "worker lock timeout reports busy" [ "$(ba_resp error)" = "busy" ]
check "worker lock timeout leaves active temp work" [ -d "$BA_DIR/request/work/convert-live" ]
# A dead lock owner is reclaimed immediately.
ba_case
sh -c 'exit 0' &
ba_dead=$!
wait "$ba_dead" 2>/dev/null || true
mkdir -p "$BA_DIR/request/work/worker.lock"
printf '%s\n' "$ba_dead" > "$BA_DIR/request/work/worker.lock/pid"
ba_worker_env "$(ba_req_status 9)" BOOTANIM_LOCK_TIMEOUT=1
check "worker reclaims stale lock from dead pid" [ "$(ba_resp id)" = "9" ]
check "worker stale lock recovery processes status" [ "$(ba_resp state)" = "stock" ]
check "worker stale lock recovery leaves no busy error" [ -z "$(ba_resp error)" ]
# Image conversion and meta/mode/preview expectations.
ba_case
cp "$BA_FIX/media/image.png" "$BA_DIR/request/input.png"
ba_worker "$(printf 'id=10\ncommand=convert\nkind=image\ninput=%s/request/input.png\n' "$BA_DIR")"
check "image convert state custom" [ "$(ba_resp state)" = "custom" ]
check "image convert empty error" [ -z "$(ba_resp error)" ]
check "image convert shows restore" [ "$(ba_resp showRestore)" = "true" ]
check "image convert is single-frame still" [ "$(ba_resp mainType)/$(ba_resp mainFrames)/$(ba_resp mainFps)/$(ba_resp loopType)/$(ba_resp loopFrames)" = "image/1/1/image/1" ]
check "image convert creates both QMG files (part 1)" [ -s "$(ba_main_path)" ]
check "image convert creates both QMG files (part 2)" [ -s "$(ba_loop_path)" ]
check "image convert sets mode 644 (part 1)" [ "$(stat -c '%a' "$(ba_main_path)")" = "644" ]
check "image convert sets mode 644 (part 2)" [ "$(stat -c '%a' "$(ba_loop_path)")" = "644" ]
check "image convert previews are png (part 1)" [ -s "$BA_DIR/request/preview/main.png" ]
check "image convert previews are png (part 2)" [ -s "$BA_DIR/request/preview/loop.png" ]
img_calls=$(grep -c -- '--image --fit --width 1080 --height 2340 --fps 1 --qmg-version 15' "$BA_SHIM_LOG" || true)
check "image convert invokes openqmg image/fit/fps arguments twice" [ "$img_calls" = "2" ]
check "image convert removes staged input" [ ! -e "$BA_DIR/request/input.png" ]
check "image convert leaves no work temp dirs" [ -z "$(find "$BA_DIR/request/work" -mindepth 1 -maxdepth 1 -name 'convert-*' 2>/dev/null)" ]
check "image convert metadata records kind and request (part 1)" [ "$(awk -F= '$1=="sourceKind"{print $2}' "$BA_DIR/module/runtime/state/pair.meta")" = "image" ]
check "image convert metadata records kind and request (part 2)" [ "$(awk -F= '$1=="requestId"{print $2}' "$BA_DIR/module/runtime/state/pair.meta")" = "10" ]
check_contains "converted main QMG has one frame" "$(cat "$(ba_main_path)")" "frames=1 fps=1"

# Video conversion replacing custom pair.
ba_case
cp "$BA_FIX/media/video.mp4" "$BA_DIR/request/input.mp4"
ba_worker_env "$(printf 'id=11\ncommand=convert\nkind=video\nfps=24\ninput=%s/request/input.mp4\n' "$BA_DIR")" BOOTANIM_SHIM_FRAMES=24
check "video convert state custom" [ "$(ba_resp state)" = "custom" ]
check "video convert uses requested fps metadata" [ "$(ba_resp mainType)/$(ba_resp mainFrames)/$(ba_resp mainFps)/$(ba_resp mainPlayFps)" = "video/24/24/24" ]
check "video convert loop metadata" [ "$(ba_resp loopFrames)/$(ba_resp loopFps)" = "24/24" ]
check "video convert previews are mp4 (part 1)" [ -s "$BA_DIR/request/preview/main.mp4" ]
check "video convert previews are mp4 (part 2)" [ -s "$BA_DIR/request/preview/loop.mp4" ]
check "video convert invokes openqmg without image flag" [ "$(grep -c -- '--fit --width 1080 --height 2340 --fps 24 --qmg-version 15' "$BA_SHIM_LOG")" = "2" ]
if grep -q -- '--image' "$BA_SHIM_LOG"; then
    bad "video convert does not pass --image"
else
    ok "video convert does not pass --image"
fi
check "video convert records kind video" [ "$(awk -F= '$1=="sourceKind"{print $2}' "$BA_DIR/module/runtime/state/pair.meta")" = "video" ]
check "video convert removes staged input" [ ! -e "$BA_DIR/request/input.mp4" ]

# Per-part conversion preserves the other part and falls back to stock.
ba_case
cp "$BA_FIX/media/image.png" "$BA_DIR/request/input.png"
ba_worker "$(printf 'id=12\ncommand=convert\nkind=image\npart=main\ninput=%s/request/input.png\n' "$BA_DIR")"
check "main-only convert state custom" [ "$(ba_resp state)" = "custom" ]
check "main-only convert updates opening" [ "$(ba_resp mainType)/$(ba_resp mainFrames)/$(ba_resp mainFps)" = "image/1/1" ]
check "main-only convert keeps stock loop fallback" [ "$(ba_resp loopType)/$(ba_resp loopFrames)/$(ba_resp loopFps)" = "video/2/0" ]
check "main-only convert creates custom main file" [ -s "$(ba_main_path)" ]
check "main-only convert creates fallback loop file" [ -s "$(ba_loop_path)" ]
check "main-only convert runs one image encode" [ "$(grep -c -- '--image --fit --width 1080 --height 2340 --fps 1 --qmg-version 15' "$BA_SHIM_LOG")" = "1" ]
check "main-only convert main preview is png" [ -s "$BA_DIR/request/preview/main.png" ]
check "main-only convert loop preview is mp4" [ -s "$BA_DIR/request/preview/loop.mp4" ]
main_hash=$(sha256sum "$(ba_main_path)" | awk '{print $1}')
: > "$BA_SHIM_LOG"
cp "$BA_FIX/media/video.mp4" "$BA_DIR/request/input.mp4"
ba_worker_env "$(printf 'id=13\ncommand=convert\nkind=video\nfps=24\npart=loop\ninput=%s/request/input.mp4\n' "$BA_DIR")" BOOTANIM_SHIM_FRAMES=24
check "loop-only convert preserves custom opening" [ "$(sha256sum "$(ba_main_path)" | awk '{print $1}')" = "$main_hash" ]
check "loop-only convert updates loop part" [ "$(ba_resp loopType)/$(ba_resp loopFrames)/$(ba_resp loopFps)" = "video/24/24" ]
check "loop-only convert keeps opening response" [ "$(ba_resp mainType)/$(ba_resp mainFrames)/$(ba_resp mainFps)" = "image/1/1" ]
check "loop-only convert runs one loop encode" [ "$(grep -c -- '--fit --width 1080 --height 2340 --fps 24 --qmg-version 15' "$BA_SHIM_LOG")" = "1" ]
loop_hash=$(sha256sum "$(ba_loop_path)" | awk '{print $1}')
: > "$BA_SHIM_LOG"
cp "$BA_FIX/media/video.mp4" "$BA_DIR/request/input.mp4"
ba_worker_env "$(printf 'id=14\ncommand=convert\nkind=video\nfps=30\npart=main\ninput=%s/request/input.mp4\n' "$BA_DIR")" BOOTANIM_SHIM_FRAMES=30
check "opening-only convert preserves custom loop" [ "$(sha256sum "$(ba_loop_path)" | awk '{print $1}')" = "$loop_hash" ]
check "opening-only convert updates main part" [ "$(ba_resp mainType)/$(ba_resp mainFrames)/$(ba_resp mainFps)" = "video/30/30" ]
check "opening-only convert keeps loop response" [ "$(ba_resp loopType)/$(ba_resp loopFrames)/$(ba_resp loopFps)" = "video/24/24" ]
check "opening-only convert runs one main encode" [ "$(grep -c -- '--fit --width 1080 --height 2340 --fps 30 --qmg-version 15' "$BA_SHIM_LOG")" = "1" ]
ba_worker "$(ba_req_status 15)"
check "per-part pair remains valid on status" [ "$(ba_resp state)" = "custom" ]
check "per-part pair keeps restore visible" [ "$(ba_resp showRestore)" = "true" ]
ba_case
cp "$BA_FIX/media/image.png" "$BA_DIR/request/input.png"
ba_worker "$(printf 'id=16\ncommand=convert\nkind=image\npart=middle\ninput=%s/request/input.png\n' "$BA_DIR")"
check "invalid convert part rejected" [ "$(ba_resp error)" = "unsupported_media" ]
check "invalid convert part removes staged input" [ ! -e "$BA_DIR/request/input.png" ]

# Invalid FPS and unsupported media leave current pair untouched.
ba_case
ba_place_custom
before_main=$(sha256sum "$(ba_main_path)" | awk '{print $1}')
before_loop=$(sha256sum "$(ba_loop_path)" | awk '{print $1}')
for ba_fps in 0 121 abc -5 ''; do
    cp "$BA_FIX/media/video.mp4" "$BA_DIR/request/input.mp4"
    ba_worker "$(printf 'id=20\ncommand=convert\nkind=video\nfps=%s\ninput=%s/request/input.mp4\n' "$ba_fps" "$BA_DIR")"
    check "invalid fps '$ba_fps' rejected (part 1)" [ "$(ba_resp state)" = "error" ]
    check "invalid fps '$ba_fps' rejected (part 2)" [ "$(ba_resp error)" = "invalid_fps" ]
done
cp "$BA_FIX/media/image.png" "$BA_DIR/request/input.png"
ba_worker "$(printf 'id=21\ncommand=convert\nkind=image\nfps=30\ninput=%s/request/input.png\n' "$BA_DIR")"
check "image convert rejects fps field" [ "$(ba_resp error)" = "invalid_fps" ]
cp "$BA_FIX/media/video.mp4" "$BA_DIR/request/input.mp4"
ba_worker "$(printf 'id=22\ncommand=convert\nkind=audio\ninput=%s/request/input.mp4\n' "$BA_DIR")"
check "unsupported kind rejected" [ "$(ba_resp error)" = "unsupported_media" ]
cp "$BA_FIX/media/video.mp4" "$BA_DIR/request/input.mp4"
ba_worker "$(printf 'id=23\ncommand=convert\nkind=video\nfps=30\ninput=/tmp/outside.mp4\n')"
check "outside input path rejected" [ "$(ba_resp error)" = "unsupported_media" ]
ln -s "$BA_FIX/media/video.mp4" "$BA_DIR/request/link.mp4"
ba_worker "$(printf 'id=24\ncommand=convert\nkind=video\nfps=30\ninput=%s/request/link.mp4\n' "$BA_DIR")"
check "symlink input rejected" [ "$(ba_resp error)" = "unsupported_media" ]
cp "$BA_FIX/media/corrupt.mp4" "$BA_DIR/request/input.mp4"
ba_worker "$(printf 'id=25\ncommand=convert\nkind=video\nfps=30\ninput=%s/request/input.mp4\n' "$BA_DIR")"
check "unprobeable media rejected" [ "$(ba_resp error)" = "unsupported_media" ]
check "failed requests preserve custom main hash" [ "$(sha256sum "$(ba_main_path)" | awk '{print $1}')" = "$before_main" ]
check "failed requests preserve custom loop hash" [ "$(sha256sum "$(ba_loop_path)" | awk '{print $1}')" = "$before_loop" ]

# Conversion failure, low space, missing binaries, rollback safety.
ba_case
ba_place_custom
before_main=$(sha256sum "$(ba_main_path)" | awk '{print $1}')
before_loop=$(sha256sum "$(ba_loop_path)" | awk '{print $1}')
cp "$BA_FIX/media/video.mp4" "$BA_DIR/request/input.mp4"
ba_worker_env "$(printf 'id=30\ncommand=convert\nkind=video\nfps=30\ninput=%s/request/input.mp4\n' "$BA_DIR")" BOOTANIM_SHIM_FAIL=encode
check "encode failure returns convert_failed (part 1)" [ "$(ba_resp state)" = "error" ]
check "encode failure returns convert_failed (part 2)" [ "$(ba_resp error)" = "convert_failed" ]
check "encode failure preserves previous pair (part 1)" [ "$(sha256sum "$(ba_main_path)" | awk '{print $1}')" = "$before_main" ]
check "encode failure preserves previous pair (part 2)" [ "$(sha256sum "$(ba_loop_path)" | awk '{print $1}')" = "$before_loop" ]
check "encode failure cleans work dirs" [ -z "$(find "$BA_DIR/request/work" -mindepth 1 -maxdepth 1 -name 'convert-*' 2>/dev/null)" ]
cp "$BA_FIX/media/video.mp4" "$BA_DIR/request/input.mp4"
ba_worker_env "$(printf 'id=31\ncommand=convert\nkind=video\nfps=30\ninput=%s/request/input.mp4\n' "$BA_DIR")" BOOTANIM_SHIM_FAIL=encode-loop
check "second part encode failure returns convert_failed" [ "$(ba_resp error)" = "convert_failed" ]
check "second part encode failure preserves previous pair" [ "$(sha256sum "$(ba_main_path)" | awk '{print $1}')" = "$before_main" ]
cp "$BA_FIX/media/video.mp4" "$BA_DIR/request/input.mp4"
ba_worker_env "$(printf 'id=32\ncommand=convert\nkind=video\nfps=30\ninput=%s/request/input.mp4\n' "$BA_DIR")" BOOTANIM_SHIM_CORRUPT=1
check "corrupt converted QMG rejected" [ "$(ba_resp error)" = "convert_failed" ]
check "corrupt converted QMG preserves previous pair" [ "$(sha256sum "$(ba_loop_path)" | awk '{print $1}')" = "$before_loop" ]
cp "$BA_FIX/media/video.mp4" "$BA_DIR/request/input.mp4"
ba_worker_env "$(printf 'id=33\ncommand=convert\nkind=video\nfps=30\ninput=%s/request/input.mp4\n' "$BA_DIR")" BOOTANIM_MIN_FREE_KB=999999999999
check "insufficient space returns no_space" [ "$(ba_resp error)" = "no_space" ]
check "no_space preserves previous pair" [ "$(sha256sum "$(ba_main_path)" | awk '{print $1}')" = "$before_main" ]
cp "$BA_FIX/media/video.mp4" "$BA_DIR/request/input.mp4"
rm -f "$BA_DIR/module/runtime/bin/openqmg"
ba_worker "$(printf 'id=34\ncommand=convert\nkind=video\nfps=30\ninput=%s/request/input.mp4\n' "$BA_DIR")"
check "missing openqmg fails convert" [ "$(ba_resp error)" = "convert_failed" ]
check "missing openqmg preserves previous pair" [ "$(sha256sum "$(ba_loop_path)" | awk '{print $1}')" = "$before_loop" ]

# Latest-request-wins: shim writes a newer status request during conversion.
ba_case
cp "$BA_FIX/media/video.mp4" "$BA_DIR/request/input.mp4"
ba_worker_env "$(printf 'id=40\ncommand=convert\nkind=video\nfps=30\ninput=%s/request/input.mp4\n' "$BA_DIR")" \
    BOOTANIM_SHIM_BUMP_DIR="$BA_DIR/request" BOOTANIM_SHIM_BUMP_ID=99
check "superseded conversion settles on latest request (part 1)" [ "$(ba_resp id)" = "99" ]
check "superseded conversion settles on latest request (part 2)" [ "$(ba_resp state)" = "stock" ]
check "superseded conversion does not install pair (part 1)" [ ! -e "$(ba_main_path)" ]
check "superseded conversion does not install pair (part 2)" [ ! -e "$(ba_loop_path)" ]
check "superseded conversion cleans its work dir" [ -z "$(find "$BA_DIR/request/work" -mindepth 1 -maxdepth 1 -name 'convert-*' 2>/dev/null)" ]

# Restore behavior.
ba_case
ba_place_custom
ba_worker "$(printf 'id=50\ncommand=restore\n')"
check "restore returns stock with previews (part 1)" [ "$(ba_resp state)" = "stock" ]
check "restore returns stock with previews (part 2)" [ "$(ba_resp showRestore)" = "false" ]
check "restore removes both custom files and meta (part 1)" [ ! -e "$(ba_main_path)" ]
check "restore removes both custom files and meta (part 2)" [ ! -e "$(ba_loop_path)" ]
check "restore removes both custom files and meta (part 3)" [ ! -e "$BA_DIR/module/runtime/state/pair.meta" ]
check "restore refreshes stock previews (part 1)" [ -s "$BA_DIR/request/preview/main.mp4" ]
check "restore refreshes stock previews (part 2)" [ -s "$BA_DIR/request/preview/loop.mp4" ]
check "restore keeps stock snapshot" [ -s "$BA_DIR/module/runtime/stock/bootsamsung.qmg" ]
ba_worker "$(printf 'id=51\ncommand=restore\n')"
check "restore without custom pair is idempotent (part 1)" [ "$(ba_resp state)" = "stock" ]
check "restore without custom pair is idempotent (part 2)" [ -z "$(ba_resp error)" ]
check "restore without custom pair is idempotent (part 3)" [ "$(ba_resp showRestore)" = "false" ]
ba_case
mkdir -p "$BA_DIR/module/system/media"
cp "$BA_FIX/pairs/custom-main.qmg" "$(ba_main_path)"
ba_worker "$(printf 'id=52\ncommand=restore\n')"
check "restore removes partial custom pair (part 1)" [ "$(ba_resp state)" = "stock" ]
check "restore removes partial custom pair (part 2)" [ ! -e "$(ba_main_path)" ]

# Installer snapshot capture and update preservation.
ba_install_env() {
    ba_inst_dir=$1
    ba_inst_live=$2
    shift 2
    env BOOTANIM_MODULE_DIR="$ba_inst_dir" BOOTANIM_LIVE_MEDIA_DIR="$ba_inst_live" \
        BOOTANIM_STOCK_DIR="$ba_inst_dir/runtime/stock" \
        BOOTANIM_STATE_DIR="$ba_inst_dir/runtime/state" \
        BOOTANIM_BIN_DIR="$ba_inst_dir/runtime/bin" \
        BOOTANIM_MEDIA_DIR="$ba_inst_dir/system/media" \
        BOOTANIM_PAIR_META="$ba_inst_dir/runtime/state/pair.meta" \
        BOOTANIM_LAST_ID_FILE="$ba_inst_dir/runtime/state/last_id" \
        sh -c '. "$1"; shift; "$@"' sh "$ROOT/module/lib/bootanim.sh" "$@"
}
INST="$TMP/bootanim-install"
rm -rf "$INST"
mkdir -p "$INST/fresh/runtime/bin" "$INST/live" "$INST/prev/system/media" \
    "$INST/prev/runtime/bin" "$INST/prev/runtime/state" \
    "$INST/prev/runtime/stock" "$INST/new/runtime/bin" "$INST/new/runtime/state" \
    "$INST/new/runtime/stock"
cp "$BA_FIX/bin/"* "$INST/fresh/runtime/bin/"
cp "$BA_FIX/bin/"* "$INST/prev/runtime/bin/"
cp "$BA_FIX/bin/"* "$INST/new/runtime/bin/"
chmod 755 "$INST/fresh/runtime/bin/"* "$INST/prev/runtime/bin/"* \
    "$INST/new/runtime/bin/"*
cp "$BA_FIX/pairs/stock-main.qmg" "$INST/live/bootsamsung.qmg"
cp "$BA_FIX/pairs/stock-loop.qmg" "$INST/live/bootsamsungloop.qmg"
if ba_install_env "$INST/fresh" "$INST/live" \
    bootanim_install_prepare "$INST/fresh" "$INST/no-prev" "$INST/pres-fresh"; then
    ok "fresh install prepare succeeds"
else
    bad "fresh install prepare succeeds"
fi
check "fresh install captures stock snapshot pair (part 1)" [ -s "$INST/fresh/runtime/stock/bootsamsung.qmg" ]
check "fresh install captures stock snapshot pair (part 2)" [ -s "$INST/fresh/runtime/stock/bootsamsungloop.qmg" ]
check "fresh install snapshot is root-only mode 600" [ "$(stat -c '%a' "$INST/fresh/runtime/stock/bootsamsung.qmg")" = "600" ]
# Previous install with a valid custom pair and snapshot.
cp "$BA_FIX/pairs/custom-main.qmg" "$INST/prev/system/media/bootsamsung.qmg"
cp "$BA_FIX/pairs/custom-loop.qmg" "$INST/prev/system/media/bootsamsungloop.qmg"
cp "$BA_FIX/pairs/stock-main.qmg" "$INST/prev/runtime/stock/bootsamsung.qmg"
cp "$BA_FIX/pairs/stock-loop.qmg" "$INST/prev/runtime/stock/bootsamsungloop.qmg"
cp "$INST/prev/runtime/stock/bootsamsung.qmg" "$INST/new/runtime/stock/bootsamsung.qmg"
cp "$INST/prev/runtime/stock/bootsamsungloop.qmg" "$INST/new/runtime/stock/bootsamsungloop.qmg"
ba_install_env "$INST/prev" "$INST/live" \
    bootanim_write_pair_meta 77 video 1080 2340 \
    "$(sha256sum "$INST/prev/system/media/bootsamsung.qmg" | awk '{print $1}')" \
    "$(sha256sum "$INST/prev/system/media/bootsamsungloop.qmg" | awk '{print $1}')" \
    120 120 30 30
if ba_install_env "$INST/new" "$INST/live" \
    bootanim_install_prepare "$INST/new" "$INST/prev" "$INST/pres-update"; then
    ok "update install prepare succeeds"
else
    bad "update install prepare succeeds"
fi
check "update prepare preserves stock snapshot (part 1)" [ -s "$INST/new/runtime/stock/bootsamsung.qmg" ]
check "update prepare preserves stock snapshot (part 2)" [ -s "$INST/new/runtime/stock/bootsamsungloop.qmg" ]
rm -rf "$INST/new/system"
if ba_install_env "$INST/new" "$INST/live" \
    bootanim_install_commit "$INST/new" "$INST/pres-update"; then
    ok "update install commit restores valid custom pair"
else
    bad "update install commit restores valid custom pair"
fi
check "update commit keeps both QMG files mode 644 (part 1)" [ -s "$INST/new/system/media/bootsamsung.qmg" ]
check "update commit keeps both QMG files mode 644 (part 2)" [ -s "$INST/new/system/media/bootsamsungloop.qmg" ]
check "update commit keeps both QMG files mode 644 (part 3)" [ "$(stat -c '%a' "$INST/new/system/media/bootsamsung.qmg")" = "644" ]
check "update commit preserves request metadata" [ "$(awk -F= '$1=="requestId"{print $2}' "$INST/new/runtime/state/pair.meta")" = "77" ]
# Damaged previous pair is not preserved.
mkdir -p "$INST/badprev/system/media" "$INST/badprev/runtime/state" \
    "$INST/badprev/runtime/stock" "$INST/badnew/runtime/bin" \
    "$INST/badnew/runtime/state" "$INST/badnew/runtime/stock"
cp "$BA_FIX/bin/"* "$INST/badnew/runtime/bin/"
chmod 755 "$INST/badnew/runtime/bin/"*
cp "$BA_FIX/pairs/custom-main.qmg" "$INST/badprev/system/media/bootsamsung.qmg"
cp "$BA_FIX/pairs/stock-main.qmg" "$INST/badprev/runtime/stock/bootsamsung.qmg"
cp "$BA_FIX/pairs/stock-loop.qmg" "$INST/badprev/runtime/stock/bootsamsungloop.qmg"
cp "$BA_FIX/pairs/stock-main.qmg" "$INST/badnew/runtime/stock/bootsamsung.qmg"
cp "$BA_FIX/pairs/stock-loop.qmg" "$INST/badnew/runtime/stock/bootsamsungloop.qmg"
ba_install_env "$INST/badnew" "$INST/live" \
    bootanim_install_prepare "$INST/badnew" "$INST/badprev" "$INST/pres-bad"
ba_install_env "$INST/badnew" "$INST/live" \
    bootanim_install_commit "$INST/badnew" "$INST/pres-bad"
check "damaged previous pair is not preserved (part 1)" [ ! -e "$INST/badnew/system/media/bootsamsung.qmg" ]
check "damaged previous pair is not preserved (part 2)" [ ! -e "$INST/badnew/system/media/bootsamsungloop.qmg" ]
# Commit failure leaves no half-restored custom file.
mkdir -p "$INST/failmod/runtime/bin" "$INST/failmod/runtime/state" \
    "$INST/failmod/runtime/stock"
cp "$BA_FIX/bin/"* "$INST/failmod/runtime/bin/"
chmod 755 "$INST/failmod/runtime/bin/"*
cp "$BA_FIX/pairs/stock-main.qmg" "$INST/failmod/runtime/stock/bootsamsung.qmg"
cp "$BA_FIX/pairs/stock-loop.qmg" "$INST/failmod/runtime/stock/bootsamsungloop.qmg"
printf 'not-a-directory\n' > "$INST/failmod/system"
if ba_install_env "$INST/failmod" "$INST/live" \
    bootanim_install_commit "$INST/failmod" "$INST/pres-update"; then
    bad "commit failure does not report success"
else
    ok "commit failure does not report success"
fi
check "commit failure leaves no custom files (part 1)" [ ! -e "$INST/failmod/system/bootsamsung.qmg" ]
check "commit failure leaves no custom files (part 2)" [ ! -e "$INST/failmod/system/media/bootsamsung.qmg" ]
