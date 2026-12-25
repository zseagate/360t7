# 360T7 单机优化：固件 / 升级、mihomo TUN 代理 + 去广告、BBR（附双机 802.11s Mesh 存档）

> **当前状态**：客厅 360T7（bleachwrt mini **25.12.6 r8458** / 内核 6.18.69）单机运行，网段 `192.168.9.0/24`
> （`.1` 主路由 PPPoE；卧室 AP 2026-12-09 起停用）。5G ch149/HE80 纯 AP，叠加
> **mihomo 代理 + 广告拦截 + 中文管理页**（纯 TUN 模式）+ **BBR** 拥塞控制。
> 详见下方更新记录。

> 一台 360 T7 路由器（MediaTek Filogic MT7981，OpenWrt 25.12 / bleachwrt mini）的长期折腾记录。
> 主线是**单机优化**：固件与升级流程、mihomo TUN 透明代理、anti-AD 去广告、中文网页订阅管理、
> 服务精简与 BBR；§0–§8 保留**两台组 802.11s mesh 无线回程 + 同 SSID 无缝漫游**的完整实战存档
> （含 `frequency=5745.0` 浮点坑），将来加第二台时可直接照做。
> 本文不含真实 SSID / 密码 / MAC，示例一律用占位名。

- 作者：zseagate
- 日期：2026-12-25
- 设备：360 T7（现单机运行；卧室 AP 已停用，双机方案见 §0–§8 存档）
- 固件：bleachwrt mini **25.12.7 r8471-c6e446b17**（OpenWrt 25.12.7，`mediatek/filogic`，内核 6.18.69；镜像见 `firmware/`）
- mihomo：**v1.19.35**（linux/arm64，go1.26.12；二进制存档见 `proxy/bin/`，校验值见 `SHA256SUMS`）
- 固件下载：[v2026.12.02 release](https://github.com/zseagate/360t7/releases/tag/v2026.12.02)（更新版镜像直接放仓库 `firmware/`）

---

## 更新记录

| 日期 | 内容 |
|---|---|
| 2026-12-25 | **升级 25.12.7 r8471 + 修复 uhttpd 预认证 RCE（GHSA-788h-w5m4-j5xv）**：`firmware/` 仅保留最新修复版 20261224（25.12.7），移除含漏洞的 20261210/20261221；升级写坏 mihomo 内核已用 `fetch-mihomo` 重装；新增升级后自动清理固件自带服务（`purge-bundled` + `bleachwrt-postupgrade`） |
| 2026-12-22 | **固件/内核入库存档（版本一致性）**：`firmware/` 补 25.12.6 r8458 镜像（sha256 已与设备核对），20261210 留作回滚；新增 `proxy/bin/mihomo-linux-arm64-v1.19.35.gz`（20MB，解压后 sha256 = 设备 `/usr/bin/mihomo` 的 `482a2c24…`）；根目录新增 `SHA256SUMS`；`.gitignore` 不再排除内核包 |
| 2026-12-22 | **fake-ip × 国内旁路冲突（国内 111Mbps → 800M+）**：升级重建后代理一开国内只有 111Mbps。两因叠加：① overlay 丢失重建后 `china_ip_list.txt` 没生成，`route-exclude-address` 退化成 `0.0.0.0/32`；② DNS 切 `fake-ip` 后客户端只拿到 `198.18.x.x`，按真实 IP 匹配的国内旁路永远不命中，全部流量灌进 TUN。修法：`fake-ip-filter` 加 `geosite:cn`（国内域名返真实 IP）+ 重跑 `chinaip-update`（8766 条）；关代理 810Mbps、开代理国内同速 |
| 2026-12-21 | **仓库瘦身 + 并入 5G 回程记录**：删除误提交的 `proxy/gen-config.sh.bak`、`scripts/` 下与 `proxy/` 完全重复的 `pre-upgrade-backup.sh` / `upgrade-check.sh`；原独立仓库 `360t7-mesh-5g-backhaul` 并入本篇 §1.1（改造前后对比 + 步骤 + 回滚），诊断脚本收进 `scripts/mesh-5g-backhaul.sh`，原仓库已归档 |
| 2026-12-20 | **仓库改名 `360t7-mesh` → `360t7`**：卧室 AP 停用后主线已是单机优化（固件/升级、代理、去广告、服务精简），mesh 降级为 §0–§8 存档；同步 README 标题与状态块、§1/§2 标题、仓库结构树、内部链接与 `proxy/README.md` 交叉引用（旧 URL 由 GitHub 301 跳转） |
| 2026-12-13 | **固件升级事故 + 全新恢复 + install.sh 增强**：① 网页 sysupgrade 选"保留配置"仍丢配置——升级写入中断（mihomo 内核截断成 36MB、运维脚本/网段/PPPoE 全丢）；靠升级前 LuCI 全量备份（含完整 57MB 内核）全新恢复。教训：**升级前先生成备份**、优先 SSH `sysupgrade`、升级后跑验收清单；② 固件升 R26.12.10（内核 6.18.67），固件镜像入仓库 `firmware/`；③ **install.sh 新增第 9 步 BBR**（turboacc `bbr_cca=1` + `/etc/sysctl.d/99-bbr.conf` 并写入 sysupgrade.conf；本内核不支持运行时改 qdisc，fq_codel 下 BBR 照常工作）与第 10 步**服务菜单清理**（卸 PassWall 等 14 个应用+语言包，保留 firewall/turboacc，清残留；LuCI 服务菜单现只剩「代理管理」） |
| 2026-12-11 | **出厂重置重建**：路由器恢复出厂后从零部署代理全套（mihomo v1.19.34 + 5 订阅 + 96,199 条广告规则）；`install.sh` 补 DHCP DNS option 6（显式下发 192.168.9.1 给客户端）；cron 备份改周一 4:00 + KEEP=7；LuCI 服务菜单精简至只剩「代理管理」；2.4G 定 ch6/HT20（避开自家 D1 同频 + 打印机 11n 兼容）；**防火墙坑：清理服务时误删 mihomo0 出 zone → 代理开启后客户端断网**（已修复 + 记入约束） |
| 2026-12-09 | **订阅详情补全（已用/总量/剩余/到期）**：订阅列表每行显示 `已用 X / 总量（N%）｜剩余 Y｜到期 日期（N 天）`；根因是 `Matcha_Network` 订阅为 301 跳转，`curl` 没加 `-L` 拿不到 `subscription-userinfo` 头（误以为是机场不提供）；加 `-L` 后 5 个订阅全部有数据，另加 10 分钟缓存（首次 6-7 秒 → 之后 0.5 秒），新增订阅同样立即显示 |
| 2026-12-09 | **备份可下载/恢复 + 互斥默认关闭**：管理页备份列表加「下载/恢复」（恢复后台执行、约 10-20 秒、自动按代理状态对齐 DNS，且不会把管理页回退成旧版）；备份排除机场缓存后「内容去重」真正生效（之前 provider 每小时重写导致天天新备份）；卧室 AP 停用后 `mihomo-switch` 双机互斥改为 `peer-check` 标记开关（默认不探测，省 3 秒）；管理页「恢复」实测通过。另：Turbo ACC DNS 守卫补丁（`scripts/patch-turboacc-dns.sh`） |
| 2026-12-05 | **mesh 回程 2.4G→5G**：双机新固件（24.10.5/内核 6.18.65）不再压单流，mesh 从 radio0(2.4G) 改回 radio1(5G ch149/HE80)；回程 -45dBm/1200.9Mbps 双流（metric 7），远超旧 2.4G ~110Mbps 上限；radio0 改纯 AP；roam-steer.neighbors 已更新 5G NR |
| 2026-12-04 | **网段迁移 10→9 + 双机刷新固件**：两台统一 `192.168.9.x`（客厅 PPPoE 主路由 / 卧室哑 AP）；新固件浮点坑原生修复（免打补丁）；**mesh 接口必须 `network='lan'` 才进 br-lan**（缺该字段 plink ESTAB 但 L2 不通）；5G HE40→**HE80** 恢复（手机实测 827.76Mbps）；光猫换新改桥接，PPPoE 拨号成功；DoH 改 doh.pub 优先 + `ipv6:false` 防污染 AAAA；USB WiFi 网卡抢路由坑（Mac"代理没生效"元凶） |
| 2026-12-03 | **README 同步至当前方案**：§1-§7 全面更新为 2.4G mesh + 双 5G AP 拓扑；代理章节补连接管理/分流验证/节点详情/全局模式/日志/国内旁路/备份删除/规则刷新；顶部警告块修正（不再标旧方案）；SSID 占位/功率值/固件版本对齐实际部署 |
| 2026-12-03 | **mihomo 管理页 P2-P4**：连接管理（实时连接列表+关闭）、分流验证（域名经代理/直连对比）、节点详情（点节点名展开类型/服务器/端口/传输/加密）、日志查看器（30 条 mihomo 日志着色）、地区管理（页面增删分组）、TUN/GeoIP 信息展示、全局模式切换（rule/global）、订阅节点数统计 |
| 2026-12-03 | **mihomo 管理页优化**：规则命中统计加手动刷新按钮；备份列表加手动删除按钮；删全局模式死代码+去 direct 按钮（避免与出口 DIRECT 重叠）+ status 端点加 mode 字段实现初始高亮 |
| 2026-12-03 | **mihomo 管理页 P0-P1**：运行状态卡（内核/内存/运行时长/DNS 链路）、规则命中统计（hitCount）、延迟列表钉死节点、出口 IP 验证、订阅 URL 原地编辑、延迟列表过滤、自定义测试端点、备份入口 |
| 2026-11-24 | 客厅 mihomo 升级 v1.19.34；卧室卸载代理（释放 overlay 31MB）；面板版本标签注入 |
| 2026-11-13 | **mesh 重构**：回程从 5G 移到 2.4G(radio0)，5G 两台纯 AP（ch36/HE80/29dBm）；roam-steer v3（纯建议式 11v 引导，不断线）；roam-stats 掉线统计 |
| 2026-11-12 | 国内直连旁路（`tun.route-exclude-address` 7456 条中国 IP 段），国内 Speedtest 132→481Mbps |
| 2026-11-11 | 5G HE80→HE40（边缘覆盖优化）；roam-steer v2→v3（移除 del_client，纯建议式引导） |
| 2026-11-02 | 代理总开关 `mihomo-switch`；OOM 防护（GOGC=40 GOMEMLIMIT=80MiB）；订阅管理页增强（地区分组/出口切换/面板免登录） |
| 2026-10-28 | mihomo TUN 模式部署；广告拦截 anti-AD；中文网页管理页；订阅管理 CGI |

---

## 目录

- [0. TL;DR（一句话版 · 双机 mesh 存档）](#0-tldr一句话版--双机-mesh-存档)
- [1. 拓扑（双机 5G mesh，历史存档）](#1-拓扑双机-5g-mesh历史存档)
- [2. 频道规划表](#2-频道规划表历史存档必须两台完全对齐的部分加粗)
- [3. 客厅侧配置](#3-客厅侧配置只加一个-mesh-接口)
- [4. 卧室侧配置（做哑 AP）](#4-卧室侧配置做哑-ap)
- [5. 验收清单](#5-验收清单)
- [6. ⚠️ 实战排坑记录](#6-️-实战排坑记录真坑都在这)
- [6.5 双机重建实录（2026-12-04）](#65-双机重建实录2026-12-04刷新固件--网段迁移)
- [7. 性能数据](#7-性能数据本次实测)
- [8. 常见坑速查](#8-常见坑速查)
- [9. 进阶：代理 + 广告拦截（mihomo）](#9-进阶代理--广告拦截mihomo)
- [10. 仓库结构](#10-仓库结构)
- [11. 一键验收脚本](#11-一键验收脚本)
- [12. 安全与脱敏](#12-安全与脱敏)
- [13. License](#13-license)
- 进阶文档：[proxy/README.md](proxy/README.md)（安装、使用、排坑）

---

## 0. TL;DR（一句话版 · 双机 mesh 存档）

> ⚠️ **存档范围**：§0–§8 描述的是 2026-09~12 的**双机方案**（客厅主路由 + 卧室哑 AP）。卧室 AP 自
> 2026-12-09 起停用，当前单机运行；以下配置原样保留，恢复第二台时照做即可。当前主线见
> [§9 代理 + 广告拦截](#9-进阶代理--广告拦截mihomo) 与 [proxy/README.md](proxy/README.md)。

用 **5G(radio1) 建 802.11s mesh 无线回程**（ch149/HE80，mesh+AP 共用电台但新固件不压单流），2.4G(radio0) 两台都纯给客户端（ch1/HE20）；
客厅作为主路由（DHCP + PPPoE），卧室做成**哑 AP**（关 DHCP/DNS、LAN 改同网段 IP）；
两台 5G 同信道同 SSID，经 mesh 桥接后自动漫游；
部署 **roam-steer v3**（纯建议式 11v 引导，不断线）处理边界弱信号客户端。
而真正把人坑了一下午的，是 `/lib/netifd/wireless/mac80211.sh` 里一个
**`frequency=5745.0` 浮点值导致 wpa_supplicant 拒认配置**的 bug——**不是 SAE 的问题**，
也不是 encryption 用 `psk2` 的问题，别被表象骗了。
（注：**2026-12 固件 24.10.5 已原生修复此 bug**，新机免打补丁；旧固件仍需下面的补丁。）

---

## 1. 拓扑（双机 5G mesh，历史存档）

```
        客户端 (手机/电脑)                        客户端 (手机/笔记本)
            │  同一套 SSID，同一密码                   │
            ▼                                        ▼
 ┌──────────────────────────┐                      ┌──────────────────────────┐
 │  客厅路由  192.168.9.1    │                      │  卧室路由  192.168.9.2    │
 │  (主路由 PPPoE, DHCP 开)   │                      │  (哑 AP, DHCP/DNS 关)     │
 │                          │                      │                          │
 │ radio0(2.4G ch1/HE20):   │                      │ radio0(2.4G ch1/HE20):   │
 │   wlan0-1 = AP greenzx_2.4G                     │   wlan0-1 = AP greenzx_2.4G
 │ radio1(5G ch149/HE80):   │                      │ radio1(5G ch149/HE80):   │
 │   wlan1 = mesh point ◄═════════════════════════►│   wlan1 = mesh point     │
 │   wlan1-1 = AP greenzx_5G                       │   wlan1-1 = AP greenzx_5G
 └──────────────────────────┘   5G 802.11s mesh   └──────────────────────────┘
                                (greenzx-mesh, ch149/HE80)
```

- **回程走 5G(radio1) 802.11s mesh**（mesh+AP 共用电台，新固件不压单流），2.4G(radio0) 两台纯给客户端；
- 两台 5G 同信道（ch149/HE80/29dBm）→ 客户端在客厅/卧室间自动漫游；
- **两台之间只有 mesh 无线这一条路径**，没有网线直连；
- `br-lan` **STP 未开**（详见 §6 环路风险）；
- 回程物理上限：5G mesh **-45dBm / 1200.9Mbps 双流**（metric 7），不再是瓶颈；
- 5G 客户端链路：客厅近处 iPhone **895.68Mbps**（2SS HE80），卧室 **-53dBm / 1200.9Mbps**；
- ⚠️ **mesh 接口必须 `network='lan'` 才会进 br-lan**——缺该字段时 plink ESTAB 但 L2 不通（ping 100% 丢）。

### 1.1 5G 回程改造实录（2026-12-05，原 `360t7-mesh-5g-backhaul` 仓库并入）

把回程从 2.4G(radio0) 迁到 5G(radio1) 时的现场取证。诊断脚本：`scripts/mesh-5g-backhaul.sh`（只读，前后各跑一次对比）。

**改造前：2.4G 回程已经劣化到崩溃边缘**

| 指标 | 数值 | 评价 |
|---|---|---|
| 主路由侧接收信号 | **-98 dBm** | 接近底噪 |
| TX 速率 | 34.4 Mbps（HE-MCS 1） | 极低 |
| TX 失败率 | **35.1%** | 每 3 个包丢 1 个 |
| 回程有效吞吐 | ~10-15 Mbps | 严重瓶颈 |
| Mesh metric | 269 | 偏高 |

后果：iPhone 空口协商 1200Mbps，端到端只有 10-15Mbps，跨节点延迟 50-100ms。

**改造后：5G 回程**

| 指标 | 2.4G（前） | 5G（后） | 变化 |
|---|---|---|---|
| 回程信号 | -98 dBm | **-45 dBm** | +53 dB |
| TX / RX 速率 | 34.4 / 68.8 Mbps | **1200.9 / 1200.9 Mbps** | 35× / 17× |
| TX 失败率 | 35.1% | **3.1%** | ↓90% |
| Mesh metric | 269 | **8** | ↓97% |
| 预期吞吐 | 30 Mbps | **978 Mbps** | 33× |
| 跨节点延迟 | 50-100 ms | **<1 ms** | ↓ 50-100× |
| iPhone → 互联网 | ~100 ms | **~5 ms** | ↓20× |

**步骤要点**（完整 uci 命令见 §3/§4，这里只记当时踩到的顺序问题）

1. 两台先备份：`cp /etc/config/wireless /etc/config/wireless.bak.5gmesh`；
2. 两台各删掉 2.4G mesh 段（`uci delete wireless.mesh_radio0` / `uci delete wireless.@wifi-iface[2]`），
   新建 `wireless.mesh_radio1`（`device=radio1, mode=mesh, mesh_id=greenzx-mesh, network=lan, noscan=1`）；
3. ⚠️ **两台不能同时 `wifi reload`**——同时执行会双方都断连、组不成网。正确顺序：
   先改主路由并重启，等它起来再物理断电重启对端；
4. 验证：`iw dev <mesh接口> mpath dump`（两边都应看到对方）、`iw dev <mesh接口> station dump`（看信号/速率/tx failed）。

**回滚**：两台 `cp /etc/config/wireless.bak.5gmesh /etc/config/wireless && uci commit wireless && reboot`。

> 注：上表是 2026-12-05 单次现场记录；§7 的 2.4G 回程数据（-85dBm / ~110Mbps）是更早一次测量的结果，
> 说明同一套 2.4G 回程在不同摆位/干扰下差别极大——这也是后来彻底放弃 2.4G 回程的原因。

---

## 2. 频道规划表（历史存档，必须两台完全对齐的部分加粗）

| 项 | 客厅（主） | 卧室（哑 AP） | 备注 |
|---|---|---|---|
| LAN IP | **192.168.9.1** | **192.168.9.2** | 卧室默认 192.168.1.1 必须改 |
| 2.4G 信道 / 带宽 | **ch1 / HE20** | **ch1 / HE20** | 纯 AP（无 mesh），两台同频 |
| 2.4G 发射功率 | **27 dBm** | **27 dBm** | 客户端覆盖 |
| 5G 信道 / 带宽 | **ch149 / HE80 + noscan=1** | **ch149 / HE80 + noscan=1** | mesh+AP 共存，同信道自动漫游 |
| 5G 发射功率 | **29 dBm** | **29 dBm** | 两台对齐，边界不吸人 |
| SSID（2.4G） | `greenzx_2.4G` | 同名同密码 | |
| SSID（5G） | `greenzx_5G` | 同名同密码 | |
| encryption | `psk-mixed` | 同 | |
| 802.11r | `ieee80211r=1, mobility_domain=4f57, ft_over_ds=1, ft_psk_generate_local=1` | **同，一字不差** | |
| 802.11k | `ieee80211k=1` | 同 | |
| 802.11v | `bss_transition=1, wnm_sleep_mode=1` | 同 | ⚠️ 注意键名不是 `ieee80211v`，见坑2 |
| mesh | `mode=mesh, mesh_id=greenzx-mesh, network=lan, mesh_fwding=1, noscan=1` | 同 | **绑 radio1（5G）** |
| mesh encryption | `none`（开放 mesh） | 同 | 5G mesh 不加密 |
| DHCP | 开（唯一 DHCP） | **关**：`dhcp.lan.ignore=1`，并 `disable` dnsmasq/odhcpd | |
| roam-steer | `/usr/sbin/roam-steer` + init（30s 循环） | 同（各自管各自 BSS） | v3 纯建议式 11v |
| 其他 | hostname `360t7` | — | |

> ⚠️ 同 SSID 必须保证 **密码、加密方式、mobility_domain、802.11r/k/v 全部一致**，任何一个不一致都会导致漫游握手失败。
> ⚠️ mesh 绑 **radio1（5G）**，不是 radio0（2.4G）——2026-12-05 改回 5G mesh（新固件不压单流，回程 1200.9Mbps 双流）。

---

## 3. 客厅侧配置（mesh 绑 radio0/2.4G，5G 纯 AP）

```sh
# 1) 5G 主信道钉死
uci set wireless.radio1.noscan='1'

# 2) 漫游参数（三把 r/k/v，5G radio1）
uci set wireless.default_radio1.ieee80211r='1'
uci set wireless.default_radio1.mobility_domain='4f57'
uci set wireless.default_radio1.ft_over_ds='1'
uci set wireless.default_radio1.ft_psk_generate_local='1'
uci set wireless.default_radio1.ieee80211k='1'
uci set wireless.default_radio1.bss_transition='1'
uci set wireless.default_radio1.wnm_sleep_mode='1'

# 3) 802.11s mesh 回程 —— 绑 radio0（2.4G）
uci set wireless.mesh0=wifi-iface
uci set wireless.mesh0.device='radio0'
uci set wireless.mesh0.mode='mesh'
uci set wireless.mesh0.mesh_id='greenzx-mesh'
uci set wireless.mesh0.mesh_fwding='1'
uci set wireless.mesh0.network='lan'
uci set wireless.mesh0.noscan='1'
uci commit wireless

# 4) 应用（2.4G reload 不会断 5G）
wifi reload radio0
# mesh 接口名不写死，用 iw dev <if> info 判 type: mesh point
```

## 4. 卧室侧配置（做哑 AP，mesh 绑 radio0/2.4G）

```sh
# 0) 备份
BK=/root/config-backup-$(date +%Y%m%d-%H%M)
cp -a /etc/config "$BK"

# 1) LAN 换网段 + 变成哑 AP
uci set network.lan.ipaddr='192.168.9.2'
uci set network.lan.netmask='255.255.255.0'
uci set network.lan.gateway='192.168.9.1'
uci set network.lan.dns='192.168.9.1'
uci commit network

uci set dhcp.lan.ignore='1'
uci commit dhcp
/etc/init.d/dnsmasq stop && /etc/init.d/dnsmasq disable
/etc/init.d/odhcpd stop && /etc/init.d/odhcpd disable

# 2) 频道（与客厅对齐的部分,**必须一样**）
uci set wireless.radio0.channel='1'
uci set wireless.radio0.htmode='HE20'
uci set wireless.radio1.channel='149'
uci set wireless.radio1.htmode='HE80'
uci set wireless.radio1.noscan='1'
uci set wireless.radio1.txpower='29'

# 3) SSID/密码/漫游 —— 与客厅一字不差
uci set wireless.default_radio0.ssid='greenzx_2.4G'
uci set wireless.default_radio0.encryption='psk-mixed'
uci set wireless.default_radio0.key='<WiFi密码>'
uci set wireless.default_radio1.ssid='greenzx_5G'
uci set wireless.default_radio1.encryption='psk-mixed'
uci set wireless.default_radio1.key='<WiFi密码>'
uci set wireless.default_radio1.ieee80211r='1'
uci set wireless.default_radio1.mobility_domain='4f57'
uci set wireless.default_radio1.ft_over_ds='1'
uci set wireless.default_radio1.ft_psk_generate_local='1'
uci set wireless.default_radio1.ieee80211k='1'
uci set wireless.default_radio1.bss_transition='1'
uci set wireless.default_radio1.wnm_sleep_mode='1'

# 4) mesh —— 绑 radio0（2.4G），与客厅参数完全一致
uci set wireless.mesh0=wifi-iface
uci set wireless.mesh0.device='radio0'
uci set wireless.mesh0.mode='mesh'
uci set wireless.mesh0.mesh_id='greenzx-mesh'
uci set wireless.mesh0.mesh_fwding='1'
uci set wireless.mesh0.network='lan'
uci set wireless.mesh0.noscan='1'
uci commit wireless
wifi reload radio0
```

## 5. 验收清单

```sh
# Ⅰ 2.4G 上是否有 mesh 接口 + 它是不是真的在 802.11s
iw dev | grep -E "Interface|type"          # 应看到一个 type: mesh point
# mesh 接口名不写死：iw dev <if> info 判 type: mesh point
iw dev <mesh接口> info                      # 应是 ch1/20MHz

# Ⅱ mesh plink 状态(两台都看)
iw dev <mesh接口> station dump | grep -E "^Station|plink|bitrate|signal"
#    → plink: ESTAB

# Ⅲ mpath 表
iw dev <mesh接口> mpath dump                # 应有一条到对端的路

# Ⅳ 跨 mesh 端到端(在哑 AP 上 ping 主路由)
ping -c 5 192.168.9.1                      # 0% 丢包
ping -c 5 -s 1400 192.168.9.1              # 大包也 0%

# Ⅴ 环路检测:同一 MAC 不应被学在多个端口
brctl showmacs br-lan | awk 'NR>2 && $2=="no"{mac=$1;c[mac]++}END{for(m in c) if(c[m]>1)print "DUP:",m}'

# Ⅵ 802.11r/k/v 是否真的在 hostapd 里生效(不是 uci 里"看起来开了")
grep -E "bss_transition|wnm_sleep|rrm_neighbor|mobility_domain|ft_" /var/run/hostapd-phy1.conf

# Ⅶ 5G 两台同信道
iw dev wlan1 info | grep channel            # 两台都应是 149

# Ⅷ mesh 接口在桥里（2026-12-04 新增必查项）
brctl show br-lan | grep wlan0              # mesh 接口必须出现在 br-lan 成员里
                                            # 缺它 = plink ESTAB 但 L2 不通
```

---

## 6. ⚠️ 实战排坑记录（真坑都在这）

### 坑 1：mesh 一直 `IFUP_ERROR`,根因根本不在 SAE

**表象**（多人遇到都以为是 SAE 不行）：
```
netifd: radio1 (7500): Cannot find device "wlan1"
netifd: radio1 (7500): Interface 1 setup failed: IFUP_ERROR / WPA_SUPPLICANT_FAILED
wpa_supplicant: Failed to read or parse configuration '/var/run/wpa_supplicant-wlan1.conf'
```
换 `psk2`、换 key、换驱动、重启路由器都**不解决**。

**真正日志里的一行：**
```
wpa_supplicant: Line 11: invalid number "5745.0"
wpa_supplicant: Line 11: failed to parse frequency '5745.0'.
wpa_supplicant: Line 17: failed to parse network block.
```

**根因**：新版 `iw`（6.17）`iw phy info` 输出频率为 **`5745.0 MHz`（浮点）**，
而 `netifd` 的 `get_freq()` 直接 `awk '{print $2}'` 截取，结果就是 `frequency=5745.0`。
wpa_supplicant 不接受小数 → 整个 network 块解析失败 → mesh 压根没启动。

**一锤子修复**（两台都要打；overlay 可写层、重启保留；**sysupgrade 会丢失**）：

> ⚠️ **2026-12 固件 24.10.5（内核 6.18.65）已原生修复此 bug**——`mac80211.sh` 第 1065 行
> 已是 `print int($2)`，刷新固件**免打补丁**；旧固件（20260828 及更早）仍需下面这行。
> 判断方法：`grep -n "print int" /lib/netifd/wireless/mac80211.sh`，有输出即已修复。

```sh
# /lib/netifd/wireless/mac80211.sh 第 1065 行
- print $2
+ print int($2)
```
做成正则替换（脚本已放在本仓库 [patches/fix-mesh-frequency.sh](patches/fix-mesh-frequency.sh)）：

```sh
sed -i 's/^	print \$2$/	print int($2)/' /lib/netifd/wireless/mac80211.sh
```

**容易踩的延伸坑 ×3：**

1. **mesh 模式下 hostapd.sh 强制走 SAE**（1346/1380 行把 `wpa_key_mgmt=SAE` 写死），
   所以 uci 里 `encryption=` 填 `sae` 还是 `psk2` **效果一样**，别再期待改它就能翻盘。
2. **单次 `wifi reload` 不一定重建 mesh 接口**，要用：
   ```
   wifi down radio1 && sleep 3 && wifi up radio1
   ```
3. **在同一张 radio 上同时建 AP + mesh 有一个 ifname 争用**：
   AP 先抢 `wlan1`，mesh 就拿不到了 → `Cannot find device "wlan1"`。
   **可靠做法是"两阶段起无线"**：
   ```
   # 阶段一:先把 AP 关掉,让 mesh 拿到 wlan1
   uci set wireless.default_radio1.disabled='1'; uci commit wireless
   wifi reload radio1; sleep 8
   # 阶段二:把 AP 加回来,自动落到 wlan1-1
   uci set wireless.default_radio1.disabled='0'; uci commit wireless
   wifi reload radio1; sleep 10
   ```
   且建议**断电前把上面的启动路径固化**（用 `/etc/rc.local` 或热插拔脚本），
   否则重启一次踩一次。

### 坑 2：LuCI/uci 里 `ieee80211v='1'` 看似开了，实际是死的

`hostapd.sh` **根本不读取** `ieee80211v` 这个键，只读 `bss_transition`：

```sh
# /lib/netifd/hostapd.sh
857: json_get_vars ... wnm_sleep_mode ... bss_transition mbo
858: set_default bss_transition 0          # ← 默认还是 0
869: [ "$bss_transition" -eq "1" ] && append bss_conf "bss_transition=1" "$N"
```

**正确写法：**
```sh
uci set wireless.default_radioX.bss_transition='1'
uci set wireless.default_radioX.wnm_sleep_mode='1'
```

**验证不是"看起来"而是"真的在"**：
```sh
grep -E "bss_transition|wnm_sleep|rrm_neighbor|mobility_domain|ft_" /var/run/hostapd-phy0.conf
```
（我们两台最初 `grep bss_transition` 都是空的——LuCI 界面欺骗性 pretty 强。）

### 坑 3：绿（mesh enkrypted）在客户端侧一直"看不到对端"

表现为两边 `iw dev wlan1 station dump` 都是**空**，`mpath dump` 也空。
排查顺序要牢记：

```sh
1. 两台 mesh_id 一致       → uci get wireless.mesh5g.mesh_id
2. 两台 SAE 密码一致        → 用同一个变量/文件，别手动改两处
3. 两台 5G 主信道一致       → iw dev wlan1 info                         ← 最常见"一强一弱"
4. 双方 radio 都 up        → ubus call network.wireless status
5. 是否真有 mesh 接口       → iw dev | grep "type: mesh point"
```

如果第 5 步发现接口都存在但 `NO-CARRIER`，**第一优先回头检查日志里有没有
`invalid number "5745.0"`（坑1）**——这是这次最耗时的一段。

### 坑 4：卧室改 LAN IP 会留下"绑死在旧 IP"的服务

把 LAN 从 `192.168.1.1` 改到 `192.168.9.2` 后，netifd 里的 `ifup lan` 只是换地址，
**已经用旧地址 bind 的进程不会自动 rebind**：

| 服务 | 现象 | 修法 |
|---|---|---|
| `ttyd`（LuCI 的"终端"） | `netstat -lnt` 仍看到它监听 `192.168.1.1:7681`，新地址端口**拒绝连接** | `/etc/init.d/ttyd restart` |

排查命令：
```sh
netstat -lnt | grep "192.168.1.1"     # 一切"绑死在旧网段"的服务
```

### 坑 5：环路隐患（务必读这段）

两台的 `br-lan` **STP 都是关的**，而 mesh 和有线网口都桥在 `br-lan` 上。
确认没有环路 JIT 之前,下面的组合就是"广播风暴现场":

- ❌ 两台之间再拉一根 `LAN↔LAN` 网线 + mesh 同时存在 = **二层环路**
- ❌ 两台都插同一个交换机的 LAN + 无 STP = **二层环路**

**正确姿势：**
- 只用 mesh → **谁也别用网线把两台 LAN 串起来**
- 真要用有线回程 → **先把 mesh 禁了**（`uci set wireless.mesh5g.disabled='1'; uci commit wireless`）
- 或者把 `br-lan` 的 STP 打开，然后任选

**环路自检一行**（我们现场实际跑过，干净）：
```sh
brctl showmacs br-lan | awk 'NR>2 && $2=="no"{c[$1]++}END{for(m in c)if(c[m]>1)print "DUP:",m,c[m]}'
```

### 坑 6：边界区域"WiFi 已连接，但无法访问互联网"

**现象**：在客厅与卧室中间的位置，手机显示连上了 5G，但实际打不开网页（Android 还会提示"已连接，无法访问互联网"）。

**两个叠加原因**：

1. **发射功率不对称**（历史问题，已修）：早期客厅 5G 设了 29 dBm，卧室只有 23 dBm。边界处客厅信号仍然"看起来更强"，
   客户端就挂在客厅那台上，实际已经 -80dBm 左右，重传高、速率掉到几十 Mbps 甚至 0。
2. **没有主动"赶人"机制**：802.11r/k/v 只是"能力"，AP 不会主动让客户端走。
   本固件的 hostapd ubus **不支持 `rrm_nr_set` 字符串格式**（返回 `Invalid argument`），
   所以 11k 邻居表注入不了；11v 也只是"允许客户端请求切换"，默认没人发引导帧。

**修法**：

```sh
# ① 功率对齐（两台 5G 都 29 dBm；改完立即验证 mesh 不受影响）
uci set wireless.radio1.txpower='29'; uci commit wireless
iw phy phy1 set txpower fixed 2900          # 立即生效，不用重启无线

# ② 部署 roam-steer：每 30s 扫一次，对弱信号客户端发「纯建议式」11v 引导（不断线）
scp scripts/roam-steer.sh root@192.168.9.1:/usr/sbin/roam-steer
scp scripts/roam-steer.init root@192.168.9.1:/etc/init.d/roam-steer
ssh root@192.168.9.1 '/etc/init.d/roam-steer enable && /etc/init.d/roam-steer start'
# 两台都要装：各自负责自己 BSS 上的客户端
```

`roam-steer` 的实现要点（**v3，2026-11-11**）：

> **v3 的核心转向：不再主动断开任何客户端。**
> v2 的"引导"其实是 `disassociation_imminent=true`（客户端 10ms 内被强制断），
> 且**没带候选 AP 列表**。实测日志里典型形态：
>
> ```
> 19:13:35 roam-steer: bss_tm_req 46:0a:...@wlan1-1   ← 发"引导"
> 19:13:36 hostapd:   AP-STA-DISCONNECTED 46:0a:...
> 19:13:36 hostapd:   associated (aid 2)  46:0a:...  ← 1 秒后回到同一个 AP
> ```
>
> 等于每隔十几分钟给手机断一次，什么也没换来（用户在客厅与卧室之间，
> 两台实测 -75~-81dBm 与 -76~-78dBm，**两台都弱**，往哪边赶都一样）。

v3 的行为：

- **只发建议**：`disassociation_imminent=false` + `disassociation_timer=0`，客户端可以不理，**不会掉线**；
- **带候选列表**：`neighbors` 里放对端 AP 的 Neighbor Report，手机才知道"该去哪里"。
  不带候选时客户端只会原地重连，是 v2 失败的根因；
- **不发 `del_client`**：强踢等于用户可感知的断网，已从脚本中移除；
- **退避**：`BASE_CD=900s` 按轮次翻倍（900→1800→3600s），满 `MAX_ROUNDS=3` 次后静音 `MUTE=3600s`；
- **接口名不写死**：用 `iw dev <if> info` 的 `type` 和频段动态识别 AP / mesh 接口
  （radio1 上 AP 和 mesh 谁叫 `wlan1-1`、谁叫 `wlan1-2` 取决于 netifd 创建顺序，重载后会互换）；
- **安全阀**：5G 侧先探测 mesh 回程有无对端，对端离线时整周期跳过（日志
  `mesh 回程无对端(另一台 AP 疑似离线)`，每小时最多一次）；2.4G 侧要求 5G AP 存在。

参数：`THRESH=-78` `MIN_AGE=120` `BASE_CD=900` `MAX_ROUNDS=3` `MUTE=3600`（均可环境变量覆盖）。

#### 生成邻居候选列表（v3 必需）

邻居候选是**对端 AP 的 Neighbor Report**。本固件的 `rrm_nr_set` 无论数组还是字符串格式都返回
`Invalid argument`，所以 11k 邻居表注入不了——但**直接把 NR 塞进 11v 请求的 `neighbors` 是可行的**
（`bss_transition_request` 的 `neighbors` 接受的正是 `rrm_nr_get_own` 输出的那串 hex）：

```sh
# 在【对端】路由器上取值，写到【本机】/etc/roam-steer.neighbors
ubus call hostapd.wlan1-1 rrm_nr_get_own   # 5G，取 value 的第 3 个字段
ubus call hostapd.wlan0   rrm_nr_get_own   # 2.4G

# 结果文件格式（每行 "<频段> <hex>"）：
#   5g e2ef027294b2ef5900007e95090603019700
#   2g e0ef027294b1ef4900005101070603000100
```

⚠️ **改过信道/带宽/信道宽度后必须重新生成**——hex 里编码了 op class + 信道 + 带宽，
HE80→HE40 后内容就从 `...00008095...` 变成 `...00007e95...`。
文件已加入 `/etc/sysupgrade.conf` 保留清单。

#### 5G 回程 HE80 → HE40 → HE80 的历史

2026-11-11 曾将 5G HE80 降到 HE40（每子载波 +3dB 改善边缘重传），代价是 mesh 回程腰斩。
2026-11-13 重构后 mesh 移到 2.4G，5G 不再有 mesh 占用，**恢复 HE80**：

```sh
uci set wireless.radio1.htmode='HE80'   # 两台都要改
uci commit wireless
wifi reload radio1
# 改带宽/信道后必须重新生成 /etc/roam-steer.neighbors
```

⚠️ `wifi reload radio1` 之后 **mesh 接口可能会改名**（`wlan1` → `wlan1-2`），
且不一定自动重建；必要时 `wifi down radio1; wifi up radio1`。改完记得重新生成邻居候选。

**验证**：

```sh
THRESH=-40 MIN_AGE=0 roam-steer --dry-run   # 故意放宽阈值，确认能识别客户端并带上候选
roam-steer --dry-run                        # 默认参数下应为空，说明当前没有弱信号客户端
logread | grep roam-steer                   # 正常应看到 "round n/3 (带候选)"，不应再有 del_client
```

#### 用 `roam-stats` 量化效果

改完别靠感觉判断，直接按天统计：

```sh
scp scripts/roam-stats.sh root@192.168.9.1:/usr/sbin/roam-stats   # 两台都装
ssh root@192.168.9.1 'chmod +x /usr/sbin/roam-stats
  echo "17 * * * * /usr/sbin/roam-stats >/dev/null 2>&1" >> /etc/crontabs/root
  /etc/init.d/cron restart'
```

输出（`roam-stats --show`）：

```
日期         不活跃掉线  去认证  本地踢人   总掉线  11v请求
2026-11-10           43        17        11       83       39   ← 改造前
2026-11-11           14         9         4       24       11
2026-11-12            2         1         0        3        6   ← 改造后
```

判读：

- **本地踢人**列应降到 0（v3 已不发 `del_client`，也不再有 `disassociation_imminent` 强断）；
- **总掉线**应明显下降；若 `不活跃掉线` 仍高，那是覆盖问题（客户端真的收不到），
  要动位置/加 AP，不是脚本能解决的；
- 实现要点：`logread` 是 128KB 环形缓冲（约 1~2 天），所以每次采集**只读一份快照**、
  按天统计后**逐项取最大值**写回 `daily.csv`（幂等，既不会重复累加也不会被滚动的缓冲区带偏）。

**注意**：建议式引导对**支持 11v 的客户端**（iPhone、多数安卓、Windows 10+）有效；
不支持的客户端会直接忽略——但**不会再因此掉线**，这是相对 v2 最重要的改进。
若某处长期两台都弱、且手机频繁 `disassociated due to inactivity`，那是覆盖问题，
只能靠调位置、加第三台 AP 或继续收窄带宽解决，不是漫游逻辑能救的。

---

## 6.5 双机重建实录（2026-12-04：刷新固件 + 网段迁移）

两台同时刷 bleachwrt mini 24.10.5（出厂配置），统一改网段 `192.168.9.x`。这次重建踩的坑：

### 坑 7：mesh plink ESTAB 但 L2 不通——mesh 接口没进 br-lan

新建 mesh 接口（`uci add wireless wifi-iface`）后**必须 set `network='lan'`**：
```sh
uci set wireless.<mesh接口>.network='lan'
uci commit wireless
brctl show br-lan | grep wlan0    # 验证 mesh 接口在桥成员里
```
缺该字段时 mesh 链路层正常（plink ESTAB），但流量不过桥——ping 100% 丢。
验收清单已加 Ⅷ 项（2026-12-04）。

### 坑 8：改 LAN IP 的脚本不能放在会断 SSH 的步骤后

`network restart` 会断 SSH；若脚本随后还有步骤，SSH 一断脚本被杀，网络栈**半启动**
（ARP 应答但端口全不应答）。正确做法：改 IP 放最后一步，或用 `nohup` 后台跑完整脚本。
本次卧室路由卡死后**物理断电重启**才恢复（配置已 commit，重启后干净启动）。

### 坑 9：Mac 上"代理没生效"——USB WiFi 网卡抢 default 路由

Mac 同时有 PCI 有线 + USB WiFi 网卡时，USB 网卡连移动热点的 default 路由
（metric 101）会抢走全部流量/DNS——表现为 google 打不开但手机（走家里 WiFi）正常。
排查：`ip route | grep default` 看流量实际走哪块网卡；关掉该连接/网卡即恢复。
**Mac 的稳定路径是有线（PCI→卧室→mesh→客厅→mihomo）**。

### 新固件免打浮点补丁

24.10.5 的 `mac80211.sh` 1065 行已原生 `print int($2)`（见坑 1 提示块），
刷新固件后 mesh 直接可用——旧机备份 `mac80211.sh.bak-freq` 留作回退。

---

## 7. 性能数据（2026-11-13 重构后实测）

| 指标 | 值 |
|---|---|
| 2.4G mesh 回程信号 | 客厅↔卧室 -85 dBm（隔墙，物理限制） |
| 2.4G mesh 回程吞吐 | **~105-113 Mbps**（稳定，2.4G 隔墙上限） |
| 5G 客户端链路（客厅近处 iPhone） | **895.68 Mbps**（2SS HE80） |
| 5G 客户端链路（卧室 iPhone SE2） | **-53 dBm / 1200.9 Mbps**（HE-MCS11 2SS / 28 重传） |
| 5G 近处手机实测（2026-12-04 HE80 恢复后） | **827.76 Mbps**（1000M 套餐线路 ~684Mbps，PHY 天花板确认） |
| 跨 mesh 延迟 | ping ~3-8 ms（2.4G 回程） |
| 漫游效果 | iPhone 从客厅走到卧室自动切到卧室 5G AP，信号 -81→-53dBm |

> 💡 **物理上限**：2.4G 隔墙回程被卡在 ~110Mbps，这是物理限制不是配置问题。
> 想卧室上 481Mbps 只能电力线或有线回程。5G 客户端链路本身已完美（1200Mbps），瓶颈只在回程。
> 💡 **摆位是 mesh 组网回报最高的投入**：回程 -45 dBm 时一切都顺；弱到 -70 dBm 时再好的配置也只会卡。

---

## 8. 常见坑速查

| 症状 | 大概率原因 | 快速验证 |
|---|---|---|
| 两台无法互学对方 / `station dump` 为空 | `frequency=5745.0` 解析失败（坑1） | `dmesg` / `logread | grep -iE "frequency|IFUP"` |
| mesh 接口一直 `NO-CARRIER` | 上面坑1，或两台主信道不一致 | 两边各 `iw dev wlan1 info` 对比 |
| 新增 mesh 报 `Cannot find device "wlan1"` | AP 抢了 `wlan1` 名（坑1延伸3） | `brctl show br-lan` 看端口映射 |
| uci 里看 11v 开了，但客户端不漫游 | 写的是 `ieee80211v` 而非 `bss_transition`（坑2） | `grep bss_transition /var/run/hostapd-phy0.conf` |
| mesh SSID 出现在手机 WiFi 列表里 | 802.11s 规范要求 beacon 里必带 mesh_id，**无法隐藏** | 属正常，不要去连 |
| 管理机改 IP 后 LuCI/SSH 某个端口拒绝 | 服务绑死在旧 IP（坑4） | `netstat -lnt | grep 旧IP` |
| 全网突然掉线、广播包暴涨 | 二层环路（坑5） | `brctl showmacs` 看 MAC 是否漂移 |
| 某手机每隔一两分钟掉一次线，重连回**同一台** AP | ① v2 及更早版本的 11v 用的是 `disassociation_imminent=true`（等于硬断）；② 没带候选 AP 列表，手机不知道去哪 | `logread \| grep roam-steer`：若出现 `disassociation_imminent` 强断或密集 `del_client`，升级到 v3（纯建议 + 带候选，见坑6） |

---

## 9. 进阶：代理 + 广告拦截（mihomo）

Mesh 打通之后，同一套网络里再叠加「出国 + 去广告」。完整实现、安装脚本与排坑见
**[proxy/README.md](proxy/README.md)**，这里只列要点：

```
LAN 客户端 → dnsmasq:53 → mihomo DNS:1053（fake-ip + fake-ip-filter 含 geosite:cn，DoH 上游）
                        ↘ TUN(mihomo0) → 规则分流
                                          ├─ RULE-SET,adblock → REJECT
                                          ├─ 内网 / GEOIP,CN → DIRECT（国内 IP 旁路 TUN，800M+ 满速）
                                          └─ 其余 → Proxy（地区组 / Auto / DIRECT）
```

| 能力 | 实现 |
|---|---|
| 透明代理 | mihomo（Clash.Meta）**纯 TUN 模式**，不需要 firewall4 / nft tproxy |
| 订阅管理 | 中文网页 `http://<路由器IP>/mihomo/`，也可从 LuCI **服务 → 代理管理** 进入；最多 10 个订阅 |
| 出口切换 | 默认锁定**单一地区**（同地区内换节点、出口国家不变，避免跨国跳变触发风控）；`Auto` 仅备选，另有 `DIRECT` 一键关停 |
| 广告拦截 | anti-AD 约 9.9 万条，`adblock-update` 每天 4:30 自动更新并热重载 |
| 备份 | `mihomo-backup` 每周一 4:00 自动备份（内容去重，配置未变不写 flash），保留 7 份；网页可**下载 / 恢复 / 删除** |
| 连接管理 | 实时活跃连接列表，可单条/全部关闭 |
| 分流验证 | 输入域名，分别经代理和直连测试，对比状态码与延迟 |
| 节点详情 | 延迟列表点节点名展开类型/服务器/端口/传输/加密 |
| 全局模式 | rule（规则分流）/ global（全局代理）一键切换 |
| 日志查看 | 最近 30 条 mihomo 日志，error/warning 着色 |
| 国内旁路 | `tun.route-exclude-address` 8766 条中国 IP 段（v4+v6）不走 TUN；**必须配合 `fake-ip-filter: geosite:cn`**（fake-ip 下不返真实 IP 就永远不命中）。国内 Speedtest 132→800M+ |

```sh
# 部署（内核需先放到 /usr/bin/mihomo）
sh proxy/install.sh --self-test --dry-run   # 先自测再预览
sh proxy/install.sh --self-test             # 自测 + 部署
```

⚠️ 五个关键点（详见 proxy/README.md 排坑）：

1. 本固件没有 `firewall4`，**Nikki / OpenClash 这类基于 fw4 的方案装不上**，TUN 模式才是正解；
2. `dnsmasq` 的 `server` 是 **list**，必须 `uci add_list` + `noresolv=1`；另需显式下发 DHCP option 6（`dhcp.lan.dhcp_option=6,192.168.9.1`）确保客户端拿到路由器 DNS；
3. **`mihomo0` 必须在防火墙 zone 里，代理开/关都不可删**——清理服务时 NEVER 动 `firewall.@zone[0].device` 里的 mihomo0，否则代理开启后 LAN→TUN 流量被 DROP、客户端全部断网；
4. **卧室已卸载代理**（2026-11-24），代理只在客厅（192.168.9.1）运行；2026-12-09 起卧室 AP 停用、只剩单台，`mihomo-switch` 的双机互斥探测默认关闭（`/etc/mihomo/peer-check` 标记开启），`on` 不再等 3 秒超时；
5. **只清 LuCI 应用**（`luci-app-*`），绝不卸载 `luci-base`/`luci-compat`/`luci-mod-admin-full`/`luci-theme-*` 核心包——卸载后 LuCI 404 无法恢复。

> 📊 **2026-12-25 代理平台性能实测**（详见 [docs/perf/2026-12-25-proxy-perf.md](docs/perf/2026-12-25-proxy-perf.md)）：
> `tun.mtu` 1500 → **1400**（PPPoE 下 MTU 1500 会让代理大流量归零、小请求正常，已写入 `gen-config.sh`；
> 新装、重新生成配置、`mihomo-backup restore` 恢复旧备份后都会强制为 1400）；
> 国内直连 412–476 Mbps（Wi‑Fi 天花板），代理单流 0.1–8.1 / 多流峰值 76.5 Mbps（CPU ~75 Mbps 封顶），
> 节点超时 50% 属订阅侧质量；IPv6 境外不通；`stack`/DNS/`GOMEMLIMIT` 调参无收益已回滚；复现见 `scripts/perf/`。

---

## 10. 仓库结构

```
360t7/
├── README.md                        ← 本篇（主线：单机优化；§0–§8 为双机 mesh 存档）
├── LICENSE                          ← MIT
├── SHA256SUMS                       ← 固件 + mihomo 内核校验值（版本一致性核对用）
├── firmware/
│   └── bleachwrt-mini-20261224-*.bin ← 当前固件（25.12.7 r8471，内核 6.18.69）
├── patches/                         ← mesh 存档相关（仅双机组网时需要）
│   ├── fix-mesh-frequency.sh        ← 根治 mesh "frequency=5745.0" bug（2.4G 同样需要）
│   └── apply-mesh-config.example.sh ← 两台的 uci 配置成稿（已脱敏）
├── docs/
│   └── perf/2026-12-25-proxy-perf.md ← 代理平台性能测试报告（2026-12-25）
├── scripts/                         ← mesh 存档相关脚本
│   ├── perf/                        ← 代理性能测试（2026-12-25）
│   │   ├── perf-monitor.sh          ← 路由器侧 CPU/内存/conntrack/Wi‑Fi 采样（只写 /tmp）
│   │   └── perf-run.sh              ← 客户端侧 baseline/proxy/tune/stability 复现
│   ├── verify-mesh.sh               ← 一键验收脚本
│   ├── roam-steer.sh                ← 弱信号客户端 11v「建议式」引导（带候选 AP，不断线）
│   ├── roam-steer.init              ← 上面脚本的 procd 服务
│   ├── roam-stats.sh                ← 按天统计掉线次数（cron 每小时，用于前后对比）
│   ├── mesh-5g-backhaul.sh          ← 2.4G→5G 回程改造前后的诊断取证（只读，见 §1.1）
│   └── patch-turboacc-dns.sh        ← Turbo ACC DNS 守卫补丁
└── proxy/                           ← 主线：代理 + 去广告 + 运维脚本
    ├── README.md                    ← 完整说明与排坑
    ├── install.sh                   ← 一键部署（--dry-run / --self-test，幂等）
    ├── gen-config.sh                ← 由订阅生成 config.yaml（含地区分组 + TUN 旁路）
    ├── regions.conf                 ← 地区分组定义
    ├── mihomo.init                  ← procd 自启（DNS 就绪后再切）
    ├── dns-chain.sh                 ← DNS 链切换唯一实现（init/switch 共用）
    ├── mirror.sh                    ← GitHub 下载镜像策略（jsDelivr/gh-proxy 共用）
    ├── dns-chain-selftest.sh        ← dns-chain.sh 单元自测（本地执行）
    ├── bin/
    │   └── mihomo-linux-arm64-v1.19.35.gz ← 当前内核二进制（与设备 /usr/bin/mihomo 一致）
    ├── adblock-update.sh            ← 广告规则自动更新
    ├── chinaip-update.sh            ← 国内 IP 旁路表自动更新（cron 周一 05:00）
    ├── mihomo-backup.sh             ← 备份/恢复/轮转
    ├── mihomo-switch.sh             ← 代理总开关（启停 + DNS 联动）
    ├── pre-upgrade-backup.sh        ← 升级前备份
    ├── upgrade-check.sh             ← 升级后自检（含自动修复 DNS 链 / mihomo0 zone）
    ├── wan-watchdog.sh              ← WAN 断线看门狗（cron 每分钟）
    ├── apply-ui-patch.sh            ← （可选/旧版）面板 JS 补丁；新版用 connect.html
    ├── panel-connect.html           ← 面板免登录页源文件
    ├── panel-version-tag.html       ← 面板版本标签注入片段
    ├── www/
    │   ├── mihomo/index.html         ← 中文管理页（订阅/出口/连接/日志/备份/地区/全局模式）
    │   └── cgi-bin/mihomo-sub        ← CGI 后端（20+ 端点）
    └── luci/                        ← 挂到 LuCI「服务 → 代理管理」
        ├── controller/mihomo_ui.lua
        └── view/mihomo_ui.htm
```

---

## 11. 一键验收脚本

```sh
scp scripts/verify-mesh.sh root@192.168.9.1:/tmp/
ssh root@192.168.9.1 'sh /tmp/verify-mesh.sh'          # 在路由器上跑，输出 ✅/⚠️ 清单
```

（双机存档方案下也可在本机对远端执行：`sh scripts/verify-mesh.sh 192.168.9.2`，需免密或 `sshpass`。）

---

## 12. 安全与脱敏

- 本文 SSID 用 `greenzx_*` / `greenzx-mesh`（已脱敏，部署时替换为自己的）；
- 所有密码统一用 `<你的WiFi密码>` / `<你的mesh密码>`；
- MAC 全部截断；
- `proxy/` 目录不含任何真实订阅链接、密钥或 token（`secret` 由 `install.sh` 现场随机生成）；
- 实际部署时**不要**把密码写进任何会被 push 到 Git 的文件。

## 13. License

MIT

---

## 📖 完整图文教程

这个仓库放的是技术实现本身。想看**图文并茂的完整折腾记录**（踩坑过程、对比测试、效果截图），请关注公众号 **绿启未来工坊**——每个项目的完整记录都在那里。

- 🌐 网站：[www.greenzx.com](https://www.greenzx.com) —— 微型技术服务：小团队系统故障排查 / 轻量化网站搭建 / AI 提效落地
- 💻 全部项目：[github.com/zseagate](https://github.com/zseagate)
- ✉️ 联系：zseagate@qq.com

> 一个人做的硬核交付：代码开源、过程留痕、踩坑记录全公开。
