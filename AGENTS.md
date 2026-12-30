# 360T7 路由器维护工作区

这个目录是 GitHub 仓库 `zseagate/360t7`（2026-12-20 由 `360t7-mesh` 改名）的 clone，没有源码、构建或测试：
`README.md` / `proxy/` / `scripts/` / `patches/` 是公开的文档与脚本，设备上运行的脚本以仓库为准（改完 `git commit && git push`）。
它同时是维护一台 360T7 路由器（OpenWrt）的本地工作区；所有设备操作通过 SSH 完成。

## 设备信息

**两台 360T7**（同一型号，SSH 均 `root` / 密码存本机 `~/.config/360t7/router.pw`（600），不入 git，Dropbear 密码认证）：

| 角色 | 地址 | 固件 | 主机名 |
|---|---|---|---|
| 客厅（主路由，PPPoE + mihomo 代理） | `192.168.9.1` | `bleachwrt mini 24.10.5`（内核 6.18.65） | `360t7` |
| 卧室（哑 AP） | `192.168.9.2` | `bleachwrt mini 24.10.5`（同版本，用户手动刷） | — |

- LAN 侧客户端通常在 `192.168.9.0/24`；本机（Mac mini）平时 `192.168.9.191`。
- 两台均用 5G `802.11s` mesh（`greenzx-mesh`，ch149/HE80）做**无线回程**，2.4G（ch1/HE20）**两台都只给客户端**（详见「无线回程：5G mesh + 双频 AP」）。
- **注意**：本机 Mac 的 `enp1s0f0`（有线）直接接**卧室 lan3**，可静态 IP `192.168.9.250` 直达卧室；`wlp2s0`（WiFi）可连客厅/卧室 5G。两台经 mesh 桥接后从任一 AP 都能管理另一台。
- 管理本机时若 Mac WiFi 被其他网（如 `TopSpeed-5G-4451`）抢走，优先走 `enp1s0f0`→卧室→mesh→客厅 这条有线路径。

## 远程操作（重要）

本机没有 `sshpass`、`expect`、`python3-paramiko`，也没有免密 `sudo`。直接用 `ssh` 会卡在密码输入。
用 `SSH_ASKPASS` + `setsid`。**密码与助手脚本已持久化**（`/tmp` 是 tmpfs，重启会丢）：

| 文件 | 说明 |
|---|---|
| `~/.config/360t7/router.pw` | root 密码，mode 600，不入 git |
| `~/.config/360t7/rssh` | 助手脚本，mode 700，自动 mktemp 出 askpass 用完即删 |

```sh
~/.config/360t7/rssh 'uname -a'          # 免交互，直接登录
~/.config/360t7/rssh scp <src> <dst>
```

换机/首次重建：

```sh
mkdir -p ~/.config/360t7 && printf '%s' '<路由器密码>' > ~/.config/360t7/router.pw
chmod 700 ~/.config/360t7 && chmod 600 ~/.config/360t7/router.pw
cat > ~/.config/360t7/rssh <<'EOF'
#!/bin/sh
PW=$HOME/.config/360t7/router.pw
[ -r "$PW" ] || { echo "缺少 $PW" >&2; exit 1; }
ASK=$(mktemp /tmp/.askpass.XXXXXX) || exit 1
printf '#!/bin/sh\ncat %s\n' "$PW" > "$ASK"; chmod 700 "$ASK"
trap 'rm -f "$ASK"' EXIT INT TERM
SSH_ASKPASS=$ASK SSH_ASKPASS_REQUIRE=force \
  setsid -w ssh -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null \
  -o LogLevel=error -o PreferredAuthentications=password -o PubkeyAuthentication=no \
  root@192.168.9.1 "$@"
EOF
chmod 700 ~/.config/360t7/rssh
```

`setsid -w` 必须保留，否则 askpass 无法接管密码交互。
不想落盘时也可临时弹窗取：`PASS=$(DISPLAY=:0.0 zenity --password --title='360T7 root 密码')`。

## 故障排查经验

- 浏览器管理打不开但 SSH 正常时，先确认 80/443 是否监听：
  `nc -zvw3 192.168.9.1 80`、`curl -sv http://192.168.9.1/`
- **2026-11-20 排查结论**：LuCI **未登录**访问 `/cgi-bin/luci` 返回 **403 + `x-luci-login-required: yes`**
  是**正常行为**（要求登录），不是故障——登录页 HTML 完整、`root/<密码>` 模拟登录 302、登录后
  `/admin/` 200。若 LuCI 本身全通，问题在**浏览器/客户端**：优先**无痕窗口**（缓存旧 403/会话）、
  用 `http://` 非 https（自签证书会拦）、确认连对 WiFi（192.168.9.x）、浏览器别设代理。
  另注意 **ttyd 绑定 `192.168.9.1:7681`（-i br-lan），不监听 127.0.0.1**，`curl 127.0.0.1:7681`
  是 000 正常，别误判 ttyd 挂了。
- 备用入口：ttyd 在 **7681** 端口（LuCI 的“终端”），HTTP 挂掉时它通常仍可用。
- 关键日志：
  ```sh
  logread | tail -40
  /etc/init.d/uhttpd status
  ps w | grep uhttpd
  ```
- **已踩过的坑（2026-10 更新包）**：`uhttpd` 启动即崩溃并循环重启，日志为
  `Failed to initialize ustream-ssl`。根因不是网络/LuCI 配置，而是旧固件残留的
  `/etc/config/openssl` 把 `devcrypto` 引擎标成 `builtin=1` 并启用，而新固件的
  `/usr/lib/engines-3/` 为空（无 `devcrypto.so`）；`/etc/ssl/openssl.cnf` 又设置了
  `config_diagnostics=1`，配置加载失败导致 `libustream-ssl` 初始化失败。
  修复：
  ```sh
  uci set openssl.devcrypto.builtin='0'   # 只设 enabled=0 无效，builtin=1 仍会被启用
  uci set openssl.devcrypto.enabled='0'
  uci commit openssl
  /etc/init.d/openssl restart             # 重新生成 /var/etc/ssl/engines.cnf
  /etc/init.d/uhttpd restart
  ```
  验证：`/var/etc/ssl/engines.cnf` 仅剩注释头；`openssl version` 无报错；80/443 均在监听。
- 上述修复已脚本化：`./fix-uhttpd-openssl.sh -H 192.168.9.1 -n` 先诊断，去掉 `-n` 执行修复
  （密码用 `ROUTER_PASS` 环境变量传入）。脚本自动备份配置，失败会回滚。
- `/etc/init.d/openssl` 的 `START=13` 早于 `uhttpd`（`S50`），`uci commit` 后重启不会复发。
- 排查 TLS 时 `/etc/uhttpd.crt` 本身有效（当前证书覆盖 2026-08 至 2028-08），不要误判为证书过期。

## 性能优化基线（2026-10-26）

- 已停用并 `disable`：`appfilter`（oafd）、`radius`。除非明确需要，不要重新启用。
- **2026-11-17 已卸载**（不再"停用"，直接卸掉，清配置/LuCI/防火墙残留）：
  - `haproxy`（监听无用的 `:60000`，两台上都在跑）、`mwan3`+`luci-app-mwan3`+`luci-app-syncdial`（单 WAN 空跑，卧室 mwan3track/rtmon 在跑）、`zerotier`+`luci-app-zerotier`（无实例）；
  - **PassWall 代理残留**：`sing-box`、`shadowsocks-rust-sslocal`、`geoview`、`chinadns-ng`、`dns2socks`、`ipt2socks`、`microsocks`、`shadowsocksr-libev-ssr-local/redir`、`simple-obfs-client`；卧室另卸 `smartdns`。
  - ⚠️ 这批包**在 `/rom`（固件只读 squashfs）**，卸载**不释放 overlay**（只减内存/端口/残留），overlay 空间主要靠 mihomo 备份排除 geoip 保障；
  - ⚠️ `pdnsd-alt` **被 `luci-app-turboacc` 依赖，不能卸**（Turbo ACC 需要）；`luci-theme-bootstrap` **被 `luci-light`/`luci` 依赖，不能卸**（会破坏 LuCI）。
  - 卸载后 mesh 曾有瞬时丢包（2.4G -85dBm 边界抖动 + 路由表重建瞬间），数分钟稳定为 3~8ms 无丢包，非卸载造成。
  - **D 组小项（2026-11-17）**：`usb-modeswitch`、`usbutils`（两台）、卧室英文语言包 `luci-i18n-base/firewall/upnp-en` 一并卸掉（无依赖）。
- Turbo ACC 的 init 脚本实际读取 `sw_flow` / `bbr_cca` / `fullcone_nat`，而 LuCI 配置里写的是 `fastpath` / `tcpcca` / `fullcone`，只改后者不生效。当前 BBR 通过 `turboacc.config.bbr_cca=1` 启用；`flow_offloading` 保持 `0`，避免以后与 PassWall 冲突。
- 2.4G `radio0`：channel 1 / `HE20`；5G `radio1`：channel 149 / **`HE80`**（2026-12-04 由 HE40 恢复，见「5G 信道迁移 ch36→ch149」节末尾）；两台均 commit 持久化。
- 只重启 2.4G 用 `wifi reload radio0`（不会断 5G）；`wifi reload` 会重启全部无线，可能导致 SSH 断线。
- 内存收益主要来自减少进程/端口；`free` 可用内存实际只增加约 5MB（haproxy 的 RSS 多为共享页），不要按 RSS 累加估算。

## 客户端识别与设备基线（2026-10-27）

- 识别客户端优先用本机 `avahi-browse -art`（mDNS）看主机名/型号，**不要只看 MAC OUI**：
  - `78:be:81:29:b5:72`（192.168.9.125）是 **FN-LINK 模组的 Android 电视盒子**，mDNS 名
    `Android.local`，同时广播 `_leboremote._tcp`/HappyCast 和伪造的 `model=AppleTV2,1`，
    **不是 Apple 设备**，容易被误判。
- Apple 侧的私有 MAC（iOS “私有 Wi-Fi 地址”）是**每个 SSID 不同**的，换到 2.4G 会变成
  另一个 MAC 和另一个 IP，不能靠 MAC 追踪；靠 mDNS 名（如 `iPhone-SE-2.local`）确认。
- 已确认的 Apple 设备：`a8:8e:24:a5:8b:3b`=192.168.9.191 Mac mini（本机）、
  `8a:d9:e8:4a:e7:1e`=192.168.9.172 iPhone SE 2（5G 边缘，-77~-83dBm，重传约 13%，
  空闲踢线频繁）；`a2:bc:6d:26:ea:13`(.102)、`74:e1:b6:16:02:14`(.175) 为离线 Apple 设备。
- **iPhone SE2 私有 MAC 会轮替**（iOS 私有 WiFi 地址，约 4 周/重置网络变一次）：2026-11 确认
  `46:0a:72:64:85:8c` → 2026-11-17 轮替为 **`5e:e5:c4:94:1c:b7`=192.168.9.160**（连卧室 5G，
  -58dBm、tx 1200.9Mbps HE-MCS11 2SS、重传 20，链路健康）。别再用旧 MAC 找它。
- 本机无线网卡是 **BCM4331**（`14e4:4331`，AirPort Extreme，仅 802.11n 3x3，最高 450Mbps
  @40MHz，Proprietary `wl` 驱动 6.30.223.271）。AP 是 2x2，所以 **HT40 / 270~300Mbps 已是上限**，
  不存在“没跑满 80MHz”的问题；本机 `power_save: on` 会增加延迟，NetworkManager 里还有
  两个重复的 `Auto greenzx_5G` 配置（UUID `2d609227…` / `a642f248…`）。
- 5G 重启后 `iw` 可能显示 primary 为 **153** 而不是 149，但仍属 149-161 同一 80MHz 块，
  是 hostapd `HT_SCAN` 自动换 primary 的正常行为，不必改配置。

## 5G 信道迁移 ch36→ch149（2026-12-03，当前生效）

**背景**：孩子笔记本（拯救者）+ 手机反映游戏丢包/微信图片加载慢。实测两台 5G AP 上多客户端
tx failed 5.7~24%（Mac 贴 AP 都有 9.7%），长间隔 ping 空闲→突发尖峰 4ms→200ms。
扫描发现 **ch36-48 整个 80MHz 块被邻居网络污染**（ch36 上 4 个 BSSID -71~-79dBm，
像一对邻居双频路由；ch40 一个 TP-LINK、ch48 一个），而 149-161 干净。11 月中旬挪去
ch36 时还干净，后被邻居占满——"以前好好的突然丢包"根因。

**已执行（两台 commit 持久化）**：
- 两台 `radio1`：`channel=149 htmode=HE40`（11-11 前的稳定配置，40MHz 更抗干扰）；
- `/etc/roam-steer.neighbors` 两台交叉更新为新 ch149/HE40 NR（`...7e95...` 格式，
  与 11-11 记录一致）；roam-steer 30s 循环自动读新表，无需重启；
- 验证：两台 BSSID 均在 5745MHz；Mac ping 卧室 0.37ms / 客厅(mesh) 2.9ms 0% 丢；
  电视盒子重连 -50dBm / 573.5Mbps HE-MCS11。
- 客厅路由已从电视柜垫高（遮挡减小），进一步改善孩子链路。
- ⚠️ 邻居 ch36 污染仍在，只是我们不再重叠；若邻居换信道/搬家后 5G 变差，重扫确认。
- ⚠️ 孩子笔记本当时已关机，未复测；下次开机看 `iw dev wlan1 station dump` 的
  tx failed 增量（应 <5%）。

**2026-12-04 更新：HE40 → HE80 恢复（当前生效）**

- 背景：用户是 1000M 套餐（线路多流实测 ~684Mbps），手机近处贴 AP 测速仅 477——
  对照 11-11 前 HE80 时代 ~800，确认是 HE40 的 PHY 573.5 天花板所致，非线路问题。
- 已执行（两台 commit）：`uci set wireless.radio1.htmode=HE80` + `wifi reload radio1`；
  ch149 80MHz 块干净（当初降 HE40 是防 ch36 污染），恢复风险可控。
- `/etc/roam-steer.neighbors` 两台交叉更新为 HE80 NR（`...00008095...` 格式，
  取各自 `ubus call hostapd.wlan1 rrm_nr_get_own` 第三字段）。
- 验证：两台 `iw dev wlan1 info` 均 5745MHz/80MHz；客户端协商 780/720.6Mbps 80MHz 2SS；
  mesh 互 ping 2~6ms 正常。手机近处实测 **827.76Mbps**（11-11 前 HE80 基线 ~800，恢复确认）。

---

## 无线回程：5G mesh + 双频 AP（2026-12-05 改回 5G，当前生效）

**背景**：2026-11-13 曾把回程从 5G 挪到 2.4G（旧固件 5G mesh+AP 共用电台把 iPhone 压到 1SS/~260Mbps）。2026-12-04 双机刷新固件（bleachwrt mini 24.10.5 / 内核 6.18.65）后，新固件 mac80211 处理 5G 同电台 mesh+AP 不再压单流，iPhone 在 5G AP 仍 1200.9Mbps 双流——于是**回程从 2.4G 改回 5G**，回程吞吐从 ~110Mbps 提升到 1200.9Mbps。

### 拓扑（当前生效）

```
客厅 192.168.9.1                     卧室 192.168.9.2
├─ radio0(2.4G ch1/HE20):            ├─ radio0(2.4G ch1/HE20):
│   └─ wlan0-1 = AP greenzx_2.4G      │   └─ wlan0-1 = AP greenzx_2.4G
├─ radio1(5G ch149/HE80/29dBm):       ├─ radio1(5G ch149/HE80/29dBm):
│   ├─ wlan1   = mesh point            │   ├─ wlan1   = mesh point
│   └─ wlan1-1 = AP greenzx_5G         │   └─ wlan1-1 = AP greenzx_5G
└─ br-lan 192.168.9.1, dnsmasq 开     └─ br-lan 192.168.9.2, dnsmasq 关
        ▲  ←── 5G 802.11s mesh（greenzx-mesh, ch149/HE80）──→  ▲
```

- **回程走 5G 802.11s mesh**（`mesh_id=greenzx-mesh`，ch149/HE80，`encryption=none`，`mesh_fwding=1`，`noscan=1`）；
- radio0(2.4G) 两台都纯 AP（无 mesh）；radio1(5G) 上 mesh(wlan1) + AP(wlan1-1) 共存；
- 5G 两台同信道（ch149/HE80）→ 客户端在客厅/卧室间**自动漫游**（同 SSID、同信道、经 mesh 桥接）；
- 11v（`bss_transition=1`）+ roam-steer v3 兜底引导弱信号客户端。

### 实测效果（iPhone SE2 `46:0a:72:64:85:8c`）

| 指标 | 改前（单 AP，连客厅） | 改后（连卧室 5G AP） |
|---|---|---|
| 卧室信号 | -81dBm | **-53dBm** |
| 协商 | MCS2-3（tx216/rx144） | **1200.9Mbps（HE-MCS11 2SS）** |
| 重传 | **8967** | **28** |
| 卧室互联网 | ~50-100 不稳定 | **~481+ 稳定**（5G mesh 回程 1200.9Mbps，不再卡 110） |
| 客厅近处 | 895Mbps | **895Mbps（5G 未动）** |

### 实施要点（都已在两台 commit 持久化）

- **mac80211.sh frequency 浮点补丁**：`/lib/netifd/wireless/mac80211.sh` 第 1065 行 `print $2` → `print int($2)`（5G 的 `5745.0` 浮点坑，**sysupgrade 会抹掉，升级后重打**；备份 `mac80211.sh.bak-freq`）。**2026-12 固件 24.10.5 已原生修复**，新机免打补丁；旧固件机仍需补。
- mesh 接口名不写死：`iw dev <if> info` 判 `type: mesh point`（本固件建出 `wlan1`=mesh、`wlan1-1`=AP，5G 同电台）。
- **邻居 NR 必须重新生成**（改带宽/信道后）：5G 现在是 ch149/HE80，`/etc/roam-steer.neighbors` 内容要取**对端** 5G AP 的 `ubus call hostapd.wlan1 rrm_nr_get_own` 第三个字段（ch149/HE80 对应 `...00008095...`）。
- 11v 正确键是 `bss_transition`（不是 `ieee80211v`）；`default_radio1.bss_transition=1`。
- 客厅已部署 `/usr/sbin/roam-steer`（仓库 `scripts/roam-steer.sh`）+ `/etc/init.d/roam-steer`（enable，30s 循环）+ `/etc/roam-steer.neighbors`；卧室沿用旧部署（邻居已更新）。
- `roam-steer`、`roam-steer.neighbors`、`roam-stats`、`/usr/sbin/roam-steer` 已入 `/etc/sysupgrade.conf`。

### 已知物理上限（必须知道）

- **5G mesh 回程信号 -45dBm、1200.9Mbps 双流**（metric 7）——回程不再是瓶颈，卧室互联网可跑满线路 ~481Mbps（代理开）/ ~684Mbps（代理关多流）。
- 旧 2.4G mesh 回程上限 ~105-113Mbps（-85dBm）已解除；2.4G 现在纯给客户端，上限 ~50Mbps（HE20 单流）。
- iPhone 的 WiFi 链路本身已完美（1200Mbps、-53dBm、28 重传），回程也健康，瓶颈只剩机场出口（境外）。

---

## Mesh + 漫游（2026-10-27 已配置完成）**【已废弃：2026-12-05 改为 5G mesh 回程，见上节】**

> ⚠️ 本节描述的是旧方案（5G 802.11s mesh ch149 + 双 AP 漫游）。该方案先被 2026-11-13 的「2.4G mesh」取代，后又被 2026-12-05 的「5G mesh」改回——新固件不再压单流，5G mesh 回程吞吐远超 2.4G。以下内容仅存档，**不要再照此配置**。

拓扑：客厅 360T7 = `192.168.9.1`（主路由，PPPoE），卧室 360T7 = `192.168.9.2`（哑 AP）。
两台通过 **802.11s mesh 回程**（`mesh_id=greenzx-mesh`，绑 5G ch149/HE40）打通同一二层。

| 项 | 客厅 | 卧室 |
|---|---|---|
| 2.4G | ch6 / HE20 | ch1 / HE20 |
| 5G | ch149 / HE40 `noscan=1` txpwr **23** | ch149 / HE40 `noscan=1` txpwr 23 |
| SSID | `greenzx_5G` / `greenzx_2.4G` | **完全相同**，`psk-mixed`，同密码 |
| mesh | `wlan1`（mesh point，入 br-lan） | 同 |
| LAN | 192.168.9.1，dnsmasq **开** | 192.168.9.2，dnsmasq/odhcpd **关**，`dhcp.lan.ignore=1` |
| 漫游 | 11r `md=4f57` `ft_over_ds=1` `ft_psk_generate_local=1` + 11k + **11v** | 同（**必须一致**） |

实测：mesh `plink ESTAB`、40MHz 下 573.5 Mbps HE-MCS11（80MHz 时 1200.9 Mbps）、-38~-53dBm、卧室 ping 客厅 ~1.0ms。

### 两个必须知道的坑

1. **mesh 起不来的真正原因是 `frequency=5745.0`（浮点）**
   `netifd` 的 `get_freq()` 用 `awk '{print $2}'` 解析 `iw phy info`，新版 iw（6.17）输出
   `5745.0 MHz`，于是生成 `frequency=5745.0`；wpa_supplicant 只认整数 →
   `invalid number "5745.0"` → `failed to parse network block` → `WPA_SUPPLICANT_FAILED`，
   表现为接口 `IFUP_ERROR` / `Cannot find device "wlan1"` / mesh 永远 `NO-CARRIER`。
   **修复（两台均已打补丁，持久于 overlay）**：
   `/lib/netifd/wireless/mac80211.sh` 第 1065 行 `print $2` → `print int($2)`
   （备份在同目录 `mac80211.sh.bak-freq`）。**sysupgrade 会抹掉此补丁**，升级后需重打。
   注意：脚本在 mesh 模式下**强制走 SAE**（`hostapd.sh` 1346/1380 行），`encryption` 里写
   `sae` 还是 `psk2` 都一样，改这个不能解决问题——别再被误导。
   另外新增 mesh 接口后单次 `wifi reload` 可能不重建，需 `wifi down <radio>; wifi up <radio>`。

2. **`option ieee80211v '1'` 是无效键**：`hostapd.sh` 根本不读它，只读 `bss_transition`。
   结果是 LuCI/uci 里显示 11v 已开、实际 hostapd 配置里没有 `bss_transition=1`。
   **正确写法**：`uci set wireless.default_radioX.bss_transition='1'`（可加 `wnm_sleep_mode='1'`）。
   验证方法：`grep -E "bss_transition|rrm_neighbor|mobility_domain|ft_" /var/run/hostapd-phy0.conf`。

### 边界"已连接但无法访问互联网"（2026-11-01 已修）

现象：客厅与卧室中间位置手机显示连上 5G 但打不开网页。两个叠加原因：

1. **5G 发射功率不对称**（客厅 29 / 卧室 23 dBm）——边界处客户端被客厅那台"吸住"，
   实际已 -80dBm、重传爆表。已对齐为 **两台都 23 dBm**（`uci set wireless.radio1.txpower=23`
   + `iw phy phy1 set txpower fixed 2300` 立即生效）。2.4G 两台都是 27 dBm，本来就对齐。
2. **没有任何 steering**——11r/k/v 只是能力，AP 不会主动赶人；且本固件 hostapd 的
   `ubus rrm_nr_set` 对字符串格式返回 `Invalid argument`（11k 邻居表注入不了）。

修法：部署 `/usr/sbin/roam-steer` + `/etc/init.d/roam-steer`（两台都装，已 enable）。
每 30s 扫描：RSSI < -72dBm 且连接 > 90s → `ubus call hostapd.<if> bss_transition_request`
（11v 引导）；冷却期内引导 2 次仍不换 → `ubus call hostapd.<if> del_client`（强制重选 AP）。
**不需要 hostapd_cli**（该固件没装）。

验证方式：`roam-steer --dry-run`（默认阈值下应为空；`THRESH=-40 MIN_AGE=0` 可强制命中自测）。

### 环路风险（重要）
两台的 `br-lan` **都没开 STP**，且 mesh 和网线都桥在 `br-lan` 上。
已核实当前拓扑**没有环路**（FDB 中无一个 MAC 被学在多个端口）：两台之间**只有 mesh、无网线直连**。
⚠️ 以后若再用网线把两台的 LAN 口接起来，会形成二层环路导致全网瘫痪；接之前必须先开 STP 或断开 mesh。
（本机有线 `enp1s0f0` 接的是**卧室 lan3**，客厅 lan2 另接了一台设备 `6c:bf:b5:00:64:49`。）

### 卧室改 LAN IP 的副作用

LAN 从 `192.168.1.1` 改到 `192.168.9.2` 后，**按旧地址 bind 的服务不会自动换**，需重启：
- `ttyd`（原监听 192.168.1.1:7681 → 已 restart，现监听 192.168.9.2:7681）
- 检查命令：`netstat -lnt | grep "192.168.1.1"`

管理机侧：有线 profile `有线连接 1` 已改 **DHCP**（原静态 192.168.1.178 会失效），
拿到 `192.168.9.178`；无线 profile `living24g-2471`（锁客厅 BSSID）/ `bedroom5g`（静态 192.168.1.200）备用。

## 手机断联排查 + roam-steer v3 + 5G 降 HE40（2026-11-11）

### 症状与实测数据

用户反馈"手机仍会断联"。客厅 `logread` 统计：11-10 全天 **112 次** `AP-STA-DISCONNECTED`
（wlan1-1 104 次），11-11 至晚间 20 次。原因分类：
`disassociated due to inactivity` 75 / `deauthenticated due to inactivity` 37 /
`deauthenticated due to local deauth request` 21（后者=roam-steer 发的帧）。

### 三个根因

1. **v2 的"引导"其实是硬断**：`bss_transition_request` 用了
   `disassociation_imminent=true, disassociation_timer=10`（10ms 后强制断），
   且**没带候选 AP 列表**。日志铁证：
   ```
   19:13:35 roam-steer: bss_tm_req 46:0a:...@wlan1-1
   19:13:36 hostapd:   AP-STA-DISCONNECTED 46:0a:...
   19:13:36 hostapd:   associated (aid 2) 46:0a:...   ← 1 秒后回同一个 AP
   ```
   手机断完原地重连，除了掉线一次什么也没换来；一天出现十几次。
2. **那处是双弱区**：同一时刻客厅 -75~-81dBm、卧室 -76~-78dBm，**两台都弱**，
   往哪边赶都一样。这类位置只能改覆盖，不是漫游逻辑能救的。
3. **卧室跑的还是 v1**（3106B，2026-11-01 版），没有 mesh 离线保护与指数退避；
   且 11-10 23:50 前后卧室重启过一次（uptime 21h），客厅当时检测到 `mesh 回程无对端`。

### 修法（已上线）

- **roam-steer v3**（两台同一份，`/usr/sbin/roam-steer`）：
  - 只发**纯建议**：`disassociation_imminent=false`、`disassociation_timer=0`、`abridged=true`；
  - **带候选列表** `neighbors`；**彻底移除 `del_client`**（不再强踢）；
  - 退避 `BASE_CD=900s` 翻倍、满 `MAX_ROUNDS=3` 次静音 `MUTE=3600s`；
  - **接口名不写死**：用 `iw dev <if> info` 的 `type`/频段识别 AP 与 mesh；
  - 安全阀保留：5G 仅在 mesh 有对端时引导，2.4G 仅在 5G AP 存在时引导。
- **邻居候选**：本固件 `rrm_nr_set` 任何格式都 `Invalid argument`，但
  `bss_transition_request` 的 `neighbors` 直接接受 `rrm_nr_get_own` 输出的 hex。
  文件 `/etc/roam-steer.neighbors`（已加入 `sysupgrade.conf`），每行 `5g <hex>` / `2g <hex>`，
  内容是**对端 AP** 的 NR：
  ```sh
  # 在对端路由器上取，写到本机
  ubus call hostapd.wlan1-1 rrm_nr_get_own   # 取 value 第 3 个字段
  ubus call hostapd.wlan0   rrm_nr_get_own
  ```
  ⚠️ **改带宽/信道后必须重新生成**：hex 里含 op class+信道+带宽，
  HE80→HE40 后从 `...00008095...` 变成 `...00007e95...`。
- **5G HE80 → HE40**（两台 `uci set wireless.radio1.htmode=HE40` + `wifi reload radio1`）：
  40MHz 让每子载波 +~3dB，边缘重传下降；代价 mesh 回程 1200.9 → 573.5 Mbps、峰值腰斩。

### 新踩的坑

1. **`wifi reload radio1` 后 mesh 接口会改名**：radio1 上有 AP + mesh 两个 vif，
   原来 mesh=`wlan1`、AP=`wlan1-1`，重载后变成 AP=`wlan1-1`、**mesh=`wlan1-2`**，
   且**不一定自动重建**（必要时 `wifi down radio1; wifi up radio1`）。
   任何脚本都别写死 `wlan1`，用 `iw dev <if> info` 判 `type: mesh point`。
2. **`ubus rrm_nr_set` 依然不可用**，别再试数组/字符串格式；直接把 hex 塞进 11v 的 `neighbors`。
3. 换 htmode 时若担心失联（客厅只能经 mesh 访问），可先布一个看门狗：
   `nohup sh -c "sleep 300; [ -f /tmp/he40-ok ] || { uci set wireless.radio1.htmode=HE80; uci commit wireless; wifi reload radio1; }" &`
   改成功后 `touch /tmp/he40-ok` 取消。
4. `/etc/sysupgrade.conf` 之前**并没有** roam-steer 的三条（AGENTS 旧记录有误），已补：
   `/usr/sbin/roam-steer`、`/etc/init.d/roam-steer`、`/etc/roam-steer.neighbors`。

### 掉线统计 `roam-stats`（2026-11-11 已上线）

`/usr/sbin/roam-stats`，两台都装，cron 每小时第 17 分：

```sh
roam-stats            # 采集一次
roam-stats --show     # 看统计表
roam-stats --purge 14 # 只留最近 N 天
```

- 数据在 `/etc/roam-stats/`（已加入 `sysupgrade.conf`）：`daily.csv` 按天、`hourly.log` 每次快照；
- 列：`日期,不活跃掉线,不活跃去认证,本地去认证(踢人),总掉线,11v请求`；
- **实现要点（踩过）**：`logread` 是 128KB 环形缓冲，**多次调用 `logread` 之间缓冲区会变**，
  早期版本用「5 次 grep -c 取差分」会算出翻倍/负值。现在改为**单次 `logread > tmp` 快照**、
  按天统计后与已有记录**逐项取最大值**写回（幂等）。
- 环形缓冲只覆盖约 1~2 天，所以 11-10 的数据在采集时已经不全（86 条 vs 当时实测 112 条），
  属正常现象；11-12 起是纯净的改造后数据。
- 基线（改造完成时 11-11 21:00 前后）：

  | 日期 | 不活跃掉线 | 去认证 | 本地踢人 | 总掉线 | 11v请求 |
  |---|---|---|---|---|---|
  | 客厅 11-10 | 43 | 17 | 11 | 83 | 39 |
  | 客厅 11-11 | 14 | 9 | 4 | 24 | 11 |
  | 卧室 11-11 | 12 | 8 | 2 | 22 | 12 |

### 待观察

- v3 是否真的让"人为断联"归零（预期：不再出现 `local deauth request` 由 steer 触发）；
- 边界处若仍频繁 `disassociated due to inactivity`，说明是覆盖问题，考虑挪 AP / 加第三台 / 继续收窄带宽；
- `THRESH=-78` 目前较保守（例如某客户端挂在卧室 -70dBm 而客厅 -47dBm 时不会劝它走），
  需要更主动可调 `THRESH=-72`（纯建议式，调激进了也不会掉线）。

## 代理提速：TUN 旁路国内流量（2026-11-12）

### 现象
用户反馈"网速慢"：代理开时国内 Speedtest 只有 ~136Mbps，关掉代理立刻 476~481Mbps。

### 根因（实测确认）
mihomo **TUN 模式**把**所有**流量（含 GEOIP,CN→DIRECT 的国内直连）都灌进 `mihomo0`
虚拟网卡，每包走一遍用户态再回灌 WAN。这不是 CPU 瓶颈（负载 10%）、也不是 tun 数据栈
（`stack: mixed→system` 无效），纯粹是 TUN 数据路径开销，**把国内速度锁在 ~136Mbps**。

### 修法（已上线，commit c281887）
`tun.route-exclude-address`：**7456 条中国 IP 段不送进 TUN，直接走 WAN**。
- 列表 `/etc/mihomo/china_ip_list.txt`（17mon，已在 sysupgrade.conf），由 `gen-config.sh` 生成；
- 效果：国内 Speedtest **132→481Mbps**（=线路满速，代理开），境外仍走代理（出口 HK 验证）；
- 代价：国内连接不再经 mihomo，**国内域名的 adblock REJECT 不生效**（国内广告少，可接受）；
- 更新列表：`curl -sL https://ghfast.top/https://raw.githubusercontent.com/17mon/china_ip_list/master/china_ip_list.txt > /etc/mihomo/china_ip_list.txt && /etc/mihomo/gen-config.sh && /etc/init.d/mihomo restart`。

### 与 WiFi 的关系（同次排查）
- 客厅 5G / mesh 物理速率 **1200.9Mbps**（2SS HE80），路由器硬件完全能跑 800 实速；
- iPhone SE2 在 -55~-62dBm 常只有 **HE-NSS 1（单流）**→ 局域网 ~208-260Mbps（26MB/s 是 MB/s 不是 Mb/s，别被手机单位骗）；
- **但互联网上限是线路 ~481Mbps**，WiFi 再快也超不过；800Mbps 只能是局域网，不是互联网。

## 双机代理重建 + 互斥（2026-11-13，当前生效）

**背景**：2026-11-13 排查发现**两台 360T7 的 mihomo 都是"空壳"**——`/usr/bin/mihomo`
根本不存在（之前的"mihomo 进程"是残留），PassWall 两台都装着但**0 节点、无订阅**（纯空壳），
OAF（appfilter）配置空但 oafd 白跑。用户要求：**两台都部署 mihomo 代理 + 去广告**，但
**不允许同时开**（TUN/DNS 会冲突），可手动切换，切换前互斥探测。

### 已上线（两台）

- **mihomo v1.19.33（arm64）** 装入 `/usr/bin/mihomo`（57MB，overlay 压缩后 ~30MB）；
  GitHub 直连被墙，走 **ghfast.top** 镜像下载成功（本机走 TopSpeed 时不通，**必须从路由器
  的 PPPoE 出口下**，路由器 `ghfast.top` 实测 200）。
- **geoip.metadb**（8.4MB）：mihomo v1.19 用的是新格式 `geoip.metadb`（不是 `country.mmdb`，
  后者会被判 invalid 删掉再尝试下载 `geoip.metadb` 导致超时）。源：
  `https://gcore.jsdelivr.net/gh/MetaCubeX/meta-rules-dat@release/geoip.metadb`。
- **全套脚本**（`proxy/`）：`gen-config.sh`（含 route-exclude-address 7456 条中国
  IP 旁路）、`adblock-update.sh`（anti-ad 95,345 条）、`chinaip-update.sh`（cron 周一 5:00）、
  `mihomo-backup.sh`（cron 4:00）、`mihomo-switch.sh`（互斥版）、LuCI 管理页
  `/mihomo/` + `服务→代理管理`、metacubexd 面板 `:9090/ui/`（**两台都装了**，含免登录
  `connect.html`；客厅 22:13 装、卧室 23:0x 补装）。
- **默认状态：客厅开 / 卧室关**（卧室 `touch /etc/mihomo/disabled`）。
- **互斥**：`mihomo-switch on` 先 curl 对端 `:9090/version`，对端有响应则拒绝并提示
  （两台的 IP 由 `network.lan.ipaddr` 判断：`.1` 对 `.2`，反过来）。mesh 断时探测失败→允许
  （两台独立，各服务各的客户端）。管理页 `proxy_set` 检查 mihomo-switch 退出码，互斥拦截时
  返回 **"主代理未关闭，不允许开启"**（commit `ef644a8`），不再误报"代理已开启"。
- **OAF 停用**（两台 `appfilter disable` + `enable=0`）：OAF 是**应用行为管理**（DPI 识别
  App 限速/阻断），**不是去广告工具**，去广告必须靠 mihomo anti-AD 域名规则。
- **PassWall 移除**（两台）：`opkg remove --force-removal-of-dependent-packages
  luci-app-passwall luci-i18n-passwall-zh-cn` + `uci delete firewall.passwall/passwall_server`
  + 删 `/etc/config/passwall`、`/usr/lib/lua/luci/*/passwall`、`/www/luci-static/resources/view/passwall`、
  `/var/etc/passwall.include`（全清空）。

### 验证结果

| 项 | 结果 |
|---|---|
| 客厅 mihomo | TUN(mihomo0)/1053/9090 全监听，config 校验过 |
| 卧室 mihomo | disabled，进程 0、mihomo0 无（默认关） |
| adblock | 3 个 anti-ad 域名全部 REJECT（HTTP 000）；baidu 正常 200 |
| 国内旁路 | 华为云下载 **44831526 B/s ≈ 358Mbps**（改造前代理开仅 ~136Mbps） |
| 互斥 | 卧室开（客厅开）被拒；客厅关→卧室开成功；卧室开→客厅开被拒 |
| LuCI | `/mihomo/`、`/cgi-bin/mihomo-sub`、`:9090/ui/` 均 200 |
| PassWall/OAF | 两台包、配置、防火墙段、LuCI 页面全清空 |
| 订阅（2026-11-13 晚） | 5 个机场写入两台 subs.list；客厅境外出口 **Hong Kong**（Amazon）、国内 242Mbps、adblock 拦截；卧室关但订阅就绪 |

### 踩坑记录（本次）

1. **`gen-config.sh` 无订阅时生成空分组**：`regions.conf` 首行注释 `# 地区分组：显示名`
   没跳过，被当成地区名 → `name:` 为空 → mihomo `proxy group 2: missing name`。修复：读取
   regions/subs 时 `case "$label" in \#*) continue`。
2. **mihomo v1.19 GeoIP 文件改名**：不是 `country.mmdb`，是 **`geoip.metadb`**。手动放错
   文件会被判 invalid 删掉再尝试从 GitHub 下载（超时）。正确源：gcore.jsdelivr。
3. **`install.sh` overlay 门槛 20MB 过严**：360T7 overlay 仅 55MB，装内核后常态剩 15MB 左右，
   降到 10MB。
4. **mihomo-switch 互斥探测误判**：`curl ... || echo 000`——curl 失败时 `-w` 已输出 `000`，
   `|| echo 000` 叠加成 `000\n000`，`!= "000"` 误判"对端已开"。改成只取 curl 输出、`case 000`
   判断。
5. **install.sh 改卧室 dnsmasq 导致 DNS 挂**：卧室是哑 AP（dnsmasq 不负责 DNS），install.sh
   把卧室 dnsmasq 指向 `127.0.0.1#1053` 但 mihomo 关着 → 卧室本机 DNS 失败（adblock 下载失败）。
   部署后**恢复卧室 dnsmasq `noresolv=0`、删 `server`**。
6. **下载源**：GitHub 直连/ghproxy/gitmirror 全超时（本机走 TopSpeed）；**路由器 PPPoE 出口
   ghfast.top 通**，geoip.metadb 走 **gcore.jsdelivr** 通。adblock/国内旁路走 anti-ad.net、
   huaweicloud。

### 2026-11-24 更新：客厅升 v1.19.34 + 卧室卸载代理（当前生效）

- **客厅 mihomo 升级 v1.19.33 → v1.19.34**（patch 级，ghfast.top 下载，替换 `/usr/bin/mihomo`）。
  验证：`/version`=v1.19.34、境外出口正常、国内 baidu 200、DNS 解析正常、出口保持
  sub-Matcha_Network（`store-selected` 保留）。旧内核备份本机。
  ⚠️ **坑：运行中进程占用被删文件，空间不释放**——mihomo 进程持有旧内核文件
  （`exe=/usr/bin/mihomo.old (deleted)`），`rm` 后 overlay 仍满；**必须先停 mihomo** 才能
  释放空间替换（升级会短暂断代理/DNS，1-2 分钟）。**升级后代理被停用**（用户手动
  `mihomo-switch off`），确认后 `mihomo-switch on` 恢复。
- **卧室卸载代理内容**（用户决定不主动开启）：删 `/usr/bin/mihomo`（57MB）、`/etc/mihomo/`
  （18.3M：配置/订阅/面板/规则/geoip）、`/etc/init.d/mihomo`、脚本 `mihomo-switch`、
  `mihomo-backup`、`adblock-update`、`chinaip-update`、管理页 `/www/mihomo`+cgi+LuCI
  controller/view、cron 行、防火墙 `mihomo0`、`sysupgrade.conf` 相关行。
  释放 overlay 约 31M（剩 45.5M 可用）；哑 AP/mesh 不受影响；**互斥变单向**（客厅开代理
  探测卧室 9090 无响应 → 允许）。配置备份本机 `mihomo-bedroom-backup.tgz`（7.4M）。
  ⚠️ **此后管理页/代理同步只做客厅（.1）**——卧室 `/www/mihomo`、`/etc/mihomo`、
  `/usr/bin/mihomo` 已删，同步到卧室会报目录不存在。
- **metacubexd 面板版本标签**（`/etc/mihomo/ui/index.html` 注入，两台）：重启核心下方
  版本号前加「代理引擎」（内核，通用 `vX.Y.Z` 非 1.276）/「网页界面」（面板 1.276）标签。
  ⚠️ 匹配**跳过 script/style 内文本**（否则 `Version:"1.276.0"` 在 config script 里被误扫）；
  面板有 service worker 缓存，改后需**硬刷新**。
- ⚠️ **面板升级/重装会覆盖 `/etc/mihomo/ui/`**，丢失两个自定义文件（2026-12-02 实测）：
  `connect.html`（免登录页）和 `index.html` 的版本标签注入。升级后**必须重打**：
  ① `panel-connect.html` → `/etc/mihomo/ui/connect.html`；
  ② `panel-version-tag.html` 的 `<script>…</script>` 插入 `/etc/mihomo/ui/index.html` 的
  `</body>` 前。两者都存仓库 `proxy/`，同步即可。

### 2026-11-30 调研：mihomo → Dae Studio 替换可行性（结论：不建议）

- **硬障碍：无 BTF**。客厅 360T7（bleachwrt mini 24.10.5，mediatek/filogic，
  aarch64_cortex-a53，内核 6.12.104）`/sys/kernel/btf/vmlinux` **不存在**——dae 用 CO-RE
  eBPF 必须内核 BTF。补救：装匹配 `vmlinux-btf` 补丁包（kenzok8 源，需确认 24.10.5+filogic
  +cortex-a53 有包）或**刷带 BTF 固件**（高风险，用户已排除刷机）。
- **收益有限**：国内直连 mihomo 已 481Mbps 满速（route-exclude 旁路）；境外瓶颈在机场
  （freesocks ~15M/Kitty ~13M），代理流量最终都进用户态加密——dae 的 eBPF 真直连优势
  在我们场景**体现不出**。
- **DaeStudio（daed-next）太新**（2026-11-25 创建，0 stars）；dae 官方推荐 **honk/daed**
  （OpenWrt 25.12 官方源），非此新面板；95K anti-AD 规则需转 dae block 格式（要适配）。
- **不能与 mihomo 并存**（eBPF 挂载点冲突），切换先停 mihomo（断代理）。
- **保持 mihomo v1.19.34 是更优解**。将来想试：① 确认 vmlinux-btf 补丁可用 → ② 用成熟
  daed/honk 而非 DaeStudio → ③ 先 `mihomo-backup --full` 备份再切，保留回退。

### 待办

- **订阅已加（2026-11-13）**：5 个机场（Kitty_Network / Matcha_Network / freesocks1/2/3，URL 见工作区
  `dingyue.md`，**不要外传**）写入两台 `/etc/mihomo/subs.list`。客厅已生效；卧室默认关、订阅就绪，
  开时 mihomo 自动下载。改订阅：管理页 `/mihomo/` 或
  `echo "名称|URL|1" >> /etc/mihomo/subs.list && /etc/mihomo/gen-config.sh && /etc/init.d/mihomo restart`。
- **机场测速排名（2026-11-17 实测境外吞吐）**：`freesocks1/2/3` ~15Mbps（**最快**，美国 CDN）、
  `Kitty` 3.8Mbps、台湾/香港节点 2.8~4Mbps、`Matcha` 0.7Mbps、`vyunyun` 0.15Mbps（几乎死）。
  **原出口台湾（Chunghwa）仅 4Mbps** → iPhone 卧室卡顿元凶；已切 **freesocks1**（~15Mbps，美国
  Kansas City CDN，`store-selected` 记住）。⚠️ freesocks 是免费机场 15Mbps 封顶且个别 CDN 路径
  偶发抖动；要更快境外需换付费机场。**iPhone SE2 无线/mesh 均好，卡顿 100% 在机场出口**。
- **机场波动极大（2026-11-20 重测）**：**freesocks1/2/3 全挂**（<0.3Mbps，昨天还 15Mbps）、
  **Kitty 13Mbps 成最快**（短时 13/长时 6Mbps）、Matcha 6Mbps、vyunyun 0.1Mbps。
  当天出口 sub-freesocks2 仅 0.28Mbps → **Mac(192.168.9.191) 境外卡顿元凶**（无线/国内均好），
  已切 **Kitty**（美国 Akamai）。⚠️ **免费机场节点日间波动大**，境外慢优先看当前出口节点
  （管理页/面板），不是无线/网络问题；要稳定高速需付费机场。
  **最多 10 个**。
- **各订阅国家分布（2026-12-03 查节点列表）**：`freesocks1/2/3` 各 3 节点**全美国 Kansas City**（单国，
  **最适合钉死**，组内切也不跳国家）；`Kitty_Network` 29 节点跨 **10 国**（US/MY/SG/JP/KR/NL/UK/HK/TW/DE）；
  `Matcha_Network` 21 节点跨 **5 国**（US/JP/SG/HK/TW）；`vyunyun` 27 节点跨 **7 国**（HK/SG/JP/TW/US/VN/KR）。
  sub-xxx 是 select（不自动跳），但组内手动切会跨国家跳 IP；**风控敏感场景钉死单节点**（store-selected 记住），
  要 IP 稳定选 freesocks（单国美国）或地区组（出口国家固定）。
- **面板密钥**：`cat /etc/mihomo/.secret`（客厅/卧室各一，明文不入 git）。
  ⚠️ **本构建 `?secret=` 查询参数认证失效**（新旧 secret 都 401），API 认证要用
  `Authorization: Bearer <secret>` header；metacubexd 面板若报 Unauthorized 是此原因。
- **卧室面板已装**（2026-11-13）：metacubexd 15 文件 + `connect.html` 免登录，`9090/ui/` 200
  （卧室代理开着时可用）。两台面板齐。

---

## 代理与去广告（2026-10-28 已改造）

客厅路由现为：**mihomo（Clash.Meta）TUN 模式 + dnsmasq 转发 + 自建订阅管理页**。

| 项 | 值 |
|---|---|
| 内核 | `/usr/bin/mihomo` v1.19.33（官方 arm64，55MB） |
| 配置 | `/etc/mihomo/config.yaml`（由 `/etc/mihomo/gen-config.sh` 生成） |
| 订阅列表 | `/etc/mihomo/subs.list`，每行 `名称|URL` |
| 服务 | `/etc/init.d/mihomo`（procd，enable） |
| 订阅管理页 | `http://192.168.9.1/mihomo/`（CGI：`/www/cgi-bin/mihomo-sub`，无鉴权，仅 LAN） |
| 面板 | `http://192.168.9.1:9090/ui/`（metacubexd），secret 在 `/etc/mihomo/.secret` |
| DNS | dnsmasq `:53` → `127.0.0.1#1053`（mihomo，redir-host）→ DoH 223.5.5.5/doh.pub |
| 分流 | `RULE-SET,adblock,REJECT` → 内网直连 → `GEOIP,CN,DIRECT` → `MATCH,Proxy` |
| 去广告 | `/etc/mihomo/rules/anti-ad.txt`（anti-AD 转纯域名，98,845 条） |
| 空间 | overlay 剩 ~15MB，RAM 可用 ~54MB |

### 关键教训

1. **Nikki / 任何基于 fw4 的插件在本固件装不了**：bleachwrt mini 用的是老 iptables `firewall`，没有 `firewall4`，
   Nikki 会报 `list table inet fw4: No such file or directory`，feed 里也没有 firewall4——不要强行换防火墙后端。
2. **Nikki 整合包 36MB、mihomo 本体 57MB，60–80MB**：本机 overlay 只有 50MB，必须二选一；
   AGH(32MB) + mihomo(57MB) 放不下（实测只剩 464KB）。
3. **GitHub 下载在本网极不稳定**（19s 后 reset）；用镜像 `https://ghfast.top/https://github.com/...` 或本机代下再 scp。
4. **dnsmasq 的 `server` 是 list**：`uci set dhcp.@dnsmasq[0].server=...` 不生效，必须 `uci add_list` + `noresolv=1`。
5. 卸载 passwall 后要清 `firewall.passwall` / `firewall.passwall_server` 两个 include 段，否则防火墙 reload 报错。
6. TUN 接口 `mihomo0` 需加入 LAN 防火区域（`firewall.@zone[0].device`），否则 LAN→tun 转发被丢。

### 备份

`/root/config-backup-passwall-*`（passwall 配置）、`/root/config-backup-agh-*`（AGH 配置+列表）、
`/etc/config/firewall.bak-mihomo`、`/etc/config/dhcp.bak-mihomo2`。

### 面板免手填登录（2026-11-02）

metacubexd（`:9090/ui/`）把后端存在 `localStorage`：
`endpointList=[{id,url,secret}]` + `selectedEndpoint=<id>`。

- 已加 `/etc/mihomo/ui/connect.html`：读 `?url=&secret=` 写入上述两个键后跳 `/ui/`；
- 管理页「打开面板（自动登录）」链接自动拼好参数；
- ⚠️ **端点 `id` 必须是 UUID v4**。用 `ep-xxx` 之类自定义 id 会被面板忽略，
  表现为一直停在「连接到你的 Mihomo 后端」页（实测踩过）；
- 面板 `index.html` 有 service worker 缓存，改完要硬刷新。

### LuCI 内嵌页的坑（2026-11-02）

- **改了页面看不到变化**：LuCI 的 iframe 会命中浏览器缓存。已在 iframe 的 `src` 里加
  `?v=<os.time()>`，并给 `/mihomo/index.html` 加 `no-cache` 三个 meta 标签。
- **宽度被挤在中间**：管理页自身 CSS 原本 `max-width:760px`（按手机设计）。现在改为
  独立访问 1080px、`body.embedded`（`window.self !== window.top` 时加上）则 100%；
  LuCI 视图里同时 `max-width:none` 去掉容器限制，并把 iframe 高度设为 `calc(100vh - 62px)`。
- 内嵌时隐藏页内 `<h1>` 与副标题，避免和 LuCI 面包屑重复。
- 实测（1056×833 视口）：iframe 834×771 与内容区等宽、无控制台错误。

### 代理总开关 `mihomo-switch`（2026-11-02）

`/usr/sbin/mihomo-switch on|off|status|toggle`。**关代理必须同时改 DNS**，否则 dnsmasq 还指着
`127.0.0.1#1053`，全屋立刻断解析：

- `on`：`dnsmasq noresolv=1 + add_list server=127.0.0.1#1053` → 启动 mihomo；
- `off`：停 mihomo → `del_list server` + `noresolv=0` → 重启 dnsmasq（走运营商 DNS）；
- 状态记在 `/etc/mihomo/disabled`；`/etc/init.d/mihomo` 启动时若有该标记则跳过启动；
- 管理页顶部「代理总开关」按钮即调它，关闭时代理相关按钮自动置灰；
- 接口：`GET ?proxy=1`、`POST action=proxy_set&v=on|off`。

### OOM 风险（2026-11-02 发现）

`logread` 里 **mihomo 被内核 OOM 杀过 7 次**（anon-rss ≈ 80MB，设备总内存 233MB）。
`/etc/init.d/mihomo` 已加 `GOGC=40 GOMEMLIMIT=80MiB`（实测 RSS 49MB → 40MB）。

同时发现**按基线本该停用的服务又在跑**：`haproxy`（8.3MB + 5.6MB）、`mwan3rtmon`、
`oafd`（appfilter）。它们不是本项目需要的，若 OOM 仍出现，优先 `stop + disable` 这几个。

### 订阅管理与出口切换（2026-10-28 增强）

**入口**：LuCI `服务 → 代理管理`（挂载实现：lua 控制器
`/usr/lib/lua/luci/controller/mihomo_ui.lua` + 视图 `/usr/lib/lua/luci/view/mihomo_ui.htm`，
用 iframe 内嵌 `/mihomo/`；两个文件都在 `/etc/sysupgrade.conf` 里）。也仍可直接访问
`http://192.168.9.1/mihomo/`。

网页可做三件事：

1. **增删订阅**：`名称 + URL`；也可**停用/启用**（停用即从配置中移除该 provider，不删 URL）。
   **最多 10 个**（`MAX_SUBS`，超了会被拒绝并提示）；页面显示"已用 n/10"。
2. **切换全局出口**：`Auto`（跨全部已启用订阅测速选优）/ `DIRECT`（全部直连=临时关停）/ `sub-<订阅名>`（只走该订阅）/ 各地区组。
   实现是 `PUT /proxies/Proxy`，即时生效不重启。
3. 查看/修改面板 secret。

**订阅列表详情（2026-11-19 上线，2026-12-09 增强）**：每个订阅 URL 下方显示
两行显示：
`更新 <最后更新时间> ｜ 下次 <+1h> ｜ 节点 <数量>`
`已用/总量 <已用> / <总流量> ｜ 占比 <N>% ｜ 剩余 <流量> ｜ 到期 <日期>（还剩 <N> 天）`
外加一条用量进度条（<70% 绿、70-89% 橙、≥90% 红），鼠标悬停第二行显示下载/上传分项。
- `更新/下次`：mihomo provider 缓存 `/etc/mihomo/providers/<名>.yaml` 的 mtime（`date -r`），
  下次 = mtime + `interval: 3600`（gen-config 里设的更新间隔）；
- `已用/总量/剩余/到期`：**GET 订阅 URL**（`User-Agent: clash.meta`，机场常需特定 UA 才返回），
  解析响应头 `subscription-userinfo` 的 `upload/download/total/expire`
  → 已用 = upload + download，剩余 = total − 已用，百分比 = 已用/total；
- ⚠️ **必须 `curl -L` 跟随 301**：`Matcha_Network` 的订阅是 301 跳转，早期没加 `-L` 时它
  「看不到流量/到期」（不是机场不提供）；加 `-L` 后 5 个订阅全部有数据；
- **结果缓存 10 分钟**（`/tmp/mihomo-ui-cache/<名>`，首行存 URL 做失效判断）：首次打开约
  6-7 秒（逐条问机场），之后约 0.5 秒；订阅增删改/手动更新会清空缓存；
- 机场未上报该头时显示「机场未上报流量信息」；剩余流量是机场 API 上报（**全设备共享**），仅供参考。

**手动更新订阅（2026-11-24，commit `d16639d`）**：订阅列表每行加「更新」按钮
（`POST action=sub_update&name=`），后台强制拉取该订阅 provider 缓存
（`PUT /providers/proxies/<name>`）→ `gen-config.sh` → mihomo restart；带锁防并发
（`/tmp/mihomo-sub-update.lock`，后台完成后释放）；停用订阅禁用按钮。约 10-30 秒。

⚠️ **固件无 `setsid`（`setsid: not found`）**，cgi-bin 里 3 处后台命令（`adblock_update`、
`sub_update`、订阅增删后 `mihomo restart`）**实际从未执行**；已全部改为 **`nohup`**（OpenWrt
常规做法）。含义：此前"立即更新规则"按钮、订阅增删后服务重启可能都未真正生效，现已修复。

**节点测速（2026-11-20 起，独立卡片）**：`节点延迟 / 下载测速` 卡片三个方法（按钮左→右：
「测速节点（定位故障）」「测全部节点延迟」「测当前出口下载」，结果区在延迟列表上方）：
- **测速节点（定位故障）**（commit `afb23a0`+`569d104`，**不切换出口**）：`GET ?speedtest=1`
  测当前出口经代理(7890)的真实吞吐 + 各机场组延迟（`/proxies/<sub>/delay`，超时/挂= -1）；
- **测全部节点延迟 / 测当前出口下载**（commit `37fb621`，远端 zseagate 版）：`?delay=1` 全节点
  延迟（`/group/Proxy/delay`）、`?speed=1[&node=]` 下载测速（临时切节点测完恢复，走 7890，
  带锁防并发）；
- 配色：`msClass` 绿<150ms / 中<450ms / 红≥450或超时；
- 用途：境外慢时一眼看出**当前节点慢**还是**某机场挂**，不用逐一手动切换测。
- **订阅归属显示**（commit `1288354`）：`?delay=1` 附加 `subs` 映射（node→订阅），从 `/proxies`
  各 `sub-xxx` 组的 `all` 构建，节点名后显示订阅徽标。⚠️ **路由器 jq 无 ONIGURUMA 正则库**，
  `test()` 报错（"compiled without ONIGURUMA"），必须用 `startswith("sub-")`。
- **Mbps 单位 bug 修复**（commit `bbb8b9d`）：`speedtest=1` 的 `speed_download` 是 **B/s**，原前端
  `/1048576` 得 **MB/s 却标 Mbps**（低估 8 倍，2.0"MB/s"=16Mbps）；改为 `B/s×8÷1e6` 得真实 Mbps。
- **方法区别**：`测全部节点延迟`=各节点**延迟**（ms，连通）；`测速节点（定位故障）`=当前出口
  **实测带宽**（Mbps）+ 各机场延迟。**只测当前出口的速度**，其余机场只有延迟（不切出口）；
  要测其它机场速度用延迟列表每行「测速」按钮（临时切节点测完恢复）。

`subs.list` 格式为三列 `名称|URL|启用(0/1)`；两列的旧格式自动兼容。

**写入安全**（2026-10-28 修复过丢数据问题）：
- 早期版本**每次请求都重写整个文件**（migrate），并发提交时可能把别条冲掉；现已移除该逻辑；
- 现在所有改动都是"读全量 → 写临时文件 → `mv` 原子替换"，改前先留 `subs.list.bak`，
  并额外保留最近 5 份带时间戳快照 `/etc/mihomo/subs.list.bak.YYYYmmdd-HHMMSS`；
- 误删可回滚：`cp /etc/mihomo/subs.list.bak.<时间戳> /etc/mihomo/subs.list && /etc/mihomo/gen-config.sh && /etc/init.d/mihomo restart`；
- 每次增删改停用都会写 syslog（`logger -t mihomo-ui`），方便追溯。

生成的分组结构：

```yaml
proxy-groups:
  - Proxy   (select, 默认为第一个可用地区组)
            可选: 香港 / Auto / DIRECT / 其他地区组 / sub-xxx / 以及所有具体节点
  - Auto    (url-test, 跨地区最快 —— 仅备选，不设默认)
  - 香港/台湾/日本/新加坡/美国/韩国/英国/德国/马来西亚/荷兰
            (url-test + filter 正则 + use 全部 provider，同地区内选最快)
  - sub-xxx (select, 只含该 provider 的节点)
rules: GEOSITE,category-ads-all,REJECT → GEOSITE,cn 直连 → 内网 IP-CIDR 直连 →
       微信/腾讯 CDN DOMAIN-SUFFIX 直连（qq.com/qpic.cn/gtimg.com/…）→
       **Apple 直连**（apple.com/icloud.com/mzstatic.com/cdn-apple.com/aaplimg.com/
       itunes.com/me.com/icloud-content.com/apple-cloudkit.com/appstore.com）→
       GEOIP,CN 直连 → MATCH,Proxy
```

⚠️ **Apple 直连是 2026-12-28 加的**（排查 iPhone XR `.241` 慢）：此前无 Apple 规则，
`push.apple.com` / `gateway.icloud.com` / `mask.icloud.com` 全落到 `MATCH,Proxy` 被送进免费机场
（20-30Mbps、RTT ~100ms）。加规则后实测 `www.apple.com` → `DomainSuffix` → `DIRECT`（0.06s），
`www.google.com` 仍 `Match` → `🇸🇬新加坡SG 02`。规则定义在 `proxy/gen-config.sh`，
改完 `gen-config.sh` + `/etc/init.d/mihomo restart`（约 20s 断代理）。

⚠️ **`dns.ipv6: false`（2026-12-28 同日改，在 `gen-config.sh` 的 `dns:` 段）**：境外 IPv6 不通
（机场不支持 v6），但 iOS 是 v6 优先 —— 每个新连接先试 v6 超时再回落 v4，叠加代理延迟体感慢。
关掉后 DNS 对 AAAA 返回空（`dig AAAA www.google.com @192.168.9.1` → 空），客户端直接走 v4。
**代价：国内 IPv6（baidu 等）也没有 AAAA 了**（`curl -6 baidu` → 000）。改完要
`/etc/mihomo/gen-config.sh` + `mihomo restart` + **`/etc/init.d/dnsmasq restart`**（清缓存）。
顶层 `ipv6: true` 没动（TUN 仍处理 v6，只是不再有 AAAA 查询结果）。

**为什么默认不用 Auto（风控考虑）**：Auto 跨地区测速，出口 IP 可能在香港/美国/日本之间来回跳，
容易触发银行、支付、流媒体的风控。因此默认锁定**单一地区组**（该组只在同地区内换节点，出口国家不变），
`tolerance: 80` 减少无谓切换；Auto 保留为可选。用户也可在面板里钉死**某一个具体节点**，
`profile.store-selected: true` 会让选择**重启后依然保留**（实测重启后 `now=香港`）。
地区列表在 `/etc/mihomo/regions.conf`（`显示名|节点名正则`），改完 `gen-config.sh` + 重启即可；
若某地区在订阅里没有节点，会自动跳过不生成空分组。

⚠️ **REJECT 是连接级拦截，不是 DNS 拦截**：被拦域名仍能被解析出 IP，但连接会被立即拒绝（`curl` 表现为 `code=000`、耗时 ~0.03s）。
（2026-12-22 起广告拦截已改为 `GEOSITE,category-ads-all,REJECT`，`anti-ad.txt` 仅保留作页面显示条数。）
不要用 `nslookup` 判断拦截是否生效，要用 `curl`/浏览器实测。

### 广告规则自动更新 `adblock-update`

`/usr/sbin/adblock-update`，cron 每天 4:30 执行（`/etc/crontabs/root`）：
下载（jsdelivr → anti-ad.net → ghfast 反代）→ 转纯域名 → 校验（<5 万条则放弃）→ 落盘 → 热重载。
结果写入 `/etc/mihomo/rules/adblock.state`（`时间|状态|条数|来源|说明`）。

**网页控制**（`/mihomo/` 或 LuCI「服务 → 代理管理」的「广告拦截」卡片）：

- 展示：启用状态 / 规则条数 / 文件更新时间 / cron 计划 / 最近一次运行结果与来源；
- `关闭|开启广告拦截`：写 `/etc/mihomo/adblock.enabled`（1/0）+ 重生成配置 + 重启；
  关闭时 `config.yaml` 里 `rule-providers` 与 `RULE-SET` 一并移除；
- `立即更新规则`：后台执行 `adblock-update`，页面轮询 `running` 状态（4s/次），并发触发会被拒绝；
- 接口：`GET ?adblock=1`、`POST action=adblock_toggle`、`POST action=adblock_update`。

```sh
adblock-update              # 下载→转换→校验→落盘→热重载（HTTP PUT /configs?force=true）
adblock-update --check      # 只测各源可用性
adblock-update --status     # 查看当前规则条数与 mihomo 侧条数
```

- 源优先级：`cdn.jsdelivr.net`（实测 1.3s）→ `anti-ad.net`（0.8s）→ `ghfast.top` 反代；
- 转换：easylist 的 `||domain^` → 纯域名（`behavior: domain` + `format: text`）；
- 安全阀：少于 50000 条视为下载不完整，**保留旧规则**；内容完全相同则跳过不写盘；
- 热重载失败会自动回退为 `restart`；脚本已加入 `/etc/sysupgrade.conf`。

### 面板 secret 的持久化（重要）

- secret 存在路由器 `/etc/mihomo/.secret`（600），**不在浏览器**——清浏览器/重装系统都不影响，回
  `http://192.168.9.1/mihomo/` 页面即可看到；或 SSH `cat /etc/mihomo/.secret`。
- 已把 `/etc/mihomo/`、`/usr/bin/mihomo`、`/etc/init.d/mihomo`、`/www/mihomo/`、
  `/www/cgi-bin/mihomo-sub` 写入 `/etc/sysupgrade.conf`，**sysupgrade 升级固件会保留**（含内核/订阅/密钥/面板）。
- 网页上可改自定义密钥（字母数字 `_ . -`，≥8 位），改完自动重启生效。
- 只有 **恢复出厂设置（reset）** 会清掉 overlay 全部内容，需重装；建议改完配置后本机留一份：
  `ssh root@192.168.9.1 'tar czf - /etc/mihomo' > mihomo-backup-$(date +%F).tgz`

### 一键备份脚本 `mihomo-backup`（路由器上）

`/usr/sbin/mihomo-backup`，备份到 `/root/mihomo-backup-YYYYmmdd-HHMMSS.tgz`，**保留最近 5 份**（`KEEP=5` 可覆盖）。

```sh
mihomo-backup                 # 默认：配置/订阅/密钥/规则/自启/管理页（约 0.9MB，不含 UI 静态与 GeoSite）
mihomo-backup --full          # 额外含 /etc/mihomo/ui + GeoSite.dat（约 6-12MB，注意空间）
mihomo-backup --with-core     # 额外含内核 /usr/bin/mihomo（+20MB，空间紧张时别用）
mihomo-backup list            # 列出备份
mihomo-backup restore FILE    # 恢复（先自动备份现场为 pre-restore-*.tgz，再解压 + 重生成配置 + 重启）
mihomo-backup clean           # 只做轮转清理
```

定时任务（已配置，`/etc/crontabs/root`，`/etc/crontabs` 本身在 sysupgrade 保留清单里）：

```sh
0 4 * * * /usr/sbin/mihomo-backup >/dev/null 2>&1
```

- 每天 4:00 自动备份一次，5 份轮转自动控制体积（约 4.7MB 封顶）。
- 脚本内置**内容去重**：与最新备份内容一致时直接跳过，不写 flash（`--force` 可强制新建）。
- 用 `env -i PATH=/usr/bin:/bin mihomo-backup` 模拟过 cron 的最小环境，可正常执行。
- 想改时间：直接编辑 `/etc/crontabs/root` 后 `/etc/init.d/cron restart`。

注意：
- BusyBox tar **不支持 `--exclude`**，脚本用 `-X 排除文件`（成员名去掉了开头 `/`）。
- tar 解压**不会删除**归档里不存在的文件，恢复只覆盖同名文件。
- 备份在 `/root`（同一块 flash），**防不了 flash 损坏/恢复出厂**；真正的异地备份要拉到本机：
  `scp root@192.168.9.1:/root/mihomo-backup-*.tgz ./`

## 网段迁移 10→9 + 双机重建（2026-12-04，当前生效）

**背景**：客厅换新固件机（bleachwrt mini 24.10.5 / 内核 6.18.65），卧室用户手动刷同版本，
两台统一改网段 `192.168.9.0/24`（客厅 `.1` 主路由 + PPPoE，卧室 `.2` 哑 AP）。

### 与旧记录的差异（重要）

- **两台固件均为 bleachwrt mini 24.10.5 / 内核 6.18.65**；新固件 `mac80211.sh` 第 1065 行
  已原生 `print int($2)`，**浮点坑不用再打补丁**（旧机备份 `mac80211.sh.bak-freq` 仍在）。
- **mesh 接口必须 `network='lan'` 才会进 br-lan**：客厅新固件机 mesh 段缺该字段导致
  mesh plink ESTAB 但 L2 不通（ping 100% 丢）。`uci add wireless wifi-iface` 新建 mesh
  段后务必 set `network='lan'`，验证 `brctl show br-lan` 含 `wlan0`。
- 卧室出厂配置（SSID `BleachWrt`、5G ch36/HE80）已全套重建：同 SSID/密码/ch149/HE80、
  2.4G ch1/HE20、mesh、LAN 9.2、`dhcp.lan.ignore=1`。
- Mac 管理路径：有线 `enp1s0f0`→卧室 LAN，profile `bedroom-wired` 静态 `192.168.9.250/24`
  （网关+DNS 指客厅 `.1`，走 mihomo 解析）；WiFi `greenzx_5G` 会自动漫游两台（mesh 通后
  正常上网），锁客厅 BSSID 用 `living5g-lock`。
- ⚠️ **USB WiFi 网卡（wlp2s0）连移动热点时其 default 路由（metric 101）会抢走 Mac 全部
  流量/DNS**——表现为"代理没生效"、google 打不开但手机正常。关掉该连接/网卡即恢复，
  有线路径（PCI→卧室→mesh→客厅→mihomo）才是 Mac 的稳定管理/上网路径。
- **mesh 信号不对称**（客厅看卧室 -90dBm / 卧室看客厅 -43dBm），疑摆放位置差异，功能正常。
- 卧室 roam-steer/roam-stats 已部署（neighbors 写客厅 NR），sysupgrade.conf + cron 齐。

### 验证结果

- mesh `plink ESTAB`，两台互 ping 0% 丢（0.8~4ms）；Mac 漫游到卧室 AP 经 mesh 上网
  baidu 200 / 8.8.8.8 ~200ms ✅
- 光猫已换新并改桥接，路由器 PPPoE 拨号成功：WAN 公网 IP（110.177.x.x），
  ping 8.8.8.8 ~182ms、baidu 200、mihomo 出口香港 ✅
- ⚠️ 教训：**改 LAN IP 的脚本不能放在会断 SSH 的步骤后**（network restart 断连导致
  卧室网络栈半启动、ARP 通但端口全不应答，需物理断电重启恢复）。

## 代理管理页整合优化（2026-12-10，当前生效）

**背景**：`/mihomo/` 管理页卡片膨胀到 17 张，诊断/订阅/面板类功能重复散落。整合归并为 11 张卡，并补增强功能。仓库 `proxy/www/`（index.html + cgi-bin/mihomo-sub），部署=scp 两个文件 + `chmod 755 cgi`（路由器上留了 `.bak-ui-<时间戳>` 备份）。

### 卡片整合（17 → 11）

- **运行状态** ← 原「运行状态」+「网络延迟」+「分流验证」（验证收进折叠 details）
- **出口与测速** ← 原「当前出口」+「节点延迟 / 下载测速」（测试端点配置也收进折叠）
- **订阅管理** ← 原「订阅列表」+「新增订阅」
- **流量与规则** ← 原「规则命中统计」+「连接管理」（两个 sec-title 子区）
- **面板与密钥** ← 原「面板连接信息」+「修改密钥」
- 代理总开关 / 广告拦截 / 日志 / 备份 / 地区管理 保留

### 新增功能

- **一键体检**（运行状态卡）：并行跑 出口IP+网络延迟+DNS+广告拦截 汇总一行，延迟>800ms 或 DNS 异常自动标红
- **测速历史**：localStorage 存最近 8 条、显示 6 条（时间/节点/条形/Mbps），测速成功自动追加
- **连接管理增强**：按流量从大到小排序、域名/来源过滤、每行「关域名」= 断开该域名全部连接
- **日志**：关键词过滤（`?logs=1&q=`）+ 自动刷新开关（5s）
- **广告拦截卡**：显示累计拦截命中数（取自 /rules 的 adblock 行 hits）

### 后端 CGI 新增

- `POST action=close_domain&name=<域名>`：遍历 /connections 匹配 domain/host（jq contains，忽略大小写），逐条 DELETE；域名走 `jq --arg` 安全传参**不消毒**（否则带横线域名匹配不到）
- `?logs=1&q=关键词`：grep -F 固定字符串过滤（中文关键词可用，无注入风险）

### 踩坑记录（本次）

1. **BusyBox tr 字符集坑**：`tr -c 'A-Za-z0-9._- '` 会把 `-` 吃掉（mihomo-switch→mihomo_switch）；`-` 放开头又报 `unrecognized option: A`。**教训：BusyBox tr 的范围解析不可靠，消毒用 sed 括号表达式（dash 放末尾）或干脆不消毒**
2. **eval 管道是坏味道**：日志过滤最初用 `eval "$PIPE"` 拼 grep，q 必须消毒→中文关键词全被毁。改为 if/else 双管道后 q 原样传给 `grep -F`（固定字符串本身无注入），中文过滤正常
3. **验证要验全**：第一次"日志过滤通过"是误报——`head -c 250` 截断的输出恰好全是 mihomo-switch 行，实际过滤是坏的。**截断输出≠验证通过**，要用不可能匹配的关键词（zzznonexist 应返回 `[]`）反证
4. **重组卡片丢了 `id="msg"` 容器（2026-12-10 用户报「当前出口无法手动切换」）**：合并「当前出口」+「节点延迟」卡片时把 `<div id="msg">` 提示容器漏掉了，`setMsg()` 写 null 抛 TypeError → switchMode 后半段（loadModes 高亮）不执行 → **点击实际生效但界面零反馈**，看起来像切不动。**教训：① 合并 DOM 卡片时先 grep 所有被 JS 引用的 id 是否还在；② setMsg 之类全局函数加 null 防护（已加）；③ 验证交互必须真的点一次按钮，不能只看渲染**

## 2026-12-11 出厂重置重建：代理部署 + 服务精简 + 防火墙坑（当前生效）

**背景**：路由器被恢复出厂设置（overlay 清空），从零重建代理全套 + 精简 LuCI 服务 + 配置无线。

### 已执行

- **代理**：mihomo **v1.19.34**（ghfast.top 下载）；`install.sh` 部署全套脚本/管理页/LuCI 挂载/面板；5 个订阅写入 subs.list；广告规则 96,199 条已加载；cron：周一 4:00 备份（KEEP=7）/ 每天 4:30 广告 / 周一 4:50 CN IP / 每分钟 WAN 看门狗；删 coremark cron。
- **无线**（commit 持久化）：radio0 = `greenzx_2.4G`/psk2/`03513572526`/ch6/HT20/txpower 27；radio1 = `greenzx_5G`/psk2/同密码/ch149/HE80/txpower 29。2.4G 定 ch6 是因为 ch1 有自家 D1 中继同频干扰（12-09 结论），HT20 是因为打印机（DeskJet 5820）是 11n 设备。
- **服务精简**（卸载 LuCI 应用，不动 luci 核心）：ddns/eqos/filetransfer/oaf/serverchan/arpbind/autoreboot/appfilter/ddnsto/passwall/upnp；删残留 init 脚本 + 配置 + 防火墙 include + LuCI controller/view/model 文件；清 `/tmp/luci-indexcache` + 重启 uhttpd。LuCI 服务菜单只剩「代理管理」。
- **DHCP DNS**：显式添加 `dhcp.lan.dhcp_option="6,192.168.9.1"`，确保客户端拿到路由器 DNS。
- **metacubexd 面板已并入 install.sh**（2026-12-16）：第 12 步自动下载解压面板（gh-proxy/ghproxy
  镜像，失败时重启 mihomo 让内核自动下载兜底）+ 复制 `connect.html` + 注入版本标签 + 跑
  `apply-ui-patch.sh`；已有面板则只补三件套。⚠️ 面板大版本升级后 `apply-ui-patch.sh` 的
  minified 模式可能不匹配（会告警），connect.html 免登录不受影响；overlay 紧时三份面板备份
  别留在 `/etc/mihomo/`（每份约 3MB）。

### 踩坑记录（本次）

1. **删 mihomo0 出防火墙 zone 导致代理开启后客户端断网（2026-12-11 用户报「开启代理后反倒不正常」）**：清理服务时误执行 `uci -q del_list firewall.@zone[0].device=mihomo0`——代理关闭时 mihomo0 接口不存在，防火墙 zone 里有个不存在的设备无影响；但代理开启时 mihomo0 UP，LAN→TUN 流量在 FORWARD 链被 DROP（zone_lan 不含 mihomo0），客户端全部断网。**修复：`uci add_list firewall.@zone[0].device=mihomo0` + commit + reload**。**教训：清理服务时 NEVER 动 `firewall.@zone[0].device` 里的 mihomo0——它是 mihomo TUN 模式的生命线，代理开/关都必须在 zone 里。**
2. **LuCI 404 事故（2026-12-11 初版部署时）**：卸载 LuCI 应用时误删了 `/www/cgi-bin/luci/` 的编译产物，且 LuCI 包被 opkg 标记为 "not-installed"，`/rom` 有 lua 源但编译产物不在。**教训：只清 `luci-app-*`（appfilter/ddns/passwall 等），绝不卸载 `luci-base`/`luci-compat`/`luci-mod-admin-full`/`luci-theme-*` 核心包；从 /rom 拷文件后 `chmod +x` 所有 .lua；`rfc1918_filter` 出厂是 `0` 不要改。**
3. **cron 备份频率**：用户要求改为每周一 4:00 + 保留 7 份（KEEP=7），已改。install.sh 已同步更新。
4. **固件升级后 mihomo 自动启动但 DNS 链未对齐（2026-12-13 用户报「代理总开关检测状态与实际不一致」）**：sysupgrade 后 procd 自动启动 mihomo（init enabled），但 DNS 链保持出厂 noresolv=0。`mihomo-switch status` 只看 disabled 标记文件，不看实际 DNS 配置 → 误报"已开启"但实际 DNS 走运营商（广告拦截失效）。**修复：`mihomo-switch on` 对齐 DNS 链**。已更新 `mihomo-switch status` 同时检查 DNS 链（misaligned 状态）；CGI `?proxy=1` 新增 `dns_on` 字段；管理页显示 DNS 未对齐警告。**教训：固件升级/重启后若 mihomo 自动启动但 DNS 未对齐，执行 `mihomo-switch on` 即可。**

## 固件升级流程（sysupgrade，仓库脚本化 2026-12-17）

同版本/小版本升级 overlay 全保留（uci 配置 + mihomo + 面板 + 脚本 + cron），**不需要重装**；
大版本跨越（防火墙 iptables→nftables 后端变化）才需要整套重做。

```sh
# 升级前（路由器上）
/usr/sbin/pre-upgrade-backup        # mihomo-backup 全套 + /etc/config 全量 → /root/*.tgz

# sysupgrade -n firmware/xxx.bin

# 升级后
/usr/sbin/upgrade-check             # 全套自检：内核/config/订阅/旁路表/规则/自启/DNS 链/
                                    # 防火墙(mihomo0+IPv6 NAT)/管理页/CGI/面板/cron/BBR/残留/
                                    # 废弃 GeoIP.dat/overlay/**内存**
/usr/sbin/upgrade-check --check     # 只查不修
```

- `upgrade-check` 对可修复项**自动修**：DNS 链未对齐（`mihomo-switch on`）、mihomo0 缺失
  （补回 zone + reload）、废弃 `GeoIP.dat`（直接删）；其余 FAIL 提示"跑一遍 install.sh（幂等）"。
- **内存阈值（2026-12-25 固化，第 6 节）**：`MemAvailable` <25MB 报 ⚠️、**<15MB 直接判 FAIL**
  并打印处置三步（查 `/tmp` 大文件 → 看 RSS 大户 → `/etc/init.d/mihomo restart`）；
  同时统计 `logread` 里的 OOM kill 次数。常态参考：可用 20-38MB、mihomo RSS 60-85MB（232MB 机器）。
- 恢复：`mihomo-backup restore <文件>` 恢复 mihomo 全套；`tar xzf /root/preupgrade-*.tgz -C /`
  恢复 uci 配置。
- 两个脚本由 install.sh 部署到 `/usr/sbin` 并写入 sysupgrade.conf 保留清单。
- ⚠️ 备份在 /root（同一块 flash），升级本身不丢；保险起见 scp 一份到电脑。
- ⚠️ **实测教训（2026-12-17 升级 20261217 固件）**：`sysupgrade -n` 后 overlay **被整个清空**
  （uci 配置/mihomo/面板/备份全没，路由器回 192.168.1.1，全套按"恢复出厂"重建）。pre-upgrade-backup
  的产物也在 overlay 里、跟着丢了——**升级前务必把备份 scp 到电脑**。重建要点：mihomo 二进制
  本机代传；`geoip.metadb`（8.5MB，gcore.jsdelivr）必须先进 /etc/mihomo 否则 gen-config 校验
  GEOIP 规则时自动下载超时失败；WiFi 段出厂已有 default_radio0/1（uci set 即可，别重复 add）；
  运维脚本 tar 只带 proxy/ 时 install.sh 的 `$SRC/../scripts` 部署条件不成立，需单独上传。

## 操作约束

- 这是**在线生产设备**：除非用户明确要求，不要 `reboot`、`sysupgrade`、刷机或改网络/无线配置。
- 修改配置用 `uci set` + `uci commit`，否则重启后丢失；临时验证命令可放 `/tmp`。
- 不要为了修 `uhttpd` 去 `opkg install` 引擎或改防火墙；先按上面的已知故障核对。
- 诊断时临时启动的前台进程（如测试用 `uhttpd -f -p 8080`）用完要 `kill`，避免残留监听端口。
- **防火墙 zone `device` 列表里的 `mihomo0` 永远不要删**——它是 mihomo TUN 模式的生命线，代理开/关都必须在 zone 里。

## 备份下载/恢复 + 互斥默认关闭（2026-12-09，当前生效，取代上文「双机代理重建 + 互斥」）

> 卧室 AP 已停用，只剩客厅一台；下面这些是单机形态的最新约定。

### 管理页备份：下载 / 恢复 / 删除

- **下载**：`GET /cgi-bin/mihomo-sub?backup_download=<文件名>`，gzip 二进制直出
  （`Content-Disposition: attachment`）。⚠️ 必须在 CGI 输出 JSON 头**之前**处理；文件名
  `basename` + 白名单 `mihomo-backup-*.tgz`（穿越 400 / 不存在 404）。
- **恢复**：`POST action=backup_restore&name=`，`nohup` 后台跑 `mihomo-backup restore`，
  约 10-20 秒；恢复后按 `/etc/mihomo/disabled` 对齐 DNS 链（`mihomo-switch on/off`）。
- **恢复保留当前管理页**：`do_restore` 解压前把 `/www/cgi-bin/mihomo-sub` 与
  `/www/mihomo/*.html` 存到 /tmp、解压后写回，旧备份的旧 UI 不会覆盖新功能。
- **并发锁**：`ps w | grep "[u]sr/sbin/mihomo-backup"`（裸 `mihomo-backup` 会被 SSH 命令行误判）。

### 备份去重修复：排除机场缓存

`mihomo` 每小时重写 `/etc/mihomo/providers/*.yaml`（内容没变 mtime 也变），原来「内容一致
跳过」实际从未生效（每天新备份、5 份只覆盖 5 天）。已在 `mihomo-backup` 排除表加入
`etc/mihomo/providers`（full/默认都排）→ 实测刷新 provider 后再备份输出「跳过」。
恢复时 tar 不删已有文件：现网恢复保留现缓存；换新机恢复会按 `subs.list` 重新下载（需网络）。

### 双机互斥默认关闭

`mihomo-switch` 的 `peer_block()` 改为**仅当 `/etc/mihomo/peer-check` 存在才探测**
（单路由默认跳过，`on` 省 3 秒超时）；对端 IP 通用 `x.x.x.1 ↔ x.x.x.2`。
将来恢复双机：两台各 `touch /etc/mihomo/peer-check`。

### 其他（同日）

- `Kitty_Network` 订阅失效（URL 返回 204/0 字节），已停用但**保留 URL**（`subs.list` 第三列 0）。
- `/etc/crontabs/root` 删除固件自带 `0 4 * * * /etc/coremark.sh`。

---

## 2026-12-22 固件升级 25.12.6 + 重启丢 overlay：从零重建（当前生效）

**背景**：固件升级到 **OpenWrt 25.12.6 r8458-b42f68093 / 内核 6.18.69**（大版本跨越）。
部署过程中**一次普通 reboot 后 overlay 整个丢失**，路由器回到出厂状态 `192.168.1.1`
（uci 配置、mihomo、面板、脚本、备份全没）。完整重建后网段恢复 `192.168.9.1`。

### 与旧记录的关键差异（必须知道）

- **旧 mihomo v1.19.34 在新内核 6.18.69 上直接 segfault**（`-v` 都崩，Go 静态二进制）。
  必须用 **v1.19.35**（`mihomo-linux-arm64-v1.19.35.gz`，gh-proxy.com 镜像下载成功）。
  本机留档：`mihomo-v1.19.35-arm64.gz`（20MB，已进 .gitignore，不入库）。
- **新 mihomo 的 TUN 用策略路由劫持**，不是老的 `0.0.0.0/1 + 128.0.0.0/1` 路由：
  `ip rule` 里 `9002: not from all iif lo lookup 2022` + `table 2022 default via 198.18.0.2 dev mihomo0`。
  **别再用 `ip route | grep 0.0.0.0/1` 判断 TUN 是否生效**（会误判"没劫持"）。
  验证：`ip rule show | grep 9002`、`ip route show table 2022`。
- **DNS 必须用 fake-ip**：redir-host 下 doh.pub/alidns 把境外域名解析成污染 IP（百度段），
  国内 IP 被 route-exclude 旁路出 TUN → 分流/广告全错。已切 `enhanced-mode: fake-ip`
  + `fake-ip-filter`（*.lan/*.local/*.direct/*.localhost/+.push.apple.com）。
  切完 **重启 dnsmasq 清缓存**，否则旧的污染答案还会被服务到 TTL 过期。
- **广告拦截方案换成 GEOSITE**（重要）：mihomo v1.19.35 上 **file 型 rule-provider 匹配失效**
  （`RULE-SET` 永不命中、`size:-1`；旧内核正常）。内联 97k 条 `DOMAIN` 显式规则能匹配但
  RSS ~107MB，232MB 设备**必 OOM**（实测被 oom-kill，total-vm 1.4GB）。
  最终方案：`GEOSITE,category-ads-all,REJECT` + `/etc/mihomo/GeoSite.dat`（4.4MB，
  jsdelivr 下：`https://cdn.jsdelivr.net/gh/MetaCubeX/meta-rules-dat@release/geosite.dat`）。
  实测 **RSS ~58MB、广告域名 000、正常网站 200**。
  `adblock-update.sh` 已重写为只管 GeoSite.dat；`anti-ad.txt` 仅保留作网页显示条数。
- **procd 启动必须带 `GOGC=40 GOMEMLIMIT=80MiB`**（init 脚本里已有）；手动 `nohup` 起
  实例不带这两个变量会被 OOM 杀。排障时优先用 `/etc/init.d/mihomo restart`。
- 25.12 没有 `/etc/init.d/networking`；改 LAN IP 用 `uci commit network` + `ifdown lan; ifup lan`。

### 重建后当前状态

- 网段 `192.168.9.1`，DHCP `.100-.249`，`dhcp_option=6,192.168.9.1`；Mac 无线自动 DHCP 到 `192.168.9.191`。
- WiFi：2.4G `greenzx_2.4G` psk2 ch6/HT20/txpwr27；5G `greenzx_5G` psk2 ch149/HE80/txpwr29。
- mihomo v1.19.35（procd，enable）：TUN+策略路由、fake-ip DNS、出口香港、订阅 5 个启用（Match 停用）。
- 广告拦截 GEOSITE 生效；cron：周一 4:00 备份 / 每天 4:30 广告 / 周一 4:50 CN IP / 每分钟 WAN 看门狗。
- 管理页 `/mihomo/` 200、CGI 正常、面板 `:9090/ui/` 200（install.sh 从 gh-proxy 下到面板并注入版本标签）。

### 本次踩的坑

1. **reboot 丢 overlay**：升级 `sysupgrade -n` 后 overlay 是干净的，重建期间又 reboot 一次直接全丢
   （连 `/etc/mihomo` 都没了）。**重建期间避免重启**；`mihomo-backup` 备份也在 overlay 里，防不了这个，
   重要产物（内核包、proxy/ 脚本）要存本机。
2. **SSH 在 dropbear 未启动时**：经 LuCI「系统→启动项」点 dropbear「启动」即可恢复。
3. **TUN 数据面偶发"没劫持"假象**：多实例抢端口（`address already in use`）时会看到日志混乱、
   路由缺失，先 `pkill -9 -f /usr/bin/mihomo` 清干净再单实例验证。
4. **gen-config.sh 校验时旧实例会被 OOM 杀**（内联 97k 规则时）——看到 `Killed` 属正常，
   校验通过后配置照常落盘。**2026-12-28 已治**：`/etc/init.d/mihomo` 的 `procd_set_param command`
   改为 `sh -c "echo -1000 > /proc/self/oom_score_adj; exec mihomo …"`，运行实例的
   `oom_score_adj=-1000` 永不被杀，校验进程（`mihomo -t`，score=0）才是被挑中的那个。
   （触发场景：周一 04:50 `chinaip-update` → `gen-config.sh` → `mihomo -t`，两个 mihomo 同时在，
   内存见底时内核杀 RSS 大的 = 正在服务的那个。）
5. **下载源实测**（2026-12-22）：`gh-proxy.com` 下 mihomo 内核成功（20.7MB 完整）；
   `ghfast.top`/`ghproxy.net` 截断；`cdn.jsdelivr.net` 下 GeoSite.dat 4.4MB 秒下。

### LuCI 主题：本固件是 lua LuCI，只能用 Argon 1.8.x

- `bleachwrt 25.12.6` 的 LuCI 是**老式 lua 版**（`/www/cgi-bin/luci` 是 lua dispatcher，
  模板在 `/usr/lib/lua/luci/view/`），不是 ucode LuCI。
- **Argon 3.x / 2.4.x 只带 ucode 模板**（`/usr/share/ucode/luci/template/themes/argon/*.ut`），
  装上后 lua 找不到 header 模板会**静默回退 bootstrap**（页面样式没变、不报错）。
- 正确版本：**`luci-theme-argon_1.8.4-20241221_all.ipk`**（v1.8.4 release，425KB，带 lua 视图）。
  下载：`https://gh-proxy.com/https://github.com/jerrykuku/luci-theme-argon/releases/download/v1.8.4/luci-theme-argon_1.8.4-20241221_all.ipk`
- 主题开关：`uci set luci.main.mediaurlbase='/luci-static/argon'` + commit + 重启 uhttpd，
  并清 `/tmp/luci-indexcache*`。验证：登录页引用的应是 `luci-static/argon/css/cascade.css?v=1.8.4`。
- 出厂重置会清掉主题静态文件（`/www/luci-static/argon/` 变空），opkg 记录还在 → 需 `--force-reinstall`。

### RT-AC54U 中继路由（192.168.9.21，独立设备，不属于 360T7 管理范围）

- **用途**：专门给 HP DeskJet 5820 打印机（.172）联网——360T7 →5G WDS→ RT-AC54U →2.4G→ 打印机。
- 华硕 RT-AC54U + Padavan 固件（newifimini-128M），admin/admin，HTTP 管理页。
- WDS：5G ch149（与主路由同信道），空口 -59dBm、702/866Mbps、tx 失败率 ~15.6%；ping 主路由 1ms、0% 丢包，链路健康。
- 打印机 -19dBm 就在旁边；ping 打印机 ~56ms 平均是省电休眠，正常。
- 它是 ARP 代理源：.172/.174/.21 等 IP 都从它的 MAC（02:00:00:01:00:90）应答——排查局域网 ARP 串扰时别误判。

---

## 2026-12-22 追加：fake-ip 把国内旁路打回 111Mbps（已修）

**现象**：代理一开，国内下载只有 **111Mbps**；关代理立刻 **810Mbps**（1000M 线路）。
CPU 负载 0.26、Wi-Fi 链路 80MHz HE 2×2 正常，排除硬件。

**根因是两个问题叠加**：

1. **overlay 丢失重建后 `china_ip_list.txt` 没生成** → `tun.route-exclude-address` 退化成
   只有 `0.0.0.0/32`，等于没有旁路，国内流量全进 TUN；
2. **DNS 改 `fake-ip` 后，旁路机制直接失效**：客户端解析到的是 `198.18.x.x` 假 IP，
   而 `route-exclude-address` 匹配的是**真实目的 IP**，两者永远对不上。

即：`fake-ip` 与 `route-exclude-address` 是**互斥设计**——前者抹掉了真实 IP，后者要靠真实 IP。
流量全进用户态 TUN，MT7981 双核只能扛 ~111Mbps。

**修法（两处，缺一不可）**：

```sh
# ① 恢复国内 IP 旁路表（8766 条，v4+v6）
chinaip-update

# ② gen-config.sh 的 fake-ip-filter 加 geosite:cn（国内域名返真实 IP）
#    dns.fake-ip-filter:
#      - '*.lan'
#      - '+.push.apple.com'
#      - 'geosite:cn'
/etc/mihomo/gen-config.sh && /etc/init.d/mihomo restart
/etc/init.d/dnsmasq restart        # 必须：否则旧 DNS 答案还在缓存里
```

**验证判据**（四条全对才算修好）：

```sh
dig +short @192.168.9.1 www.baidu.com    # 真实 IP / CNAME 链（不能是 198.18.x.x）
dig +short @192.168.9.1 www.google.com   # 198.18.x.x
ip route get 180.101.50.242              # via <WAN网关> dev pppoe-wan        → 旁路
ip route get 1.1.1.1                     # via 198.18.0.2 dev mihomo0 table 2022 → 代理
```

**教训**：

- **升级 / overlay 重建后，先 `chinaip-update` 再开代理**，否则旁路表是空的；
- 改 `enhanced-mode` 或 `fake-ip-filter` 后**必须重启 dnsmasq**，不然"改了没效果"；
- 判断"代理是否生效"不能只看 `ip route | grep 0.0.0.0/1`（新内核用策略路由 table 2022），
  要看 `ip rule show | grep 9002` 和 `ip route get <境外IP>`。

### WDS 最终配置（2026-12-22 回退 5G，当前生效）

**经历**：尝试方案 A（WDS 移到 2.4G 解放 5G）→ 2.4G 信号 -103dBm 太弱、间歇断连 → 回退 5G WDS。

**最终拓扑**：
```
360T7 radio1 (5G ch149/HE80)
├── AP: greenzx_5G（iPhone/Mac/BBtsukueo）
└── WDS: wds_radio0 → RT-AC54U 5G（SSID HP5820_5G，密码 33773316，psk2）

360T7 radio0 (2.4G ch6/HT20)
└── AP: greenzx_2.4G（ESP32）— 纯 AP，无 WDS
```

> ⚠️ **BSSID 别搞反（2026-12-25 实测）**：`e0:ef:02:72:62:16` 是 **360T7 自己的 5G `wlan1` BSSID**
> （2.4G `wlan0` 是 `e0:ef:02:72:62:15`），不是 RT-AC54U。RT-AC54U（Padavan WDS）广播的
> `HP5820_5G` BSSID 是 `00:00:00:00:00:90`（MAC 被清零），它作为 STA 连 360T7 时源 MAC 是
> `02:00:00:01:00:90`（即那个 ARP 代理 MAC）。

**实测**：WDS 信号 -54dBm、780/866Mbps、ping RT-AC54U 0.98ms、ping 打印机 31ms、0% 丢包——稳定。

**教训**：360T7 与 RT-AC54U 距离下 2.4G WDS 信号太弱（-103dBm），5G（-54dBm）反而更好——5G 虽与 AP 同 radio 但信号足够强，WDS 重传可接受。
---

## 2026-12-22 版本存档：固件与 mihomo 内核入库

仓库现在保存**与设备实际运行一致的版本**，换机 / 重刷 / 回滚直接取用，不再依赖外部下载源。

| 产物 | 仓库路径 | sha256（前 8 位） |
|---|---|---|
| 固件 25.12.6 r8458（当前） | `firmware/bleachwrt-mini-20261221-*.bin` | `ab9e0bc5` |
| 固件 R26.12.10（回滚用） | `firmware/bleachwrt-mini-20261210-*.bin` | `d04a660a` |
| mihomo v1.19.35 压缩包 | `proxy/bin/mihomo-linux-arm64-v1.19.35.gz` | `92512b27` |
| mihomo 解压后（= `/usr/bin/mihomo`） | — | `482a2c24` |

完整校验值见根目录 `SHA256SUMS`。

**恢复内核**：

```sh
gzip -dc proxy/bin/mihomo-linux-arm64-v1.19.35.gz > /usr/bin/mihomo
chmod +x /usr/bin/mihomo
/usr/bin/mihomo -v      # 必须是 v1.19.35：v1.19.34 在 6.18.69 上连 -v 都 segfault
```

**核对版本一致性**：

```sh
sha256sum firmware/bleachwrt-mini-20261221-*.bin        # 应为 ab9e0bc5…
ssh root@192.168.9.1 sha256sum /usr/bin/mihomo           # 应为 482a2c24…
ssh root@192.168.9.1 'cat /etc/openwrt_release | grep DISTRIB_RELEASE'  # 25.12.6
```

> 注：`.gitignore` 原本排除 `mihomo-v*-arm64.gz`，2026-12-22 起改为入库，保证"仓库版本 = 设备版本"。

---

## 2026-12-25 全网体检：出口节点 + overlay 清理 + IPv6 NAT 前缀

**背景**：固件已升到 **25.12.7**（内核 6.18.69 不变）；管理端已从 Mac mini 换成 **ThinkPad P50**
（`wlp4s0` = Intel 8260 2x2 ac，`iwlwifi`，`192.168.9.101`，DHCP）。skill `360t7-network` 里的
`wlx90de80dc3931` / BCM4331 是旧记录。

### 体检结论（6 项全过，只有代理出口有问题）

- WAN `110.177.144.95`、IPv6 双前缀（`240e:324:603:71b0::/64` + `240e:325:75d:b000::/56`）、BBR、fullcone ✅
- DNS 链 `noresolv=1` + `127.0.0.1#1053`、`ip rule 9002`、china_ip_list 8766 行、fake-ip + `geosite:cn` ✅
- 旁路：国内 → pppoe-wan，境外 → `mihomo0 table 2022` ✅；广告域 `000` ✅
- 5G：ch149/HE80/29dBm；本机 -62dBm、`702 Mbit/s VHT-MCS8 2SS`、重传 3%；iPhone 1200.9 Mbit ✅
- 2.4G：ch6/HT20/27dBm，**当前无客户端**（打印机走 RT-AC54U 5G 桥），邻频 -96dBm 以下很干净 ✅
- 国内吞吐：路由器本机单流 **26–59 MB/s（≈210–470 Mbps）**，符合 `docs/perf/` 的 Wi-Fi 天花板结论

### 修的三个问题

1. **代理出口钉在「台湾」（425ms）** → Google 3.5s、5 次里 2 次超时。各节点实测延迟：
   新加坡 **85ms**、sub-Match 161、日本 167、台湾 425、sub-freesocks1 457、美国 685、香港/vyy 超时。
   已 `PUT /proxies/Proxy {"name":"新加坡"}`，出口 `34.126.84.177`（GCP SG）；
   Google 变 **0.69–1.23s、0 超时**。代理吞吐仍只有 1–2.5 MB/s ≈ 8–20 Mbps（免费机场上限，见 `docs/perf/`）。
   > 免费机场节点日间波动极大：**境外慢先看当前出口节点，别怀疑无线/线路**。
2. **`/etc/mihomo/GeoIP.dat`（16MB）是废弃残留**（v1.19 用 `geoip.metadb`；该文件是 09:44 一次
   restore 带回来的）。已删除，overlay 从 **85%（剩 7MB）降到 79%（剩 10MB）**，可用内存 27→38MB。
   ⚠️ 别再往 `/tmp` 里挪——**`/tmp` 是 tmpfs（内存盘）**，16MB 直接吃掉 RAM。
   已固化为脚本行为（2026-12-25，均已实测）：`install.sh` 第 1 步、`mihomo-backup restore` 解压后、
   `upgrade-check`（含 `--check` 只告警）都会 `rm -f /etc/mihomo/GeoIP.dat`；
   `mihomo-backup` 的默认与 `--full` 两种排除表都加了 `etc/mihomo/GeoIP.dat`，**新备份不再包含它**
   （所以旧备份 restore 才需要解压后兜底删一次）。
3. **IPv6 NAT 前缀写死且已过期**：`/etc/firewall.user` 写的是 `fd67:43a5:d2cc::/48`，实际 ULA 是
   `fd42:89cf:7ac5::/48` → ULA 侧 IPv6 出网不通（`240e` 全球地址正常所以平时无感）。已改正；
   `proxy/install.sh` 第 8 步改为**从 `uci get network.globals.ula_prefix` 取前缀**并在不符时重写。
   ⚠️ `firewall reload` 不会自己纠正旧规则，改完要手动 `ip6tables -t nat -D` 旧行。

### 不是问题（别误判）

- **今天 14:34–14:35 mihomo 被 OOM 杀 3 次**：根因已记在 `docs/perf/2026-12-25-proxy-perf.md`
  §5——`sysupgrade -b` 的 33MB 备份留在 `/tmp`（tmpfs）把可用内存吃到 10MB，**测试自伤**，
  清理后 30 分钟 0 OOM。**GOMEMLIMIT 保持 80MiB**（调到 120 无收益，调到 60 也没必要，已回滚）。
  看到 OOM 先查 `/tmp` 有没有大文件。
- 本机 17:01–17:02 连续 3 次 `AP-STA-DISCONNECTED` → 立刻 `associated`（无 reason 码）= 客户端
  NetworkManager 侧行为，不是 AP 问题。

---

## 2026-12-28 收尾：Apple 直连 + 关 dns.ipv6 + 关 LAN IPv6 + OOM 防护

**背景**：排查 iPhone XR（`.241`）和 iPhone SE2（`.205`）的「公众号/贴图慢」时改的四件事，
加上上午 OOM 的修复。规则/配置改动都在 `proxy/gen-config.sh` 或 uci 里，重启后保留。

### 已改（按时间顺序）

1. **Apple 域名强制直连**（`proxy/gen-config.sh` 加 10 条 `DOMAIN-SUFFIX … DIRECT`：
   apple.com / icloud.com / mzstatic.com / cdn-apple.com / aaplimg.com / itunes.com /
   me.com / icloud-content.com / apple-cloudkit.com / appstore.com）。
   此前 `push.apple.com` / `gateway.icloud.com` / `mask.icloud.com` 全落到 `MATCH,Proxy`
   走免费机场（20–30Mbps、RTT ~100ms）。验证：`www.apple.com` → `DomainSuffix` → `DIRECT`（0.06s）。
2. **`dns.ipv6: false`**（`gen-config.sh` 的 `dns:` 段）：境外 IPv6 不通、iOS 又 v6 优先，
   每个新连接先试 v6 超时再回落 v4。关掉后 `dig AAAA @192.168.9.1` 返回空。
   改完要 `gen-config.sh` + `mihomo restart` + **`dnsmasq restart`**（清缓存）。
3. **运行中的 mihomo 设 `oom_score_adj=-1000`**（`proxy/mihomo.init`）：procd 不支持该参数，
   所以 `command` 用 `sh -c "echo -1000 > /proc/self/oom_score_adj; exec mihomo …"`。
   触发场景：周一 04:50 `chinaip-update` → `gen-config.sh` → `mihomo -t` 起第二个 mihomo，
   内存见底时内核杀 RSS 大的（正在服务的实例）。改后运行实例 score=-1000、校验进程 score=0。
4. **LAN IPv6 关闭**（uci，**不是** mihomo 配置）：

```sh
uci set dhcp.lan.ra='disabled'
uci set dhcp.lan.dhcpv6='disabled'
uci set dhcp.lan.ndp='disabled'
uci commit dhcp && /etc/init.d/odhcpd restart
```

   - 原因：`dns.ipv6: false` 只在代理开着时生效；**代理一关 AAAA 就回来**（今天实测），
     境外 v6 又不通。关掉 LAN RA/DHCPv6/NDP 后客户端不再拿 v6 地址。
   - 代价：国内 IPv6（baidu 等）也没了。
   - ⚠️ 客户端**已拿到的** v6 地址要等租期到期才消失（笔记本 240e 约 46 分钟、ULA 约 12 小时）；
     想立刻清：`sudo ip -6 addr flush dev wlp4s0` / 手机重连 Wi-Fi。
   - 回退：三项改回 `server` + `commit` + `odhcpd restart`。
5. **删除 WAN6 接口**（`uci delete network.wan6` + `uci del_list firewall.@zone[1].network='wan6'`
   + commit + firewall reload）：`wan6`（dhcpv6 on `wan`）一直是 `autostart=false / up=false` 的闲置接口，
   LuCI 里那行「运行时间 0h 0m 0s」就是它（206GB/14.77GB 计数是 wan 设备的，不是它的）。
   路由器自己的 v6 地址/默认路由来自 `network.wan.ipv6='auto'`（PPPoE 的 IPv6CP），**与 wan6 无关**；
   删后核对：pppoe-wan 仍是 `240e:324:603:71b0:e2ef:254:6272:6214/64`、两条 v6 默认路由都在、
   v4/代理正常。**随后把 `network.wan.ipv6` 由 `auto` 改为 `0`（禁用）**，彻底不碰 IPv6：
   改后 `ip -6 addr show pppoe-wan` 只剩 `fe80::…`、`ip -6 route show default` 为空，
   v4 默认路由/代理/DNS 全部正常（`network reload` 会让 pppoe 重连一次）。

### 排查结论（iPhone SE2 `.205` 公众号慢，2026-12-28 晚）

- 路由器 → 微信 CDN 全程正常（`mp.weixin.qq.com` TLS 0.19–0.28s、`mmbiz.qpic.cn` 0.17–0.23s）；
  手机全程 IPv4（v6 连接 0 条）、代理当时是关的 → 与代理/IPv6 无关。
- 真正原因：**远端信号 -63 ~ -69 dBm 时重传 12–42%**（信号 > -62 时只有 3.9%）。
  放桌上（无壳不握持）重测：整体重传 6.5% → 3.0%，-56~-60 dBm 段 0.1–1.1%。
- 路由器测到的是**手机上行**（iPhone 发射弱），笔记本同样不对称（路由看 -72 / 它看路由 -58）。
- 远端 2.4G 更差（iPad -88 dBm），别指望切 2.4G 解决。

---

## 2026-12-30 测速失败修复：机场节点挡 speed.cloudflare.com（test.url 定制）

**现象**：管理页「测速 / 诊断出口」返回「✗ 测速失败（下载超时或节点不可用）」。

**根因**：测速默认走 `https://speed.cloudflare.com/__down`（CGI `read_test_urls` 的 speed_url 默认值）。
当前出口（Match/新加坡 SG 02）到该主机的 TLS 握手被机场节点切断（`curl -v`：CONNECT 200 后
`SSL routines::unexpected eof while reading`），`?bytes=` 下载 code=000。而 `www.google.com` /
`www.cloudflare.com` / `www.baidu.com` 走 7890 都 200——只挂测速 CDN，不是网络问题。

**排查方法**：`curl -v -x http://127.0.0.1:7890 "https://speed.cloudflare.com/__down?bytes=1000000"`
看是否 CONNECT 后 TLS 断；再逐个试候选境外下载 URL，挑一个 code=200 的写入 `/etc/mihomo/test.url` 第 2 行。

**实测可达性（该出口）**：jsdelivr（`cdn.jsdelivr.net`，8.5MB 完整 200）通；
hetzner/ovh/cachefly/tele2/hinet 全 000——该机场节点境外下载限速 ~8Mbps，仅部分 CDN 通。

**修复**：

```sh
printf '%s\n' "http://www.gstatic.com/generate_204" \
  "https://cdn.jsdelivr.net/gh/MetaCubeX/meta-rules-dat@release/geoip.metadb" \
  > /etc/mihomo/test.url
```

第 1 行延迟端点（gstatic 204，保持），第 2 行测速下载端点（换当前出口可达）。`test.url` 在
`/etc/mihomo/`，sysupgrade 保留。

**验证**：`?speed=1` → `{"ok":true,"node":"🇸🇬新加坡SG 02","mbps":9.4}`；`?speedtest=1` → 返回 current+bps+groups。

**教训**：测速失败先看**当前出口到测速 CDN 是否可达**，别先怀疑 CGI/锁。机场节点境外下载限速
且挑 CDN，`speed.cloudflare.com` 不是总能通；换出口/机场后测速又失败时，改 `test.url` 第 2 行为
当前可达端点（找法：`curl -x 127.0.0.1:7890` 逐个试候选）。
