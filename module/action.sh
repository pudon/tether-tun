#!/system/bin/sh
MODDIR="${0%/*}"
. "$MODDIR/common.sh"

reconcile

TUN=""
DNS=""
if [ -s "$METAFILE" ]; then
  IFS='|' read -r TUN _TABLE DNS < "$METAFILE"
fi
TUN_IP=""
[ -n "$TUN" ] && TUN_IP=$(iface_cidr "$TUN")

if [ -s "$STATEFILE" ] && [ -n "$TUN" ]; then
  IFACES=$(tr '\n' ' ' < "$STATEFILE")
  echo "状态: 已激活 (${IFACES}-> $TUN)"
  echo "$TUN: ${TUN_IP:-无IP}${DNS:+ (DNS: $DNS)}"
  while read -r ifc; do
    [ -n "$ifc" ] || continue
    IP=$(iface_cidr "$ifc")
    echo "$ifc: ${IP:-无IP}"
  done < "$STATEFILE"
else
  echo "状态: 待机中 (等待共享网络与 tun 就绪)"
fi
