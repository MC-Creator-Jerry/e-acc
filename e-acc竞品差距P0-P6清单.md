# e-acc 竞品差距 P0-P6 清单

生成：2026-12-17。对比对象：WinMTR / PingPlotter / GRC DNS Benchmark / NetSetMan / Speedtest / TCPView。
基线：e-acc v1.6.1（并发诊断、DNS 预热、加速前后量化、TCP 分层、UI 视觉优化）。
原则：只补竞品标配、e-acc 确无的只读诊断能力；**不代理、不 VPN、不翻墙、不绕学校/平台网墙**；只读探测不改路由、不改系统 DNS、不拦截连接；不碰已稳定的加速引擎与发布链路。

## 现状（已具备，不重复做）
并发全站诊断（延迟/TCP 443/DNS/MTU）、授权 WireGuard 隧道连接（仅 `authorized=true`）、只读网络限制检测、DNS 候选测速与预热、TCP 调优/恢复、加速前后延迟量化对比并落状态文件、路由追踪（单次 TTL 递增）、Ping 质量统计、DNS 基准、本机连接表、HTML 报告导出、已装软件域名识别、自动更新+快捷方式维护、单实例+托盘常驻+无终端启动。

## P0 — 核心诊断缺口（最高优先）
| 编号 | 功能 | 竞品对标 | 实现口径 |
|---|---|---|---|
| P0-1 | 逐跳丢包与稳定性量化 | WinMTR 逐跳 Loss%/Avg | `EA-TraceHops` 每跳多探测，输出 hop/IP/丢包率/平均/最好/最差/抖动，自动标记瓶颈跳；只读 |
| P0-2 | 单目标深度探测 | WinMTR/PingPlotter | `EA-DeepProbe` 对单域名跑多样本 ping + 端口 + TTL 路径一次成形，输出统一结论 |

## P1 — 时间维度（抓间歇性问题）
| 编号 | 功能 | 竞品对标 | 实现口径 |
|---|---|---|---|
| P1-1 | 多时段延迟趋势 | PingPlotter 时间轴 | `EA-LatencyTrend` 按间隔多次采样，输出 ASCII 走势 + min/avg/max/抖动 + 最差样本时刻 |
| P1-2 | 丢包时间分布 | PingPlotter 丢包图 | `EA-LossTimeline` 逐样本标记 `*`，定位丢包是否集中爆发 |

## P2 — 整合体检
| 编号 | 功能 | 竞品对标 | 实现口径 |
|---|---|---|---|
| P2-1 | 一键网络体检报告 | GRC 整合诊断 | `EA-NetworkCheckup` 汇总 DNS/MTU/丢包/TCP/代理/限制检测，逐项给结论与建议，只读 |

## P3 — 多目标与配置
| 编号 | 功能 | 竞品对标 | 实现口径 |
|---|---|---|---|
| P3-1 | 按分组批量诊断 | NetSetMan 配置档/WinMTR 多目标 | `EA-DiagGroup` 按 group 筛选目标批量跑，分组汇总 |
| P3-2 | 自定义目标增删 | WinMTR 自定义目标 | `EA-AddCustomTarget` / `EA-RemoveCustomTarget` 写本地 config，含合法性校验 |

## P4 — 阈值告警
| 编号 | 功能 | 竞品对标 | 实现口径 |
|---|---|---|---|
| P4-1 | 延迟/丢包阈值告警 | PingPlotter 可配告警 | `settings.json` 加 `alertLatencyMs` / `alertLossPct`，诊断超阈值在输出高亮并写审计日志，不弹窗打扰 |

## P5 — 报告导出增强
| 编号 | 功能 | 竞品对标 | 实现口径 |
|---|---|---|---|
| P5-1 | HTML 报告纳入诊断明细 | WinMTR/PingPlotter 导出 | 升级 `EA-ExportReport`，带体检结论表、逐跳表、趋势表，可离线分享 |

## P6 — 命令行与自动化
| 编号 | 功能 | 竞品对标 | 实现口径 |
|---|---|---|---|
| P6-1 | 命令行无人值守模式 | WinMTR CLI | 主程序加 `-Command checkup/report/diag`，输出写日志、不弹窗，供定时任务调用；单实例保持 |

## P9 — 本机网络体检（v1.9.0 已实现）
对比对象：NetSetMan / Wi-Fi Analyzer / SSL Labs / dig / GRC DNS Benchmark / GlassWire / IPv6 测试站 / PingPlotter（第一跳）。
模块：`modules/e-acc-netdiag.ps1`；界面第 5 个标签页「网络体检」；CLI `netinfo / wifi / gateway / tls / dnschain / throughput / ipv6`。

| 编号 | 功能 | 竞品对标 | 实现口径 | 函数 |
|---|---|---|---|---|
| P9-1 | 本机网络概览 | NetSetMan / 系统网络面板 | 活动网卡、IPv4、网关、DNS、速率、主用出口、代理、hosts 条数、IPv6 概况；只读 | `EA-NetOverview` |
| P9-2 | 无线信息 | Wi-Fi Analyzer | netsh wlan 只读解析：SSID/频段/信道/信号/RSSI/协议/协商速率 + 信号判定 | `EA-WifiInfo` |
| P9-3 | 网关基线 | PingPlotter 第一跳 | 本机→网关与 本机→目标 各 12 次采样，判定瓶颈在本地还是上游 | `EA-GatewayCheck` |
| P9-4 | HTTPS 握手诊断 | SSL Labs / curl -w | DNS/TCP/TLS 分段耗时、协议套件、证书到期告警；不发送 HTTP 请求 | `EA-TlsProbe` |
| P9-5 | DNS 解析链 | dig / GRC DNS Benchmark | 系统 DNS 与候选公共 DNS 的 A 记录、耗时、一致性、私网/回环提醒；不改系统 DNS | `EA-DnsChain` |
| P9-6 | 网卡实时吞吐 | GlassWire / 任务管理器 | 采样窗口内网卡字节增量平均速率；明确不是带宽测速 | `EA-NetThroughput` |
| P9-7 | IPv6 连通性 | IPv6 测试站 | 全局地址、默认路由、IPv6 DNS、两组 IPv6 探测、首包慢判定 | `EA-Ipv6Check` |

仍属红线不做：代理/VPN/翻墙/绕网、改系统 DNS/hosts、带宽测速、主动扫描他人网络。

## P10 — 扫描已装软件稳定性（v1.9.1 已修复）

| 编号 | 问题 | 影响 | 修复 |
|---|---|---|---|
| P10-1 | 不可达端点输出格式串非法 `{'无响应',6}` | 只要有端点不通就抛 FormatError，整份扫描中断 | 正常对齐输出 |
| P10-2 | 端点逐个串行探测（ICMP→TCP，各占一次超时） | 20 个域名最坏 30 秒以上 | 并发 ICMP + 并发 TCP 回退，实测约 1.3 秒 |
| P10-3 | GUI 点击扫描在 UI 线程同步执行 | 窗口卡死 | 后台 runspace + 禁用按钮 + 完成回调 |
| P10-4 | 无落盘、缺未匹配清单、映射偏少 | 无法留证、用户误以为漏扫 | 写 `logs\appscan-latest.txt` 进诊断包、列未匹配软件、映射扩到 51 项 |
| P10-5 | 无命令行入口 | 不便无人值守/排错 | 新增 `-Command appscan`，支持 `-TimeoutMs` |

## P11 — 界面可用性（v1.9.2 已修复）

| 编号 | 问题 | 影响 | 修复 |
|---|---|---|---|
| P11-1 | 固定 96-DPI 像素布局，字体随系统 DPI 放大 | 150% 缩放下控件互相重叠、文字被裁、标签页错位 | DPI 感知缩放：边界快照 + 统一套用，字体改像素单位同步缩放 |
| P11-2 | 11 处 `New-Button ... $true` 把布尔值当 Height | 主按钮高度 1px 完全不可见 | 改为 `W 34 $true`，主按钮恢复并统一主色 |
| P11-3 | 顶栏纯文字 + 按钮挤压，徽章被裁 | 观感陈旧、右侧显示不全 | 图标 + 标题 + 副标题 + 右侧操作区 + 渐变细带 + 胶囊徽章 |
| P11-4 | 默认系统 TabControl 外观，卡片直角 | 界面缺乏层次 | 标签页自绘（选中加粗 + 下划线），圆角卡片与圆角按钮 |
| P11-5 | 提示文案过长超出卡片被裁切 | 关键说明看不全 | 缩短文案并重排按钮坐标 |

## 明确不做（高风险 / 与定位不符）
- **代理 / VPN / 翻墙 / 绕过校园网或平台限制**：红线，绝不实现。WireGuard 只连用户显式授权、配置里 `authorized=true` 的自有隧道。
- **修改系统 DNS / 强制 DoH / hosts 劫持**：只测候选、预热本机缓存，不改用户网络设置。
- **TCP 拥塞控制/注册表深层改写**：仅保留现有管理员分层 TCP 调优，新增能力一律只读。
- **带宽测速（Speedtest 式大流量下载）**：会产生持续外发流量、占带宽，与"只读诊断"定位冲突，不做。
- **主动探测他人网络/端口扫描**：只对配置白名单内、用户自有或公开目标做只读连通性诊断。
