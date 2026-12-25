# 代理 + 广告拦截（mihomo TUN 模式，带网页管理）

在一台 **OpenWrt 24.10 / aarch64** 路由器上，用 **mihomo（Clash.Meta）** 做透明代理，
同时用同一份规则做 DNS 级广告拦截，并自带一个**中文网页管理界面**（增删订阅、切换出口、改密钥）。

> 本目录是 [360t7](../README.md) 项目的主线部分：在同一套网络里加「出国 + 去广告」，
> 并顺带承担固件升级前后的备份/自检脚本。
> 全部脚本均已在 360T7（MT7981，128MB flash / 256MB RAM）实机验证。

---

## 1. 为什么不用 Nikki / OpenClash

| 方案 | 能否装 | 原因 |
|---|---|---|
| **Nikki**（mihomo + LuCI） | ❌ | 依赖 `firewall4`（nft 表 `inet fw4`）。本固件是**老 iptables firewall**，会报 `list table inet fw4: No such file or directory`；feed 里也没有 `firewall4`，强装等于替换防火墙后端 |
| OpenClash | ⚠️ | 依赖 bash/大量组件，overlay 吃紧的机器上风险高 |
| **本方案** | ✅ | **纯 TUN 模式**，不需要 fw4 / nft tproxy；一个二进制 + 几个脚本，总共约 60MB（UBIFS 压缩后约占 30MB） |

资源实测：`mihomo` 常驻内存约 30–50MB，overlay 安装后剩余约 10–15MB。

---

## 2. 架构

```
LAN 客户端
   │  DNS :53
   ▼
dnsmasq ──上游──► mihomo DNS 127.0.0.1:1053（fake-ip + fake-ip-filter 含 geosite:cn）
   │                    │
   │                    └── DoH: 223.5.5.5 / doh.pub
   ▼
路由/转发 ──► TUN (mihomo0) ──► 规则分流
                                 ├─ RULE-SET,adblock → REJECT（拦广告）
                                 ├─ 内网网段 → DIRECT
                                 ├─ GEOIP,CN → DIRECT
                                 └─ 其余 → Proxy（地区组 / Auto / DIRECT）
```

- 出口切换走 `PUT /proxies/Proxy`，**即时生效、不重启**；
- `profile.store-selected: true`：手动选的节点/分组**重启后保留**。

---

## 3. 文件说明

| 文件 | 部署位置 | 作用 |
|---|---|---|
| `gen-config.sh` | `/etc/mihomo/gen-config.sh` | 由订阅列表生成 `config.yaml`（含分组/规则），生成前用 `mihomo -t` 校验 |
| `regions.conf` | `/etc/mihomo/regions.conf` | 地区分组定义，格式 `显示名|节点名正则` |
| `mihomo.init` | `/etc/init.d/mihomo` | procd 自启（respawn）；启动后等 DNS 就绪再切 |
| `dns-chain.sh` | `/usr/lib/mihomo/dns-chain.sh` | DNS 链（`noresolv`/`server=1053`）切换的**唯一实现**，init 与 switch 共用 |
| `mirror.sh` | `/usr/lib/mihomo/mirror.sh` | GitHub 下载镜像策略（jsDelivr/gh-proxy），`install.sh` 与 `fetch-mihomo.sh` 共用 |
| `dns-chain-selftest.sh` | （本地执行） | `dns-chain.sh` 单元自测（桩替换 uci/netstat，输出 PASS/FAIL） |
| `adblock-update.sh` | `/usr/sbin/adblock-update` | 下载 anti-AD → 转纯域名 → 热重载 |
| `mihomo-backup.sh` | `/usr/sbin/mihomo-backup` | 备份/恢复/轮转（保留 7 份，内容去重） |
| `www/mihomo/index.html` | `/www/mihomo/index.html` | 中文管理页（订阅增删、停启、出口切换、密钥） |
| `www/cgi-bin/mihomo-sub` | `/www/cgi-bin/mihomo-sub` | 管理页后端（CGI） |
| `luci/controller/mihomo_ui.lua` | `/usr/lib/lua/luci/controller/` | 把管理页挂进 LuCI 菜单：服务 → 代理管理 |
| `luci/view/mihomo_ui.htm` | `/usr/lib/lua/luci/view/` | LuCI 内嵌 iframe 视图 |
| `install.sh` | （本地执行） | 一键部署以上全部内容 |
| `wan-watchdog.sh` | `/usr/bin/wan-watchdog.sh` | WAN 断网自愈（cron 每分钟）+ syslog 快照到 overlay |
| `apply-ui-patch.sh` | `/usr/sbin/apply-ui-patch.sh` | （可选/旧版）修补 metacubexd JS；新版登录已由 `connect.html` 处理 |

> DNS 链切换逻辑集中在 `dns-chain.sh`（由 `mihomo.init` 与 `mihomo-switch` 共同 `source`）。
> 原则：只有 mihomo 的 `127.0.0.1#1053` 真正监听后才把 dnsmasq 指过去，否则回退系统 DNS，避免断网。

---

## 4. 安装内核

推荐直接用仓库内的 `fetch-mihomo.sh`：**jsDelivr 优先、raw.githubusercontent 兜底**，
下载后强制校验 sha256 再安装，适合国内网络（raw GitHub 常被 reset / 超时）。

```sh
# 在路由器上跑（需联网）：
sh fetch-mihomo.sh            # 下载 -> 校验 -> 安装 /usr/bin/mihomo -> 重启服务
sh fetch-mihomo.sh --check    # 只校验已安装内核是否完整（升级后先跑这个）

# 镜像直达（jsDelivr 走的是同一份 GitHub 文件，国内通常可达）：
#   https://cdn.jsdelivr.net/gh/zseagate/360t7@master/proxy/bin/mihomo-linux-arm64-v1.19.35.gz
```

手动方式（镜像不通时的备用；⚠️ 必须先停 mihomo，见坑 12）：

```sh
ssh root@192.168.9.1 'curl -sL -o /tmp/mihomo.gz \
  https://ghfast.top/https://github.com/MetaCubeX/mihomo/releases/download/v1.19.35/mihomo-linux-arm64-v1.19.35.gz'

ssh root@192.168.9.1 'gzip -t /tmp/mihomo.gz && \
  /etc/init.d/mihomo stop && \
  gunzip -c /tmp/mihomo.gz > /usr/bin/mihomo && chmod 755 /usr/bin/mihomo && \
  /usr/bin/mihomo -v && /etc/init.d/mihomo start'
```

当前内核版本：**v1.19.35**（arm64，Mihomo Meta）。仓库内镜像的 gz sha256 =
`92512b27…`，解压后二进制 sha256 = `482a2c24…`（`SHA256SUMS` 里也有）。

> 升级后若 `mihomo -v` 段错误（升级写坏内核），`fetch-mihomo.sh` 会按镜像重新拉取并校验修复。

需要 `kmod-tun`，确认 `/dev/net/tun` 存在：

```sh
ls -l /dev/net/tun || opkg install kmod-tun
```

## 5. 一键部署

```sh
# 先把本目录拷到路由器
scp -r proxy root@192.168.9.1:/tmp/
ssh root@192.168.9.1 'sh /tmp/proxy/install.sh --self-test --dry-run'  # 自测 + 预览
ssh root@192.168.9.1 'sh /tmp/proxy/install.sh --self-test'            # 自测 + 部署
```

`install.sh` 会做这些事（可重复执行）：

1. 检查内核 / `/dev/net/tun` / overlay 余量；
2. 安装脚本、页面、LuCI 菜单、看门狗、镜像/自测脚本（`apply-ui-patch` 仅旧版手动用）；
3. 生成 secret（已存在则保留）；
4. 生成初始配置（此时无订阅，全部直连）；
5. 显式下发 DHCP option 6（客户端 DNS = 路由器 LAN IP，自动从 `network.lan.ipaddr` 推导）；
   DNS 链（`noresolv=1` + `server=127.0.0.1#1053`）**不在此设置**——由 `mihomo.init` 启动后
   确认 1053 就绪再切，未就绪回退系统 DNS（见 `dns-chain.sh`，**`add_list` 见坑 2**）；
6. `mihomo0` 加入 LAN 防火区域（**代理开/关都不可删**，清理服务时 NEVER 动 `firewall.@zone[0].device` 里的 mihomo0）；
7. 写 `/etc/sysupgrade.conf` 保留清单；
8. **IPv6 NAT**：fw3 不自动生成 masq_i6，手动写 `/etc/firewall.user` 的 `ip6tables` 规则（见坑 14）；
9. **BBR 拥塞控制**：`turboacc.config.bbr_cca=1`（turboacc init 读此键，开机自启即启用）+
   `/etc/sysctl.d/99-bbr.conf` 兜底固化（并写入 sysupgrade.conf 保留清单，否则下次升级丢失）。
   注意：本内核不支持运行时改 qdisc（写 `fq` 静默失败），`fq_codel` 下 BBR 照常工作；
10. **清理固件自带服务**：统一由 `purge-bundled` 处理（PassWall/OAF/DDNS/DDNSTO/UPnP/
    ZeroTier/SmartDNS/ttyd/mwan3/haproxy 等，含 LuCI/配置/防火墙残留），并部署升级后自动清理
    （`purge-bundled` + `bleachwrt-postupgrade`）；
11. 启动服务；
12. **部署 metacubexd 节点面板**（`:9090/ui/`，已有则跳过）：镜像下载 compressed-dist.tgz →
    解压到 `/etc/mihomo/ui` → 放 `connect.html` 免登录页 → 注入版本标签 → 重启 mihomo
    （免登录由 `connect.html` 写 localStorage 端点完成）。下载失败不阻断安装，可稍后手动补装；
13. 首次拉取广告规则；
14. 加 cron（每周一 4:00 备份 KEEP=7、每天 4:30 更新广告规则、每周一 4:50 更新 CN IP、每分钟 WAN 看门狗）；删固件自带 coremark cron。

---

## 6. 日常使用

| 用途 | 入口 |
|---|---|
| 订阅管理（增删/停启/切出口/编辑 URL） | `http://<路由器IP>/mihomo/`，或 LuCI **服务 → 代理管理** |
| 节点面板（切具体节点、看延迟） | `http://<路由器IP>:9090/ui/`，密钥见 `cat /etc/mihomo/.secret` |
| 运行状态/出口验证/规则命中/备份 | 管理页「运行状态」「规则命中统计」「备份」卡片 |
| 广告规则状态 | `adblock-update --status` |
| 代理总开关 | 管理页顶部「代理总开关」：一键启停 mihomo，**同时切换 DNS 链路** |
| 备份 / 恢复 | `mihomo-backup` / `mihomo-backup restore <文件>` |

### 连接管理 / 分流验证 / 日志（2026-12-03 上线）

- **连接管理卡片**：`GET /connections` 实时活跃连接（最多 50 条），显示域名/来源/出口/命中规则，
  可单条关闭或全部关闭；顶部显示连接总数与累计上下行流量；
- **分流验证**：输入域名，分别经代理（7890）和直连测试，对比 HTTP 状态码与延迟——
  判断该域名走没走代理、是否可达；
- **日志查看器**：最近 30 条 mihomo 日志（`logread | grep mihomo`），按 error/warning 着色。

### 节点详情 / 地区管理 / TUN 信息 / 全局模式（2026-12-03 上线）

- **节点详情**：延迟列表点节点名展开——类型（vmess/vless/…）、服务器、端口、传输、加密、UDP/TLS；
- **地区管理**：页面增删地区分组（`regions.conf`），添加后自动触发生成配置；
- **TUN/GeoIP 信息**：国内旁路 IP 段条数（7456）、GeoIP 数据库大小与更新时间；
- **全局模式**：rule（规则分流）/ global（全局代理）一键切换（direct 由出口卡片的 DIRECT 按钮覆盖，避免两个入口做同一件事）。

### 运行状态 / 出口验证 / 规则命中（2026-12-03 上线）

- **运行状态卡片**：内核版本（升级后确认是否生效）、mihomo 内存占用（设备 256MB，
  历史上 OOM 杀过 7 次，此指标最重要）、运行时长、DNS 链路验证（dnsmasq 上游是否指对）；
- **出口 IP 验证**：一键查当前出口 IP/属地。注意 TUN auto-route 会捕获路由器本机流量，
  代理开着时「直连」不适用（只显示代理出口）；代理关闭时显示真实直连出口；
- **规则命中统计**：`GET /rules` 的 `extra.hitCount`，adblock 命中 = 实际拦下的广告请求
  （连接级拦截的直观证据），每 60 秒自动刷新，也可手动点「刷新」按钮；
- **钉死节点**：延迟列表每行「钉死」按钮 = 设为全局出口并记住（`store-selected`，重启保留），
  风控敏感场景不用再去面板。

### 订阅编辑 / 测试端点 / 备份（2026-12-03 上线）

- **订阅 URL 原地编辑**：订阅列表每行「编辑」按钮，不再删了重加；
- **订阅详情**：每个订阅下方显示 `更新 ｜ 下次 ｜ 已用 X / 总量（百分比） ｜ 剩余 Y ｜ 到期 日期（N 天） ｜ 节点数`，
  数据来自机场响应头 `subscription-userinfo`（`curl -L` 跟随 301 才有；结果缓存 10 分钟，
  首次打开约 6-7 秒、之后约 0.5 秒；增删改订阅会清缓存）；
- **测试端点可配置**：`/etc/mihomo/test.url` 两行（延迟测试 URL / 下载测速 URL base），
  页面可直接改——机场抽风时测试目标本身不通可换端点（默认 gstatic / cloudflare）；
- **备份入口**：「立即备份」按钮调 `mihomo-backup`，下方列出最近 5 份备份及大小；
  每行可**下载**（`.tgz` 直接存到电脑）、**恢复**（后台执行，约 10-20 秒，代理与 DNS 短暂重启）
  和删除。恢复前自动生成 `pre-restore` 撤销点，且不会把管理页 UI 回退成备份里的旧版本。

### 节点延迟 / 下载测速（网页管理页）

管理页「节点延迟 / 下载测速」卡片：

- **测全部节点延迟**：调用 mihomo `/group/Proxy/delay`（测试 URL 读 `/etc/mihomo/test.url`），
  按毫秒排序显示，支持过滤框；
- **测速**：临时把 `Proxy` 组切到目标节点，经 `127.0.0.1:7890` 下载 3 MB
  （`speed.cloudflare.com`），测完自动恢复原节点；测速期间全屋流量会短暂走该节点；
- **测当前出口下载**：不切换节点，直接测当前出口；
- 结果受节点带宽和路由器 CPU 共同限制，TUN/加解密会拉低数值，属正常。

后端接口：

```
GET /cgi-bin/mihomo-sub?delay=1
GET /cgi-bin/mihomo-sub?speed=1[&node=<节点名>][&bytes=N]
```

### 节点面板（metacubexd，install.sh 第 12 步自动装）

管理页顶部有"打开面板（自动登录）"，也支持单独访问 `:9090/ui/`。`install.sh` 会自动装：
镜像下载 compressed-dist.tgz（gh-proxy.com / ghproxy.net 兜底，路由器直连 GitHub 不通）→ 解压
到 `/etc/mihomo/ui` → 放 `connect.html`（写入 localStorage 端点，实现免登录）→ 注入版本标签 → 重启 mihomo。
已有面板则整步跳过；下载失败不阻断安装，可手动补装：

```sh
cd /tmp && \
curl -sL -o mcd.tgz https://gh-proxy.com/https://github.com/MetaCubeX/metacubexd/releases/latest/download/compressed-dist.tgz && \
gzip -t mcd.tgz && mkdir -p /etc/mihomo/ui && tar xzf mcd.tgz -C /etc/mihomo/ui && \
cp <仓库>/proxy/panel-connect.html /etc/mihomo/ui/connect.html && \
/etc/init.d/mihomo restart
```

`config.yaml` 里的 `external-ui: ui` 已指向该目录，重启后访问 `http://<路由器IP>:9090/ui/`。

面板版本标签（`proxy/panel-version-tag.html`，install.sh 自动注入到 `index.html` 的 `</body>` 前）：
重启核心下方版本号前会显示「代理引擎」（内核）/「网页界面」（面板）标签。**改后需硬刷新**
（面板有 service worker 缓存）；匹配已跳过 `script/style` 内文本（防误扫 config 里的版本号）。

**免手填登录**：`connect.html`（install.sh 从 `proxy/panel-connect.html` 复制过去），
管理页的「打开面板」链接会自动带上后端地址和 secret 指向它：

```
http://<IP>:9090/ui/connect.html?url=http://<IP>:9090&secret=<secret>
```

它会写入 metacubexd 的 `localStorage`（`endpointList` + `selectedEndpoint`）再跳到面板，
**不需要手填**。

⚠️ 两个坑：

1. `endpointList` 里每个端点的 `id` **必须是 UUID v4**（`xxxxxxxx-xxxx-4xxx-yxxx-...`），
   用 `ep-xxx` 这类自定义 id 会被面板忽略，表现为一直停在连接页；
2. metacubexd 的 `index.html` 有 service worker 缓存，改完页面记得硬刷新。

### 代理总开关（停用/开启）

```
mihomo-switch on       # 启动 mihomo + dnsmasq 上游指回 127.0.0.1#1053
mihomo-switch off      # 停 mihomo + dnsmasq 上游改回运营商（否则全屋断 DNS）
mihomo-switch status   # on/off
mihomo-switch toggle
```

- 状态记在 `/etc/mihomo/disabled`，开机时 `/etc/init.d/mihomo` 会据此跳过启动；
- 双机互斥：仅当存在 `/etc/mihomo/peer-check` 标记时才探测对端 `:9090`（单路由默认关闭，
  `on` 不额外等 3 秒；将来恢复双机时两台各 `touch /etc/mihomo/peer-check` 即可）；
- 关闭后全屋走直连、广告拦截同时失效（拦截规则在 mihomo 里）；
- 管理页顶部「代理总开关」按钮就是调它，关闭时代理相关按钮自动置灰。

### 出口策略：为什么不默认「自动最快」

`Auto` 是**跨地区**测速，出口 IP 会在香港/美国/日本之间来回跳——这是银行、支付、流媒体风控最敏感的特征。
所以默认锁定**单一地区组**（如「香港」），只在该地区内换节点，**出口国家不变**：

```
Proxy（默认 = 第一个可用地区组）
├─ 香港 / 台湾 / 日本 / 新加坡 / 美国 / 韩国 / 英国 / 德国 / 马来西亚 / 荷兰
├─ Auto      （跨地区最快，仅备选）
├─ DIRECT    （全部直连 = 临时关停代理）
└─ sub-<订阅名>
```

地区组 = `url-test` + `filter` 正则 + `use` 全部 provider，`tolerance: 80` 避免无谓切换。
想只走某个节点，直接在面板里点它（会持久化）。

地区表可改 `regions.conf`，格式 `显示名|节点名正则`，改完：

```sh
/etc/mihomo/gen-config.sh && /etc/init.d/mihomo restart
```

订阅缓存里没有该地区节点时，会自动跳过、不生成空分组。

---

### 国内直连旁路（提速，2026-11-12 上线）

**现象**：代理开时国内 Speedtest 只有 ~136Mbps，关掉代理立刻 476~481Mbps。

**根因**：mihomo TUN 模式把**所有**流量（含 GEOIP,CN→DIRECT 的国内直连）都灌进 `mihomo0`
虚拟网卡，每包走一遍用户态再回灌 WAN。不是 CPU 瓶颈（负载 10%）、也不是 tun 数据栈
（`stack: mixed→system` 无效），就是 TUN 数据路径开销，把国内速度锁在 ~136Mbps。

**修法**：`tun.route-exclude-address`——中国 IP 段**不送进 TUN，直接走 WAN**：

```yaml
tun:
  enable: true
  stack: system
  auto-route: true
  route-exclude-address:
    - '1.0.1.0/24'
    # ... 7456 条中国 IP 段，由 gen-config.sh 从 /etc/mihomo/china_ip_list.txt 生成
```

- 列表来源：`17mon/china_ip_list`（jsdelivr / ghfast / raw 三源兜底）；
- 效果：国内 Speedtest **132 → 481Mbps**（=线路满速，代理仍开），境外仍走代理（出口已验证）；
- 代价：国内连接不再经 mihomo，**国内域名的 adblock REJECT 不生效**（国内广告少，可接受）；
- 生成逻辑在 `gen-config.sh`（`route-exclude-address` 从列表逐行输出），重启 mihomo 生效。

**定期更新列表**（`chinaip-update.sh`，cron 每周一 04:50）：

```sh
chinaip-update             # 下载→合并(v4+v6)→校验→落盘→重生成 config→重启 mihomo
chinaip-update --check     # 只测 v4/v6 源可用性
chinaip-update --status    # 当前条数与上次结果
```

- 合并写盘（`china_ip_list.txt` 同时含 IPv4+IPv6），内容无变化时**跳过不重启**；
- 结果写 `/etc/mihomo/chinaip.state`（`时间|状态|条数|来源|说明`）；
- `china_ip_list.txt`、`chinaip-update.sh` 均已加入 `/etc/sysupgrade.conf` 保留清单。

> ⚠️ v4 段来自 `17mon/china_ip_list`，v6 段来自 `gaoyifan/china-operator-ip/china6.txt`；两段独立下载、合并去重后写入。

> ⚠️ 改完信道/带宽不需要重跑此表；只有当国内 IP 段变化（运营商新增段）时才需要更新。

### ⚠️ 与 fake-ip 的冲突（2026-12-22 踩到，国内掉到 111Mbps）

国内旁路**只在 redir-host 下天然生效**。一旦 DNS 改成 `fake-ip`，客户端拿到的是
`198.18.x.x` 假 IP，而 `route-exclude-address` 匹配的是**真实目的 IP**，于是：

```
fake-ip  → 客户端只连 198.18.x.x → 永远命中不了中国 IP 段 → 全部流量进 TUN → 111Mbps
```

对比：关代理 810Mbps，开代理 111Mbps，差 7 倍，而 CPU 负载只有 0.26。

**修法**：给 `fake-ip-filter` 加 `geosite:cn`，让国内域名解析出**真实 IP**，旁路才命中：

```yaml
dns:
  enhanced-mode: fake-ip
  fake-ip-filter:
    - '*.lan'
    - '+.push.apple.com'
    - 'geosite:cn'      # ← 必需：国内域名返回真实 IP，否则 route-exclude-address 形同虚设
```

**验证**（改完 `gen-config.sh` → 重启 mihomo → `dnsmasq restart` 清缓存）：

```sh
dig +short @192.168.9.1 www.baidu.com    # 真实 IP / CNAME 链，不能是 198.18.x.x
dig +short @192.168.9.1 www.google.com   # 198.18.x.x（假 IP）
ip route get 180.101.50.242              # via <WAN网关> dev pppoe-wan     → 旁路
ip route get 1.1.1.1                     # via 198.18.0.2 dev mihomo0 table 2022 → 进代理
```

**另外两个连带坑**：

1. `china_ip_list.txt` 不存在时，`route-exclude-address` 会退化成 `0.0.0.0/32`（等于没有）。
   固件升级 / overlay 丢失重建后，**先跑一次 `chinaip-update`** 再开代理；
2. 改完 DNS 必须**重启 dnsmasq**，否则旧答案还在缓存里，看着像"没生效"。

---

## 7. 广告拦截

**自动更新**：cron 每天 4:30 执行 `adblock-update`（`/etc/crontabs/root`），流程是
「多源下载 → 转纯域名 → 校验 → 落盘 → 热重载」：

| 步骤 | 说明 |
|---|---|
| 源降级 | `cdn.jsdelivr.net` → `anti-ad.net` → `ghfast.top` 反代 |
| 转换 | easylist 的 `||domain^` → 纯域名（`behavior: domain` + `format: text`） |
| 安全阀 | 少于 5 万条视为下载不完整，**保留旧规则**；内容一致则跳过不写盘 |
| 生效 | `PUT /configs?force=true` 热重载，失败回退 `restart` |
| 留痕 | 结果写入 `/etc/mihomo/rules/adblock.state`（时间\|状态\|条数\|来源\|说明） |

**网页控制**：`http://<路由器IP>/mihomo/` 的「广告拦截」卡片（LuCI 里同样能看到）：

- 显示：启用状态、规则条数、文件更新时间、cron 计划、最近一次运行结果与来源；
- `关闭/开启广告拦截`：写 `/etc/mihomo/adblock.enabled`（1/0）→ 重新生成配置并重启，
  关闭后 `config.yaml` 里连 `rule-providers` 与 `RULE-SET` 一起移除；
- `立即更新规则`：后台跑 `adblock-update`，页面自动轮询（`running=1` 时每 4 秒刷新），
  并发触发会被拒绝（`已有更新任务在跑`）。

命令行等价操作：

```sh
adblock-update            # 立即更新
adblock-update --status   # 看条数/最近运行
echo 0 > /etc/mihomo/adblock.enabled   # 关闭拦截
/etc/mihomo/gen-config.sh && /etc/init.d/mihomo restart
```

⚠️ **REJECT 是连接级拦截，不是 DNS 拦截**：域名照样能解析出 IP，但连接被瞬间拒绝。
所以别用 `nslookup` 判断是否生效（会误判），用 `curl` 看 `code=000` 或直接开浏览器。

---

## 8. 备份与持久化

`mihomo-backup` 默认只备份"配置类"内容（约 0.9MB）：

```sh
mihomo-backup              # 备份到 /root/mihomo-backup-YYYYmmdd-HHMMSS.tgz
mihomo-backup --full       # 额外含面板静态文件 + GeoSite.dat
mihomo-backup --with-core  # 额外含内核（+20MB，空间紧张别用）
mihomo-backup list|restore|clean
```

- 保留最近 5 份，**内容一致自动跳过**（省 flash）。备份**排除机场缓存 `providers/`**——
  mihomo 每小时会重写该目录（即使订阅内容没变），不排除的话每天都会生成新备份、去重形同虚设；
- 恢复前会自动把现场另存为 `pre-restore-*.tgz`；恢复会**保留当前管理页**（旧备份里的旧 UI 不会覆盖回去）；
  现网恢复保留现有机场缓存，换新机恢复则 mihomo 启动后按 `subs.list` 自动重新下载（需要网络）；
- 管理页「备份」卡片支持 **下载 / 恢复 / 删除**（`GET ?backup_download=`、`POST action=backup_restore`）；
- 所有关键文件已写入 `/etc/sysupgrade.conf`，**升级固件不会丢**。

定时备份：**每周一 4:00**（KEEP=7）。备份脚本内置内容去重（配置未变直接跳过，不写 flash），
所以日常成本为零；规则/配置真变了才会新增一份。早先曾因「provider 缓存每小时重写导致
天天新备份」把 cron 改成每月，排除 `providers/` 后已恢复每天（见上）：

```sh
0 4 * * * /usr/sbin/mihomo-backup >/dev/null 2>&1
```

真正的异地备份仍需拉到电脑：`scp root@<IP>:/root/mihomo-backup-*.tgz ./`

---

## 8b. WAN 看门狗（wan-watchdog）

cron 每分钟检测默认路由，断网自动 `ifup wan` 自愈；每 5 分钟把 syslog 快照到 overlay
（断电后仍在，用于事后排查）：

```sh
* * * * * /usr/bin/wan-watchdog.sh
```

- 日志：`/overlay/wan-watch.log`（保留最近 400 行）、`/overlay/syslog-snap.log`（3000 行）；
- 检测内容：WAN IP / 默认路由 / 负载 / overlay 余量 / mihomo 与 udhcpc 进程；
- 状态标记：`WAN_DOWN->heal` → `healed` / `heal_failed` / `ok`。

---

## 8c. 面板 UI 补丁（apply-ui-patch，可选/旧版）

> 新版流程用 `connect.html` 写入 localStorage 端点实现免登录，**不再需要**本补丁；
> 仅当使用旧版 metacubexd、且希望 `?secret=` 直连时手动运行。`install.sh` 已不再自动调用。

metacubexd v1.278.1 的 `wRaCi-60.js` 在**没有配置 endpoint** 时有两个 bug：

1. API 请求走相对路径 `/ui/version`（404），左下角 **Core 版本号丢失**；
2. 路由守卫把 `?secret=` 链接重定向到 `/`，无法直连。

`apply-ui-patch.sh` 打两个补丁：

```sh
/usr/sbin/apply-ui-patch.sh          # 自动查找 _nuxt 下的 JS 并修补
```

- 补丁 1：路由守卫放行 `?secret=` 链接（`URLSearchParams` 读 secret）；
- 补丁 2：API 工厂无 endpoint 时用 `location.origin` 作 base + 从 URL 读 secret 作 Bearer。

⚠️ **metacubexd 升级后 UI 会重新解压，补丁会被覆盖**——升级后必须重跑
`apply-ui-patch.sh`（install.sh 已把它纳入 sysupgrade 保留清单）。

---

## 9. 排坑记录（都是实机踩过的）

1. **Nikki 装不上**：`firewall4` 缺失 + feed 无包 → 别改防火墙后端，直接用 TUN 模式。
2. **`dnsmasq` 的 `server` 是 list**：`uci set dhcp.@dnsmasq[0].server=...` **不生效**，
   必须 `uci add_list` + `noresolv=1`，否则 DNS 全拒（`REFUSED`）。
3. **TUN 必须进防火区**：`uci add_list firewall.@zone[0].device=mihomo0`，否则 LAN→tun 被丢。
4. **offload 冲突**：开 `turboacc` 的 flow offloading 时，TUN 流量可能绕过规则，建议关闭。
5. **空间红线**：AGH(32MB) 与 mihomo(57MB) 无法共存（实测只剩 464KB）；二选一。
6. **下载不稳**：GitHub 直链常被 reset，用镜像 `https://ghfast.top/https://github.com/...`。
7. **订阅写入竞态**：早期版本每次请求都重写 `subs.list`，并发提交会丢条目；
   现在改为「读全量 → 写临时文件 → `mv` 原子替换」，并保留 7 份带时间戳快照。
8. **`grep` 不支持 `(?i)`**：mihomo 的 filter 支持，但生成器里做预判时要去掉，改用 `grep -i`。
9. **内存红线**：256MB 设备上 mihomo 堆峰值可达 80MB，曾被内核 OOM 杀过 7 次；
   init 脚本里已加 `GOGC=40 GOMEMLIMIT=80MiB` 限制 Go 堆。若仍频繁 OOM，优先关掉
   haproxy / mwan3 / appfilter 等无用服务（它们各占 2–8MB）。
10. **地区误匹配**：判断某个地区有没有节点时，只匹配 `name:` 行，否则 URL 里的 `de`/`uk` 会造成误判。
11. **固件无 `setsid`**：cgi-bin 里后台命令用 `setsid` 会 `not found`，**从未执行**（adblock 更新、订阅增删后重启等都静默失效）；改用 **`nohup`**。
12. **升级内核空间坑**：**运行中的 mihomo 进程持有旧内核文件，`rm` 后空间不释放**（`exe=/usr/bin/mihomo.old (deleted)`），overlay 仍满 → 必须先 `mihomo stop` 释放空间才能替换（升级短暂断代理 1-2 分钟）。
13. **面板版本标签**（metacubexd `index.html` 注入）：匹配版本号时**必须跳过 `script/style` 内文本**
    （否则 `Version:"1.276.0"` 在 config script 里被误扫）；面板有 service worker 缓存，改后需**硬刷新**。
14. **IPv6 NAT 缺失**：fw3 不自动生成 masq_i6，需手动写 `/etc/firewall.user` 的 `ip6tables` 规则；
    `iptables` 对 IPv6 地址掩码报 `invalid mask '48'`，**必须用 `ip6tables`**。部署时 install.sh 已固化此步。

---

## 10. 安全提醒

- 订阅链接里带 token，**不要提交到仓库**；本目录所有文件均不含真实订阅与密钥；
- `secret` 保存在 `/etc/mihomo/.secret`（600），面板与管理页都需要它；
- 管理页无登录鉴权（仅监听 LAN），如需暴露到公网请自行加 Basic Auth / 反向代理。
