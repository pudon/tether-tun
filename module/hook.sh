#!/system/bin/sh
# Invoked by inotifyd: $1=events $2=dir $3=file
[ "$3" = "rt_tables" ] || exit 0
MODDIR="${0%/*}"
. "$MODDIR/common.sh"
sleep 1
reconcile
