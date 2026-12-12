#!/system/bin/sh
MODDIR="${0%/*}"
. "$MODDIR/common.sh"

stop_daemon
clear_rules
rm -rf "$LOCKDIR" "$DIRTYFILE" "$UDP_ORIG" "$UDP_TOK" "$METAFILE"
