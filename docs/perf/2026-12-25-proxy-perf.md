# 360T7 代理平台性能测试报告（2026-12-25）

> 目标：对 360T7（MT7981）上的 mihomo TUN + DNS 链做一次全链路性能体检，覆盖
> **A. 代理吞吐/延迟/抖动 + B. CPU/内存/OOM + C. 30 分钟稳定性**，并在**仅 Wi‑Fi 客户端**条件下
> 同时给出「硬件/线路天花板」与「代理路径实际表现」。测试窗口 1 小时，按约定阈值判定异常。

## 0. 结论摘要（先看这里）

| 结论 | 数据 |
|---|---|
| 🔴 **发现并修复一个致命 MTU 问题** | TUN `mtu: 1500` 时批量下载吞吐为 **0 Mbps**（小请求正常），改 `mtu: 1400` 后代理恢复；已写入 `proxy/gen-config.sh` |
| 🔴 **代理吞吐远低于阈值（<300 Mbps）** | 单流仅 **0.1–8.1 Mbps**，多流峰值 **76.5 Mbps**（台湾，16 流）；国内直连同期 **412–476 Mbps** |
| 🟠 **代理路径不稳定** | 20 次 `google.com/generate_204`：成功 10 次 / 超时 10 次（间歇性，30 分钟稳定性内 385/387 成功），成功请求 TTFB 0.40–4.69 s |
| 🟠 **CPU 是代理吞吐的近端瓶颈** | 多流代理下载时 mihomo 占单核 30–76%、系统 idle 0–34%；吞吐到 ~75 Mbps 即上不去 |
| 🟠 **混合负载下代理被饿死** | 国内 8 流下载（~430 Mbps）并发时，代理 4 流 10 s 内拿不到数据（0 Mbps），而直连 DNS/204 仍可用 |
| 🟡 **一次 OOM 事件为测试自伤** | 首次稳定性测试前 `sysupgrade -b` 生成的 33 MB 备份留在 `/tmp`（tmpfs 内存盘），可用内存跌到 10.5 MB，mihomo 被内核连杀 3 次；清理后复测 30 分钟 **0 OOM** |
| 🟢 **DNS 链正常** | DNS P95 通常 1–9 ms（国内/境外）；满载+内存紧张时曾尖峰 320–1269 ms；`dig @8.8.8.8` 走 TUN 53 劫持正常返回 fake‑ip（3 ms） |
| 🟡 **IPv6 境外不通** | 国内 IPv6（baidu）正常 200；境外 IPv6（google）代理开启时连接失败，仅靠 IPv4 回退 |
| 🟢 **TUN stack / DNS / GOMEMLIMIT 调参无收益** | `mixed`、UDP DNS、`GOMEMLIMIT 120MiB` 均未优于默认值，已全部回滚；仅保留 MTU 1400 |
| 🟡 **Wi‑Fi 重传偏高** | 38 分钟内 `tx retries` 10,231 → 75,759（+65,528），信号 −41~−48 dBm、VHT‑MCS9 80 MHz 2SS |

**一句话**：360T7 的国内直连路径（含 bypass 旁路）能跑满 Wi‑Fi 天花板（~476 Mbps），但
**代理路径在 MTU 1400 修复后仍只有几十 Mbps，瓶颈不在 Wi‑Fi、不在线路，而在「节点质量 + 路由器 CPU」**，
且节点侧抖动/超时严重；对日常网页/视频够用，对「<300 Mbps 才算正常」的验收阈值不达标。

## 1. 测试环境

| 项 | 值 |
|---|---|
| 路由器 | Qihoo 360T7，MT7981 双核，OpenWrt 25.12.7 r8471-c6e446b17，内核 6.18.69 |
| 内存 / Overlay | 232 MB RAM / 49.3 MB overlay（测试装 iperf3 后剩 3.7 MB，测完已卸载，最终可用 7.2 MB） |
| mihomo | v1.19.35，TUN `system`，`mtu: 1400`，fake‑ip + DNS 链，`GOGC=40 GOMEMLIMIT=80MiB` |
| WAN | PPPoE 1000 Mbps 套餐（实测 Wi‑Fi 下国内 ~476 Mbps） |
| 客户端 | ThinkPad P50，**仅 Wi‑Fi** `wlp4s0`，5 GHz ch149/80 MHz 2SS，`192.168.9.101` |
| Wi‑Fi 链路 | 协商 780/866.7 Mbps（VHT‑MCS9 2SS），信号 −41~−48 dBm；**Wi‑Fi 天花板实测 ~476 Mbps** |
| 测试出口节点 | 香港 / 美国 / 台湾 / 新加坡 / 日本（订阅 Selector 分组切换） |

> 说明：全程**未插网线**，因此国内直连的 412–476 Mbps 是「Wi‑Fi 天花板内的线路表现」，
> 不能与有线千兆混比；代理绝对吞吐同样被 Wi‑Fi 封顶，但离封顶还差 6–10 倍，瓶颈显然不在 Wi‑Fi。

## 2. 备份（测试前）

- 路由器 `/root/mihomo-backup-20261225-141426.tgz`（4.5 MB）、`/root/preupgrade-20261225-141434.tgz`
- `sysupgrade -b` → `/tmp/cfg-perf-202612251414.tar.gz`（33.3 MB，sha256 `1e3c4f123b9108f39c667a02840627d3575fa6939d2abde2f6c599313031e791`）
- 已全部 `scp` 到本机 `router-backup/perf-20261225/` 并核对 sha256 一致；**含密钥/配置，不入 Git**。
- ⚠️ 教训：`sysupgrade -b` 的 tar 写在 `/tmp`（tmpfs = 内存），360T7 只有 232 MB RAM，
  **拷走前不要让它留在路由器上**，否则 33 MB 直接吃掉可用内存（见 §5 OOM 事件）。

## 3. 测试方法

- **吞吐**：HTTP 多线程而非 iperf3。公共 iperf3 节点（sgp1.he.net / linode / tele2 / cloudflare）
  经代理时 TCP 握手即被拒或 `control socket has closed unexpectedly`，路由器自身直连 iperf3 同样失败；
  本机 `iperf3 -4` 直连也因测试时段 DNS/出口不可用而失败（关代理时解析不到境外测试域名）。
  → 改用：
  - 国内：清华镜像 Debian ISO（794,820,608 B，支持 Range），`curl -r` 并发 4/8/16 流 ×12 s；
  - 境外/代理：`https://speed.cloudflare.com/__down?bytes=50000000`，并发 1/4/8/16 流 ×10 s；上传 `__up` 8 MB。
- **延迟/抖动**：连续 20 次 `https://www.google.com/generate_204`，记录 DNS/TCP/TLS/TTFB/总时长；
  另从路由器 ping `223.5.5.5`（国内）与 `1.1.1.1`（境外）。
- **DNS**：本机 `dig @192.168.9.1`（走 dnsmasq→mihomo 1053），国内/境外各 20 次取 P95。
- **资源**：路由器侧每 30 s 采样（`scripts/perf/perf-monitor.sh`）：
  `/proc/stat` CPU、`free` 内存、`/proc/net/nf_conntrack`、`iw station get` 信号/速率/重传。
- **节点切换**：`PUT /proxies/Proxy {"name":"<地区>"}`，切换后 sleep 2 s 再测。
- **判定阈值**（命中任一即异常）：代理下载 <300 Mbps；延迟 >200 ms；抖动 >50 ms；丢包 >1%；
  DNS P95 >50 ms；可用内存 <15 MB 或 OOM；节点切换非 100%；观测到 Wi‑Fi 重传。

## 4. 基线：关闭代理（`mihomo-switch off`）

| 指标 | 14:19 首测 | 14:50 复测 |
|---|---|---|
| 国内单流 | 338.0 Mbps | 381.6 Mbps |
| 国内 4 流 | — | 411.5 Mbps |
| 国内 8 流 | 423.9 Mbps | **475.6 Mbps** |
| 国内 16 流 | — | 464.9 Mbps |
| DNS P95（dnsmasq → 上游 59.49.49.49） | 2 ms | — |
| ping 223.5.5.5 | — | avg 12.36 ms，0% 丢包 |
| ping 1.1.1.1 | — | avg 78.48 ms，0% 丢包 |

→ 线路 + Wi‑Fi 上限约 **475 Mbps**，单流 ~380 Mbps，延迟/丢包正常。

## 5. 发现 1：MTU 1500 导致代理「小请求正常、大流量归零」

开代理（初始 `mtu: 1500`，`stack: system`，香港节点）第一轮：

- `google.com/generate_204`：三个地区均 204 正常（TTFB 0.57–1.29 s）；
- **代理下载**：香港 3.6 / 美国 1.5 / 台湾 6.7 Mbps（OVH 源）；tele2、Cloudflare 源 **0.0 Mbps**；
- **国内 8 流（代理开）**：297.0 Mbps，对比关代理 423.9–481.2 → **掉 30–38%**。

**单变量 A/B（第一次，`iperf3` 之外的 HTTP 口径）：**

| 变体 | MTU | stack | 代理单流 | 代理 4 流 | 国内 8 流 | DNS P95 |
|---|---|---|---|---|---|---|
| A 基线 | 1500 | system | 0.0 | 0.0 | 351.3 | **219 ms** |
| B | **1400** | system | 1.3 | **15.8** | 370.7 | **23 ms** |
| C | 1400 | mixed | 2.2 | 14.0 | 382.4 | 67 ms |
| D | 1492 | system | 1.9 | 13.8 | 370.0 | 31 ms |

→ **MTU 1500 在 PPPoE（1492）之上会黑洞大包**：TLS 握手/小页面能过，大流量卡死；连 DNS 都被拖到 219 ms。
1492 也能恢复（仅比 1500 少 8 字节），但取 **1400** 留足余量。

**修复**：`proxy/gen-config.sh` 的 `tun.mtu: 1500 → 1400`，重新生成 `/etc/mihomo/config.yaml` 并重启 mihomo。

**节点扫描（mtu 1400，system，OVH 4 流）**：
香港 HK02 18.0 / HK03 13.8 / HK05 13.7 / 香港🇭🇰 17.8；新加坡 **36.4**；日本 23.4；美国 22.6 Mbps。
→ 更换节点可把代理从 ~15 提到 ~36 Mbps，但量级仍在几十 Mbps。

### OOM 事件（首轮稳定性测试中止）

首次 10 分钟混合流稳定性测试（14:34 起）期间，mihomo 被内核 OOM kill **3 次**（PID 10984 / 11558 / 11689，
anon‑rss 45–48 MB，total‑vm 1.4 GB 为 Go 预留地址空间）。该轮 22 个周期数据：
国内 8 流 0–490 Mbps（均值 350）、代理 0–11.2 Mbps（均值 1.2）、DNS 出现 6 次 >200 ms 尖峰（最高 **1269 ms**）。

**根因不是 mihomo 本身**：`sysupgrade -b` 的 33,324,339 B 备份留在 `/tmp`（tmpfs），
`/tmp` 占用 34.3 MB、`MemAvailable` 仅 **10.5 MB**，12 条并发流把内核 slab/skb 再一推即触发 OOM。
清理该文件后：`/tmp` 2.6 MB，`MemAvailable` 回到 **52 MB**，mihomo 稳定，重测 30 分钟无 OOM（§8）。

> 这也解释了第一次调参 A/B 中国内仅 351–382 Mbps、代理只有 1–15 Mbps：当时 33 MB 临时文件仍在 `/tmp`。
> 清理后的干净调参见下。

## 6. 发现 2：干净内存下的单变量调参（节点 台湾）

| 变体 | MTU | stack | DNS 上游 | GOMEMLIMIT | 代理 4 流 | 国内 8 流 | DNS P95 国内/境外 | TTFB(google) |
|---|---|---|---|---|---|---|---|---|
| **T0 基线** | 1400 | system | DoH | 80 MiB | **38.6** | 430.0 | **9 / 2 ms** | 0.441 s |
| T1 | 1500 | system | DoH | 80 MiB | **0.0** | 427.2 | 32 / 3 ms | 0.339 s |
| T2 | 1400 | mixed | DoH | 80 MiB | 8.1 | 440.7 | 24 / 2 ms | 0.412 s |
| T3 | 1400 | system | UDP（223.5.5.5/119.29.29.29） | 80 MiB | 6.7 | 435.4 | 27 / 1 ms | 1.047 s |
| T4 | 1400 | system | DoH | 120 MiB | 8.7 | 425.4 | 21 / 1 ms | 0.746 s |

- **MTU 1500 → 0 Mbps 复现**，是唯一稳定、可复现的致命变量。
- T2–T4 的代理数值低于 T0 主要来自**节点/路径本身的时段波动**（同一台湾节点 4 流在数分钟内可从 38.6 掉到 8）；
  但 **mixed、UDP DNS、GOMEMLIMIT 120 均无任何正向收益**（国内、DNS、TTFB 也都不优于 T0）。
- 结论：**只固化 MTU 1400**；其余三项已回滚为默认（`stack: system`、DoH、`GOMEMLIMIT=80MiB`）。

## 7. 代理 v4 吞吐 / 延迟 / DNS / 上传（最终配置：mtu 1400 + system + DoH + 80MiB）

### 7.1 三地区多流矩阵（Cloudflare 50 MB，单位 Mbps）

| 地区 | 单流 | 4 流 | 8 流 | 16 流 |
|---|---|---|---|---|
| 台湾 | 8.1 | 39.1 | **74.0** | **76.5** |
| 香港 | 0.2 | 58.5 | 46.1 | 1.4 |
| 美国 | 0.1 | 1.8 | 1.9 | 2.2 |

同节点早先 Cloudflare 4 流抽测：新加坡 31.3 / 香港 19.0 / 台湾 45.1 / 美国 22.2 Mbps。

- **单流极差（0.1–8.1 Mbps）**：典型单 TCP 流受节点丢包/长肥管道窗口限制，几乎不可用；
- **多流可爬到 40–76 Mbps**：说明带宽本身不是 0，但**每连接被限速或路径丢包严重**；
- 香港 16 流跌到 1.4 Mbps、美国 4/8/16 流都在 2 Mbps：节点或订阅侧存在**时段性限速/拥塞/调度**；
- 上传（台湾，8 MB 单流）：**36.7 Mbps**；
- DNS：国内 P95 1 ms、境外 P95 1 ms（proxy 开启、空载）。

### 7.2 延迟与成功率（代理开启，节点 台湾，20 次顺序请求）

- `https://www.google.com/generate_204`：成功 **10/20**（HTTP 204），失败 **10/20**（约 5.1 s 超时，code 000）；
- 成功请求 TTFB：min 0.398 / median 0.953 / avg 1.138 / **max 2.572 s**；
- 相邻 TTFB 抖动均值 **0.515 s**（阈值 50 ms 的 10 倍）；
- DNS 查询 3–11 ms、到 TUN 的 TCP connect 4–9 ms → **耗时与失败全部发生在「代理出站 → 目标」段**；
- 对照：30 分钟稳定性期间同一探针 **385/387 成功（99.5%）**，但 TTFB 仍在 0.34–4.69 s
  → 说明超时是**间歇性节点故障/限速**（该次 20 连发可能触发节点侧限流），不是固定丢包率，但延迟始终在秒级。

### 7.3 CPU / 内存 / 连接数

- 代理多流期间 `top`：mihomo **30–76% CPU**，`sys+sirq` 高，整机 idle 0–34%；
  国内 8 流 + 代理并发时 idle 常为 0%。→ **MT7981 双核在 TUN + 加密/转发下，代理 ~75 Mbps 即接近 CPU 上限**。
- 内存（清理 `/tmp` 后）：稳态 used ~140–160 MB / 232 MB，可用 20–50 MB；mihomo RSS ~48–70 MB；
  conntrack 峰值 1255（上限 65535）；连接数 9–10 条（稳定性采样时）。
- 30 分钟稳定性期间 dmesg OOM 计数 **0**。

### 7.4 混合负载（国内 8 流 + 代理 4 流并发）

- 并发时国内仍可跑 **327–451 Mbps**（旁路生效，不经 mihomo）；
- 代理 4 流多次落到 **0.0 Mbps**（个别周期 21–30 Mbps）→ **代理在国内大流量并发时被 CPU/调度饿死**；
- 同时 `google 204` 小请求仍能成功（3/3，TTFB 0.36–2.76 s），说明不是断网而是**吞吐被挤占**。

## 8. 30 分钟稳定性测试（14:52–15:22，最终配置，节点 台湾）

- 设计：每个周期并发「国内 8 流 ×10 s + 代理 4 流 ×10 s」，随后 3 次 `google 204`、10 次 DNS（国内/境外各 5），
  路由器每 30 s 记录 CPU/内存/conntrack/Wi‑Fi，另有路由器侧每 25 s ping 国内/境外各 5 包。
- 结果（30 分钟共 **129** 个周期）：

| 指标 | 结果 |
|---|---|
| 国内 8 流（并发） | min 148.9 / **avg 391.1** / median 405.4 / max 455.2 Mbps |
| 代理 4 流（与国内 8 流并发） | **119/129 个周期为 0.0 Mbps**，非零均值 17.7，max 30.3 Mbps |
| DNS P95（国内+境外混合） | median 2 ms / max 97 ms（仅 1 个周期 >50 ms，无 >200 ms） |
| google 204 成功率 | **385/387（99.5%）**；TTFB median 0.899 / avg 1.059 / max 4.686 s |
| 路由器 ping RTT（53 次采样均有回包） | 223.5.5.5 avg-rtt 3.3–30.6 ms（均值 15.5，空载 12.4）；1.1.1.1 79.0–175.0 ms（均值 90.8，空载 78.5） |
| CPU / 内存（稳定性窗口 61 次采样） | CPU idle avg 30.9% / min 0%；内存 used avg 155.1 MB / **max 169.2 MB**（232 MB 总量） |
| conntrack 峰值 | 958 |
| OOM | 新增 **0** 次（dmesg 中 3 次 OOM 均为 14:34–14:35 的首次测试事故） |
| Wi‑Fi tx retries（窗口内） | 73,381 → 340,537（**+267,156**） |

**读法**：
- 国内直连在混合流下仍稳定跑 390–455 Mbps，说明旁路与 Wi‑Fi 天花板正常；
- **代理 4 流在与国内 8 流并发时几乎完全拿不到吞吐**（119/129 周期 = 0），而小请求 204 仍有 99.5% 成功（只是慢，TTFB 最长 4.7 s）→ 代理吞吐被并发下载饿死，不是断网；
- 内存峰值 169 MB 未触发 OOM，证明清理 `/tmp` 后 232 MB 内存可撑住 30 分钟混合压力；但余量只剩 ~60 MB，不宜再放临时大文件。
- 注：本轮周期内没有单独做「空载 vs 满载」代理对照；空载 4 流见 §7.1（台湾 39.1–58 Mbps）。

## 9. IPv6 与 UDP

**IPv6**
- 路由器 PPPoE 拿到公网 v6（`240e:325:71c:8400::/56`），`br-lan` 下发了 `240e:325:71c:8400::/64`，
  客户端拿到 `240e:325:71c:8400::bc6/128`；
- 国内 IPv6：`https://www.baidu.com` HTTP 200，0.156 s；
- **境外 IPv6**：`https://www.google.com/generate_204`（`curl -6`）连接失败（0.004 s 返回 000）；
  代理开启时 mihomo 未接管境外 v6（订阅节点/规则仅 v4 生效）→ **境外 IPv6 不通，浏览器需靠 Happy Eyeballs 回退 v4**，会额外增加首包延迟。
- 建议：要么关闭 LAN IPv6（`dhcp.lan.ra=disabled`）只走 v4 代理，要么在 mihomo 增加 v6 代理出口（取决于节点支持）。

**UDP**
- `dig @8.8.8.8 example.com` 经 TUN 53 劫持正常：返回 fake‑ip `198.18.0.15`，3 ms（`nslookup` 同）；
- 代理 UDP 吞吐：iperf3 UDP 经代理同样 `control socket has closed unexpectedly`，**未能量化**；
- QUIC/HTTP3：本机 curl 8.5 不带 HTTP3，**未测**（需 `curl --http3` 或专门工具）。

## 10. Wi‑Fi 空口观测（潜在问题）

- 全测试期采样 131 次（14:16–15:23，约 67 分钟）：
  - 信号 −41 ~ −48 dBm（avg ack −48 ~ −53 dBm），协商 tx 780 Mbps（VHT‑MCS9 80 MHz 2SS，偶发 468 MCS5），
    rx 780–866.7 Mbps；
  - **tx retries 10,231 → 340,537，累计 +330,306**；其中 30 分钟稳定性窗口（61 次采样）**+267,156**，
    满载时每 30 s 增长数千至数万，空载时基本不涨。
- 结合 MTU/PPPoE 场景，重传偏高可能与空口竞争、AP 侧队列/省电、或客户端天线朝向有关；
  本次**未调整 Wi‑Fi 参数**，仅记录为后续优化项（如固定信道/功率、检查 160 MHz 不可用原因、或有线回程验证）。

## 11. 判定阈值对照

| 阈值 | 结果 |
|---|---|
| 代理下载 <300 Mbps | ❌ **命中**：单流 0.1–8.1、多流峰值 76.5 Mbps |
| 延迟 >200 ms | ❌ **命中**：成功请求 TTFB 0.40–4.69 s；偶发超时（单次 20 连发 10/20，30 分钟稳定性 385/387） |
| 抖动 >50 ms | ❌ **命中**：相邻 TTFB 抖动均值 515 ms |
| 丢包 >1% | ✅ 空载 ping 0%；混合负载下 ping 均有回包（丢包字段未入库，仅 RTT 抬高）；代理 TCP 层偶发超时，UDP 代理吞吐未能测 |
| DNS P95 >50 ms | ⚠️ 正常 1–9 ms；OOM 期间与满载尖峰 320–1269 ms |
| 可用内存 <15 MB / OOM | ❌ 首轮命中 3 次 OOM（临时备份在 /tmp 导致），清理后 30 分钟 0 OOM |
| 节点切换非 100% | ✅ API 切换均生效；但节点质量 0.1–58 Mbps 波动极大 |
| Wi‑Fi 重传 | ⚠️ 38 分钟 +65,528 次，已记录未调优 |

## 12. 根因分析

1. **致命问题（已修）**：TUN MTU 1500 > PPPoE 1492，大包被丢弃且无 ICMP 反馈（TUN 的 PMTUD 黑洞），
   表现为「204 能过、下载为 0、DNS 变慢」；MTU 1400 立即恢复。
2. **代理吞吐低（未修，非配置问题）**：
   - 单流 0.1–8.1 Mbps → 节点/路径丢包或限速 + 单 TCP 窗口受限；
   - 多流 40–76 Mbps 时 CPU 已饱和 → **MT7981 双核 + TUN system 栈是近端天花板**；
   - 换节点只能到 ~36–45 Mbps（新加坡/台湾），无法达到 300 Mbps 阈值；若需更高吞吐，需换更强路由/硬件加速方案
     （如 `stack: mixed` 也未提速，或改用代理客户端直接连接/旁路由）。
3. **不稳定/超时（未修）**：50% 的 google 请求超时发生在代理出站段，属于**订阅节点质量/线路问题**，
   非本机 DNS/TUN（DNS 3–11 ms、TUN connect 4–9 ms）。
4. **OOM（测试自伤，已避免）**：232 MB 内存设备上 `/tmp` 是 RAM；`sysupgrade -b` 大文件会立刻压缩可用内存。
   后续任何路由器操作都应 `/tmp` 用完即删，并保持 `GOMEMLIMIT=80MiB`（提高到 120 MiB 无收益且更易 OOM）。
5. **IPv6 境外不通**：mihomo 未代理 v6 出口；国内 v6 直连正常。
6. **Wi‑Fi 重传**：高负载下重传累计明显，但国内直连仍达 476 Mbps，暂未影响天花板；列为潜在优化项。

## 13. 已落地改动

| 文件 | 改动 |
|---|---|
| `proxy/gen-config.sh` | `tun.mtu: 1500 → 1400`（防 PPPoE 大包黑洞） |
| `proxy/mihomo-backup.sh` | `restore` 解压后若旧备份的 `gen-config.sh` 仍生成 1500，启动前强制 `sed` 为 `mtu: 1400`（新装/恢复/重新生成配置统一 1400） |
| `scripts/perf/perf-monitor.sh` | 新增：路由器侧资源/Wi‑Fi 采样（写 `/tmp`，不落 overlay） |
| `scripts/perf/perf-run.sh` | 新增：baseline / proxy / tune / stability 复现脚本 |
| `docs/perf/2026-12-25-proxy-perf.md` | 本报告 |
| `README.md` | 记录本次性能测试与 MTU 修复、脚本入口 |

**未改动（已回滚）**：TUN `stack`（保持 `system`）、DNS（保持 DoH）、`GOMEMLIMIT`（保持 80MiB）、Wi‑Fi 参数。

**路由器侧清理/恢复（测试结束）**：
- `/etc/mihomo/config.yaml` 已由新 `gen-config.sh` 重新生成：`mtu: 1400`、`stack: system`、DoH；
- `/etc/init.d/mihomo` 恢复 `GOGC=40 GOMEMLIMIT=80MiB`；面板 `Proxy` 出口最终停在 **台湾**（原 香港 节点收尾时连续 3 次 5 s 超时，台湾 3/3 成功、TTFB 0.50–0.91 s）；
- `/tmp` 中的 `cfg-perf-*.tar.gz` 与测试日志已删除，`/tmp` 仅用 1.7 MB；
- 测试类进程（采样/ping 循环）已停止；`iperf3` / `libiperf3` 已卸载、`/var/opkg-lists` 已删；
- 本次测试在路由器 `/root` 生成的 `mihomo-backup-20261225-141426.tgz`（4.5 MB）与 `preupgrade-*` 已从路由器删除（**本机 `router-backup/perf-20261225/` 保留已校验副本**），使 overlay 可用空间回到 **7.2 MB**；
- 最终 `/usr/sbin/upgrade-check --check`：**PASS=23 / FAIL=0 / WARN=0**。

## 14. 建议与后续

1. **保留 MTU 1400**（已进 gen-config）；若以后换 TUN 驱动/PPPoE 改 DHCP，可复测 1492/1500。
2. **代理质量属于订阅节点问题**：优先更换稳定节点/机场；当前节点单流 0.1–8 Mbps、50% 超时不适合大文件/视频会议。
3. **想突破 ~75 Mbps 代理天花板**：MT7981 双核 CPU 是硬限制，换更强 SoC 或采用「客户端直连代理」绕过路由器 TUN；
   也可评估 `mihomo` 的 `tun` 其它栈/硬件卸载，但本次 `mixed` 反而更慢。
4. **IPv6**：如无 v6 代理需求，建议 LAN 关闭 RA/DHCPv6（仅保留 v4）避免境外 AAAA 超时重试；或给 mihomo 配置 v6 出口。
5. **内存纪律**：任何 `sysupgrade -b` / 大文件临时放 `/tmp` 后立即 `scp + rm`；保持 `GOMEMLIMIT=80MiB`。
6. **Wi‑Fi 优化**（下次）：确认 80 MHz 信道干扰、AP 发射功率、是否可 160 MHz（MT7981 限制）/ 有线回程验证。
7. **工具**：iperf3 在公共节点经代理不可用，后续统一用 HTTP 多流；若需 UDP/QUIC 数据，安装带 HTTP3 的 curl 或专用 UDP 工具。

## 15. 复现

```sh
# 路由器侧采样（每 30 s，共 120 次，输出 /tmp/perf-samples.log）
scp scripts/perf/perf-monitor.sh root@192.168.9.1:/tmp/
ssh root@192.168.9.1 'sh /tmp/perf-monitor.sh 30 120 wlan1 <客户端MAC>'

# 客户端侧（baseline / proxy / tune / stability）
SSH_ASKPASS=/path/askpass.sh bash scripts/perf/perf-run.sh baseline
SSH_ASKPASS=/path/askpass.sh bash scripts/perf/perf-run.sh proxy
SSH_ASKPASS=/path/askpass.sh bash scripts/perf/perf-run.sh tune
SSH_ASKPASS=/path/askpass.sh bash scripts/perf/perf-run.sh stability 30
```

> `perf-run.sh` 需要能免密（或通过 `SSH_ASKPASS`）SSH 到 `root@192.168.9.1`，并从 `/etc/mihomo/.secret` 读控制器密钥。
> 注意先确保 `/tmp` 没有大文件（`df -h /tmp`），否则会像本次一样人为制造内存压力。

## 16. 附：证据文件（本机，未入库）

- `/tmp/opencode/perf/results.log`：全部阶段时间线数据；
- `/tmp/opencode/perf/stability.log`、`stability2.log`：两轮稳定性周期数据（129 周期明细在 `stability2.log`）；
- `/tmp/opencode/perf/lat_on.txt`：20 次时延明细；
- `/tmp/opencode/perf/ping_and_samples.txt`：稳定性窗口的 ping RTT 与资源/Wi‑Fi 采样摘要；
- 路由器 `/tmp/perf-samples.log`、`/tmp/perf-ping.log`、`/tmp/perf-cpu.log` 为原始采样，测试结束后已随清理删除（摘要已落在本报告）；
- `router-backup/perf-20261225/`：测试前备份（含敏感信息，已排除出仓库；路由器上的大备份已删，仅本机保留）。

*报告生成：2026-12-25，测试窗口 14:14–15:22（本地时间）。*
