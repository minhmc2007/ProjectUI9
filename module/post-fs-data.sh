#!/system/bin/sh
# Magic mount labels module files system_file. Restore the contexts required
# by init and vendor HALs that load these system libraries.
MODDIR=${0%/*}

relabel() {
    [ -e "$1" ] || return 0
    chcon "$2" "$1" 2>/dev/null || true
}

find "$MODDIR/system" -type f -exec chcon u:object_r:system_file:s0 {} + 2>/dev/null || true

# Custom boot animation files must be readable by init after MagicMount.
relabel "$MODDIR/system/media/bootsamsung.qmg" u:object_r:system_file:s0
relabel "$MODDIR/system/media/bootsamsungloop.qmg" u:object_r:system_file:s0

relabel "$MODDIR/system/bin/surfaceflinger" u:object_r:surfaceflinger_exec:s0
relabel /system/bin/surfaceflinger u:object_r:surfaceflinger_exec:s0
relabel /system/framework/services.jar u:object_r:system_file:s0
for lib in libui.so libgui.so libandroid_runtime.so; do
    relabel "$MODDIR/system/lib64/$lib" u:object_r:system_lib_file:s0
    relabel "/system/lib64/$lib" u:object_r:system_lib_file:s0
done
