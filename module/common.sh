#!/system/bin/sh
TUN_IFACE=""
TUN_DNS=""
PREF="17500"
CHAIN="TETHER_TUN"
RT="/data/misc/net/rt_tables"
PIDFILE="/dev/tether_tun.pid"
STATEFILE="/dev/tether_tun.ifaces"
METAFILE="/dev/tether_tun.meta"
LOCKDIR="/dev/tether_tun.lock"
DIRTYFILE="/dev/tether_tun.dirty"
UDP_STREAM="/proc/sys/net/netfilter/nf_conntrack_udp_timeout_stream"
UDP_ORIG="/dev/tether_tun.udp_orig"
UDP_TOK="/dev/tether_tun.udp_tok"

ipt()  { iptables -w 5 "$@"; }
ipt6() { ip6tables -w 5 "$@"; }

iface_cidr() {
  ip -4 addr show dev "$1" 2>/dev/null | sed -n 's/.*inet \([0-9./]*\).*/\1/p' | head -n 1
}

iface_table() {
  sed -n "s/^[[:space:]]*\([0-9][0-9]*\)[[:space:]][[:space:]]*$1[[:space:]]*$/\1/p" "$RT" 2>/dev/null | head -n 1
}

# Auto-detect active tunnel interface (tun0, tun1, wg0, etc.) unless TUN_IFACE is explicitly set
active_tun_iface() {
  if [ -n "$TUN_IFACE" ]; then
    [ -d "/sys/class/net/$TUN_IFACE" ] && [ -n "$(iface_table "$TUN_IFACE")" ] && [ -n "$(iface_cidr "$TUN_IFACE")" ] && {
      echo "$TUN_IFACE"
      return 0
    }
    return 1
  fi

  # Primary: read connected tunnel NetworkAgentInfo from ConnectivityService
  for ifc in $(dumpsys connectivity 2>/dev/null \
    | sed -n 's/.*NetworkAgentInfo{.*state: CONNECTED\/CONNECTED.*InterfaceName: \([^[:space:]]*\) .*Transports: [A-Z_|]*VPN[[:space:]|].*/\1/p'); do
    [ -d "/sys/class/net/$ifc" ] && [ -n "$(iface_table "$ifc")" ] && [ -n "$(iface_cidr "$ifc")" ] && {
      echo "$ifc"
      return 0
    }
  done

  # Fallback: scan tun* interfaces registered in rt_tables with an IPv4 address
  for p in /sys/class/net/tun*; do
    [ -d "$p" ] || continue
    ifc="${p##*/}"
    [ -n "$(iface_table "$ifc")" ] && [ -n "$(iface_cidr "$ifc")" ] && {
      echo "$ifc"
      return 0
    }
  done
  return 1
}

# Auto-detect active tunnel IPv4 DNS unless TUN_DNS is explicitly set
tun_dns() {
  tun="$1"
  [ -n "$TUN_DNS" ] && { echo "$TUN_DNS"; return 0; }

  dns=$(dumpsys connectivity 2>/dev/null \
    | sed -n "s/.*NetworkAgentInfo{.*state: CONNECTED\/CONNECTED.*InterfaceName: ${tun} .*DnsAddresses: \[\([^]]*\)\].*/\1/p" \
    | tr ',' '\n' \
    | sed -n 's|^[[:space:]]*/\([0-9]\{1,3\}\.[0-9]\{1,3\}\.[0-9]\{1,3\}\.[0-9]\{1,3\}\)[[:space:]]*$|\1|p' \
    | head -n 1)
  if [ -n "$dns" ]; then
    echo "$dns"
    return 0
  fi

  # Fallback: derive .2 peer for /30 point-to-point TUN subnets (e.g. 198.18.0.1/30 -> 198.18.0.2)
  cidr=$(iface_cidr "$tun")
  case "$cidr" in
    *.*.*.1/30)
      echo "${cidr%.1/30}.2"
      return 0
      ;;
  esac
  return 1
}

stop_daemon() {
  [ -f "$PIDFILE" ] || return 0
  pid=$(cat "$PIDFILE" 2>/dev/null)
  if [ -n "$pid" ] && grep -qa "inotifyd" "/proc/$pid/cmdline" 2>/dev/null; then
    kill "$pid" 2>/dev/null || true
  fi
  rm -f "$PIDFILE"
}

rotate_udp_conntrack() {
  [ -w "$UDP_STREAM" ] || return 0
  cur=$(cat "$UDP_STREAM" 2>/dev/null)
  if [ -n "$cur" ] && [ "$cur" -gt 1 ] 2>/dev/null; then
    printf '%s\n' "$cur" > "$UDP_ORIG"
  fi
  tok="$$-$(cat /proc/uptime 2>/dev/null)"
  printf '%s\n' "$tok" > "$UDP_TOK"
  echo 1 > "$UDP_STREAM" 2>/dev/null
  (
    sleep 30
    [ "$(cat "$UDP_TOK" 2>/dev/null)" = "$tok" ] || exit 0
    orig=$(cat "$UDP_ORIG" 2>/dev/null)
    echo "${orig:-180}" > "$UDP_STREAM" 2>/dev/null
  ) </dev/null >/dev/null 2>&1 &
}

# Dynamically discover all active tethered interfaces (eth0, ap0/wlan1/swlan0, rndis0, etc.)
active_tether_ifaces() {
  tun="$1"
  ip rule show | sed -n 's/^18000:[[:space:]]*from all iif \([^[:space:]]*\) lookup .*/\1/p' | while read -r ifc; do
    case "$ifc" in
      ""|lo|tun*|dummy*|"$tun") continue ;;
      *) [ -d "/sys/class/net/$ifc" ] && echo "$ifc" ;;
    esac
  done | sort -u
}

ensure_jump() {
  # $1=ipt|ipt6 $2=table $3=parent_chain $4=target_chain
  "$1" -t "$2" -C "$3" -j "$4" 2>/dev/null || "$1" -t "$2" -I "$3" 1 -j "$4"
}

remove_chain() {
  # $1=ipt|ipt6 $2=table $3=parent_chain $4=target_chain
  while "$1" -t "$2" -D "$3" -j "$4" 2>/dev/null; do :; done
  "$1" -t "$2" -F "$4" 2>/dev/null || true
  "$1" -t "$2" -X "$4" 2>/dev/null || true
}

apply_rules() {
  tun="$1"
  table="$2"
  curr="$3"
  dns="$4"
  cidr=$(iface_cidr "$tun")
  [ -n "$cidr" ] && [ -n "$table" ] || return 1

  echo 1 > /proc/sys/net/ipv4/ip_forward 2>/dev/null

  while ip rule del pref "$PREF" 2>/dev/null; do :; done
  for ifc in $curr; do
    ip rule add pref "$PREF" iif "$ifc" lookup "$table" || return 1
  done

  # Atomic IPv4 commit (filter + mangle + nat in one iptables-restore call)
  {
    echo "*filter"
    echo ":$CHAIN - [0:0]"
    echo "-F $CHAIN"
    for ifc in $curr; do
      echo "-A $CHAIN -i $ifc -o $tun -j ACCEPT"
      echo "-A $CHAIN -i $tun -o $ifc -m conntrack --ctstate RELATED,ESTABLISHED -j ACCEPT"
    done
    echo "COMMIT"

    echo "*mangle"
    echo ":$CHAIN - [0:0]"
    echo "-F $CHAIN"
    for ifc in $curr; do
      echo "-A $CHAIN -i $ifc -o $tun -p tcp --tcp-flags SYN,RST SYN -j TCPMSS --clamp-mss-to-pmtu"
    done
    echo "COMMIT"

    echo "*nat"
    echo ":${CHAIN}_PRE - [0:0]"
    echo "-F ${CHAIN}_PRE"
    if [ -n "$dns" ]; then
      for ifc in $curr; do
        echo "-A ${CHAIN}_PRE -i $ifc -p udp --dport 53 -j DNAT --to-destination ${dns}:53"
        echo "-A ${CHAIN}_PRE -i $ifc -p tcp --dport 53 -j DNAT --to-destination ${dns}:53"
      done
    fi
    echo ":${CHAIN}_POST - [0:0]"
    echo "-F ${CHAIN}_POST"
    echo "-A ${CHAIN}_POST -o $tun ! -s $cidr -j MASQUERADE"
    echo "COMMIT"
  } | iptables-restore -w 5 -n || return 1

  ensure_jump ipt filter FORWARD     "$CHAIN"
  ensure_jump ipt mangle FORWARD     "$CHAIN"
  ensure_jump ipt nat    PREROUTING  "${CHAIN}_PRE"
  ensure_jump ipt nat    POSTROUTING "${CHAIN}_POST"

  # Atomic IPv6 leak prevention (gracefully skipped on IPv4-only kernels)
  if command -v ip6tables-restore >/dev/null 2>&1; then
    {
      echo "*filter"
      echo ":$CHAIN - [0:0]"
      echo "-F $CHAIN"
      for ifc in $curr; do
        echo "-A $CHAIN -i $ifc -j REJECT --reject-with icmp6-no-route"
      done
      echo "COMMIT"
    } | ip6tables-restore -w 5 -n 2>/dev/null && \
      ensure_jump ipt6 filter FORWARD "$CHAIN" 2>/dev/null || true
  fi
}

clear_rules() {
  had=0
  [ -s "$STATEFILE" ] && had=1
  rm -f "$STATEFILE" "$METAFILE"

  while ip rule del pref "$PREF" 2>/dev/null; do
    had=1
  done

  if [ "$had" = "1" ] || ipt -t filter -L "$CHAIN" >/dev/null 2>&1; then
    remove_chain ipt filter FORWARD     "$CHAIN"
    remove_chain ipt mangle FORWARD     "$CHAIN"
    remove_chain ipt nat    PREROUTING  "${CHAIN}_PRE"
    remove_chain ipt nat    POSTROUTING "${CHAIN}_POST"
    if command -v ip6tables >/dev/null 2>&1; then
      remove_chain ipt6 filter FORWARD "$CHAIN" 2>/dev/null || true
    fi
    rotate_udp_conntrack
  fi
}

_reconcile_once() {
  prev=$(cat "$STATEFILE" 2>/dev/null || true)
  prev_meta=$(cat "$METAFILE" 2>/dev/null || true)

  tun=$(active_tun_iface || true)
  if [ -z "$tun" ]; then
    if [ -n "$prev" ] || ip rule show | grep -q "^${PREF}:"; then
      clear_rules
    fi
    return 0
  fi

  curr=$(active_tether_ifaces "$tun")
  if [ -z "$curr" ]; then
    if [ -n "$prev" ] || ip rule show | grep -q "^${PREF}:"; then
      clear_rules
    fi
    return 0
  fi

  table=$(iface_table "$tun")
  if [ -z "$table" ]; then
    if [ -n "$prev" ] || ip rule show | grep -q "^${PREF}:"; then
      clear_rules
    fi
    return 0
  fi
  dns=$(tun_dns "$tun" || true)
  meta="${tun}|${table}|${dns}"

  # Fast-path no-op: interfaces, tunnel/table/DNS, and hooks all unchanged
  if [ "$curr" = "$prev" ] && [ "$meta" = "$prev_meta" ] && \
     ip rule show | grep -q "^${PREF}:" && \
     ipt -t filter -C FORWARD -j "$CHAIN" 2>/dev/null && \
     ipt -t nat -C PREROUTING -j "${CHAIN}_PRE" 2>/dev/null; then
    return 0
  fi

  if apply_rules "$tun" "$table" "$curr" "$dns"; then
    printf '%s\n' "$curr" > "$STATEFILE"
    printf '%s\n' "$meta" > "$METAFILE"
    if [ "$curr" != "$prev" ] || [ "$meta" != "$prev_meta" ]; then
      rotate_udp_conntrack
    fi
  fi
}

reconcile() {
  # Atomic lock with stale-PID recovery and dirty-flag coalescing
  if ! mkdir "$LOCKDIR" 2>/dev/null; then
    lpid=$(cat "$LOCKDIR/pid" 2>/dev/null)
    if [ -n "$lpid" ] && kill -0 "$lpid" 2>/dev/null; then
      : > "$DIRTYFILE"
      return 0
    fi
    rm -rf "$LOCKDIR"
    mkdir "$LOCKDIR" 2>/dev/null || { : > "$DIRTYFILE"; return 0; }
  fi
  printf '%s\n' "$$" > "$LOCKDIR/pid"
  trap 'rm -rf "$LOCKDIR"' EXIT INT TERM

  while :; do
    rm -f "$DIRTYFILE"
    _reconcile_once
    [ -f "$DIRTYFILE" ] || break
  done

  rm -rf "$LOCKDIR"
  trap - EXIT INT TERM
}
