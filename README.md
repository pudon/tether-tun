# TetherTun

> Event-driven Android root module (Magisk / KernelSU / APatch) to share VPN over Wi-Fi Hotspot, USB & Ethernet tethering — 0% idle CPU, zero polling, auto DNS.

极简事件驱动的 Android 共享网络走 VPN 模块，自动将 **Wi-Fi 热点 / USB 共享 / 以太网共享** 流量透明转发至本机 VPN（`tun` 虚拟网卡）。

## 特性

- **零轮询、0% 空闲 CPU**：单进程 `inotifyd` 监听 `/data/misc/net/rt_tables`，状态未变时直接跳过。
- **全动态自动适配**：自动探测活跃 VPN 网卡（`tun0` / `tun1` / `wg0`）、数字路由表 ID、VPN IPv4 DNS 与全部共享网卡，零硬编码。
- **原子规则管理**：独立规则链 + `iptables-restore -w 5 -n` 批量提交，无并发竞态、卸载零残留。
- **完整转发链路**：策略路由（`pref 17500`）+ `MASQUERADE` + `TCPMSS` 钳制 + DNS 透明转发 + IPv6 防泄漏 + 开关 VPN 自动刷新 UDP conntrack。
- **即装即用**：兼容 Magisk / KernelSU / APatch，支持模块页「操作」一键查看状态。

## 使用

1. 在 [Releases](https://github.com/pudon/tether-tun/releases) 下载 `tether-tun-magisk.zip`，于 Magisk / KernelSU / APatch 本地安装并重启。
2. 正常开关共享网络与 VPN 客户端即可，无需手动干预。

## 打包

```sh
./build.sh
```

## 说明

- `TUN_IFACE` 与 `TUN_DNS` 默认留空走全自动探测，特殊场景可在 `module/common.sh` 顶部手动指定。
- 使用 FakeIP 时若关闭 VPN 后个别域名（如 App Store）短时无法刷新，在客户端 `dns.fake-ip-filter` 中放行对应域名即可。

## License

MIT
