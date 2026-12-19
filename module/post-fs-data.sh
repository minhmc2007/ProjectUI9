#!/system/bin/sh
# Magic mount labels module files system_file; init refuses to start
# /system/bin/surfaceflinger without its surfaceflinger_exec context.
MODDIR=${0%/*}
SF="$MODDIR/system/bin/surfaceflinger"
[ -f "$SF" ] || exit 0
chcon u:object_r:surfaceflinger_exec:s0 "$SF" 2>/dev/null || true
chcon u:object_r:surfaceflinger_exec:s0 /system/bin/surfaceflinger 2>/dev/null || true
