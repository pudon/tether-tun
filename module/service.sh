#!/system/bin/sh
MODDIR="${0%/*}"
. "$MODDIR/common.sh"

until [ "$(getprop sys.boot_completed)" = "1" ] && [ -f "$RT" ]; do
  sleep 2
done

stop_daemon
printf '%s\n' "$$" > "$PIDFILE"

reconcile

INOTIFYD=$(command -v inotifyd 2>/dev/null || true)
if [ -z "$INOTIFYD" ]; then
  for bb in /data/adb/magisk/busybox /data/adb/ksu/bin/busybox /data/adb/ap/bin/busybox; do
    if [ -x "$bb" ]; then
      INOTIFYD="$bb inotifyd"
      break
    fi
  done
fi
[ -n "$INOTIFYD" ] || exit 1

# Replace shell with single kernel-sleeping inotifyd process (0% CPU, zero polling)
exec $INOTIFYD "$MODDIR/hook.sh" /data/misc/net:mw >/dev/null 2>&1
