# e-acc

本地网络工具箱。全部在本机运行，不代理外部流量。

> **⚠️ 平台警告：开发者仅使用 Win64 平台验证。**
> Windows ARM64 与 macOS 构建均**未经实测**，仅提供构建产物供预览与试用；遇兼容问题请到 GitHub Issues 反馈。
> Win64 主平台产物：`e-acc-setup.exe` / `e-acc.zip`；ARM64：`e-acc-setup-arm64.exe` / `e-acc-arm64.zip`；macOS：`e-acc-mac.zip`（原生 universal2 .app，纯 Python 3 实现）。

GitHub 仓库：https://github.com/MC-Creator-Jerry/e-acc（公开，支持自动更新）。

## 合规边界

- 内网隧道：只连接你拥有或已获明确授权的内网（WireGuard）。
- 链路诊断：对 network.json 里登记的目标做只读探测（ICMP/TCP 连接/DNS/MTU），不碰对方服务器、不中转流量。
- 不做流量伪装、不规避平台访问限制。
- TCP 全局参数调优需管理员权限，且只改本机设置。

## 已预置：鹰角网络全站

config/network.json 已登记鹰角官方 11 个域名，可在「链路优化」页一键「全站诊断（鹰角优先）」：

| 站点 | 域名 |
|---|---|
| 鹰角官网 | www.hypergryph.com |
| 明日方舟国服 | ak.hypergryph.com |
| 明日方舟：终末地 | endfield.hypergryph.com |
| 来自星尘 | exa.hypergryph.com |
| 泡姆泡姆 | popucom.hypergryph.com |
| 森空岛网页版 | www.skland.com |
| 鹰角招聘 | career.hypergryph.com |
| 鹰角客服中心 | customer-service.hypergryph.com |
| Gryphline 海外 | www.gryphline.com |
| 明日方舟台服/海外 | ak.gryphline.com |
| 明日方舟国际服 | arknights.global |

这些域名全部标为 public=true（公开只读诊断），不是自有服务器，不能也不需要对它们做隧道连接或改配置。

## 目录结构

```
e-acc/
  e-acc.ps1              主入口（WinForms）
  assets/                 页脚品牌图（幻鹰重构 + 锋刃奇点）
  e-acc.lnk               awa 目录里的真快捷方式（更新时自动重建）
  config/
    tunnels.json          内网隧道清单
    sites.json            加速配置站点清单（自有站 + 鹰角全站）
    network.json          链路诊断目标 + DNS/MTU/TCP 参数
    tunnels/              导入的 WireGuard .conf
  modules/
    e-acc-core.ps1        全部业务逻辑（点源加载）
    e-acc-pro.ps1         P0-P8 竞品补齐能力（逐跳/趋势/体检/评分/监测）
    e-acc-netdiag.ps1     v1.9.0 本机网络体检（网卡/无线/网关/TLS/DNS链/吞吐/IPv6）
    e-acc-appscan.ps1     v1.9.1 已装软件扫描（并发探测 / 后台扫描 / 映射扩容）
    e-acc-update.ps1      自动更新（GitHub Releases）
  version.json            当前版本 + 更新配置（checkOnStart 控制启动检查）
  logs/
    audit.log             操作审计
  tests/
    test_modules.ps1      本地自测
```

## 前置条件

- Windows PowerShell 5.1 或 7。
- 内网连接需安装 WireGuard for Windows。
- TCP 参数调优需管理员权限。
- 所有 .ps1 文件为 UTF-8 BOM + CRLF。

## 用法

双击 E:/desktop_fast/awa/e-acc.lnk 启动（真 .lnk 快捷方式，无终端窗口），或右键 e-acc.ps1 用终端运行。

五个标签页：

1. 内网连接：导入 .conf，连接/断开隧道，查看状态。连接必须先把 authorized 设为 true。
2. 链路优化：选目标测延迟/端口，优选 DNS，探测 MTU，TCP 调优建议；「全站诊断（鹰角优先）」批量测全部域名（鹰角排最前）；「开启加速」一键做本机 TCP 调优 + DNS 缓存刷新 + 连接已授权隧道，再点一次可关闭；「网络限制检测」只读判断是否有出站阻断。
3. 网站加速：选站点，生成 preconnect、缓存头、懒加载片段。
4. 高级诊断：逐跳丢包、深度探测、延迟趋势、丢包分布、一键体检、分组诊断、告警阈值、链路评分、智能选点、命令行用法、诊断包、持续监测。
5. 网络体检：网络概览、无线信息、网关基线、网卡吞吐、IPv6 检测、TLS 握手诊断、DNS 解析链（全部只读）。

## v1.9.3 变更（全方位代码优化 · 功能与界面不变）

- **网络配置 3 秒缓存**：一次诊断链路里 `EA-GetNetworkCfg` 会被调用数十次，现读盘后缓存 3 秒；所有写配置函数改完立即调用 `EA-InvalidateNetworkCfg` 失效缓存，读写一致（有回归单测覆盖）。
- **采样统计单遍历**：新增 `EA-SampleStats` 助手，一次遍历算出 N/平均/最小/最大/抖动，替代多处「3 连 Measure-Object 管道 + 独立抖动循环」（Ping 质量统计、逐跳丢包、链路评分、网关基线等全部接入）。
- **延迟趋势错峰并发采样**：样本按间隔异步发出、统一收结果，弱网下总耗时约等于「(样本数-1)×间隔 + 单次超时」而非逐样本累加超时。
- **逐跳探测对象复用**：PingOptions 与探测缓冲区提到循环外，不再每跳重建。
- **落盘统一入口**：全项目 UTF-8 无 BOM 写文件统一走 `EA-WriteUtf8NoBom`，清理散落各处的重复编码对象。
- **杂项修正**：系统代理注册表路径改为标准反斜杠写法；`EA-SetAlertSettings` 清理死代码；加速状态提示只读一次状态文件（原来读两次）。
- **单测扩容**：新增采样统计、缓存失效回归、统一落盘、并发趋势等断言（190+ 项全过）。

## v1.9.2 变更（界面大改版 · 150% DPI 适配 · 主按钮修复）

- **DPI 自适应缩放**：按系统 DPI 与屏幕工作区计算缩放系数（例：150% 屏 → 1.5x），先记录 96-DPI 基准边界、放大窗体后统一套用；布局坐标与字体（像素单位）同步缩放，150% 缩放下不再挤压、裁切、错位。
- **修复 11 处主按钮不可见**：`New-Button '测延迟' 390 16 100 $true` 把 `$true` 传进了 `$H` 位置（按钮高度变成 1px），导致「测延迟 / 全站诊断（鹰角优先） / 开启加速 / 导出报告 / 扫描已装软件 / 逐跳丢包 / 一键体检 / 智能选点 / 持续监测 / 网络概览 / 连接」全部消失。现全部按 `W 34 $true` 正确构造并着色为蓝色主按钮。
- **顶栏重绘**：应用图标 + 标题 + 副标题，右侧操作区（一键开启加速 / 设置 / 版本号 / 检查更新 / 只读诊断胶囊），底部渐变装饰条。
- **标签页自绘**：选中项主题色加粗 + 底部指示条；Tab 宽度与内边距随缩放。
- **圆角卡片与按钮**：卡片 14px 圆角描边、按钮 8px 圆角、徽章胶囊形，全部在缩放后重新计算。
- **提示文案与布局收敛**：缩短并重排链路优化 / 高级诊断提示文字，修复超出卡片被裁切；页脚品牌图随缩放。

## v1.9.1 变更（修复扫描已装软件崩溃 + 后台并发扫描）

修复「扫描已装软件」的致命输出错误与卡顿：

- **修复崩溃**：不可达端点分支的格式化字符串写成了 `{'无响应',6}`，一旦有任何端点不通就抛 `FormatError`，整份扫描报告拿不到。改为正常对齐输出（`无响应`）。
- **并发探测**：20 个域名由「串行 ICMP→TCP，每个最多 2×超时」改为「全部 ICMP 同时发 + 没通的同时 TCP 回退」，实测 20 域名约 1.3 秒（旧版 15 域名要 4.6 秒）。
- **后台扫描**：GUI 里扫描改走后台 runspace，不再冻结窗口；扫描期间按钮禁用并显示「扫描中…」，完成后恢复；避免重复点击。
- **输出更完整**：给出命中软件数 / 端点数 / 并发耗时 / 不通端点清单 / 未匹配软件清单；报告落盘 `logs\appscan-latest.txt` 并自动收入脱敏诊断包。
- **映射扩容**：软件→官方域名映射由 34 项扩到 51 项（Telegram、钉钉、飞书、WPS、百度网盘、迅雷、OBS、Blender、Node.js、Python、Docker、NVIDIA、7-Zip、VLC、Razer、Logitech 等）。
- **性能**：软件列表 60 秒缓存，扫描完紧接着点「加入诊断清单」不再重复枚举注册表。
- **命令行**：新增 `-Command appscan`（可用 `-TimeoutMs` 指定单点超时），帮助文案同步。

## v1.9.0 变更（本机网络体检 · 对标 NetSetMan / SSL Labs / dig / GlassWire / IPv6）

新增第 5 个标签页「网络体检」，全部只读，不改 DNS/路由/代理/hosts，不转发流量：

| 能力 | 对标 | 说明 |
|---|---|---|
| 网络概览 | NetSetMan / Windows 网络面板 | 活动网卡（有线/无线）、IPv4、网关、DNS、链路速率、主用出口、系统代理、hosts 条数、IPv6 概况 |
| 无线信息 | Wi-Fi Analyzer | SSID、频段、信道、信号（含 RSSI）、协议、协商速率；信号强弱判定与 2.4G 提示 |
| 网关体检 | PingPlotter 第一跳基线 | 先测本机→网关，再测本机→目标，区分「Wi-Fi/网线/路由器问题」与「上游问题」 |
| HTTPS 握手诊断 | SSL Labs / curl -w | DNS→TCP→TLS 分段耗时、TLS 版本与套件、证书主体/签发者/到期天数与告警；只握手不发 HTTP 请求 |
| DNS 解析链 | dig / GRC DNS Benchmark | 系统 DNS 与候选公共 DNS 的 A 记录对照、耗时、一致性、私网/回环地址提醒 |
| 网卡吞吐 | GlassWire / 任务管理器 | 采样窗口内各网卡真实上下行，判断链路是否被占用（明确不是带宽测速） |
| IPv6 检测 | IPv6 测试站 | 全局地址、默认路由、IPv6 DNS、可达性探测与「有地址不可达导致首包慢」判定 |

其他：
- 一键体检新增 `[本机]` 主用出口与 `[网关]` 基线两段。
- 脱敏诊断包纳入 7 个新体检输出（netinfo/wifi/gateway/tls/dnschain/throughput/ipv6-latest.txt）。
- 命令行新增 `netinfo / wifi / gateway / tls / dnschain / throughput / ipv6`；更新白名单补 `e-acc-netdiag.ps1`。

## v1.8.0 变更（代码优化 · 多平台构建 · 对标竞品）
- 品牌口径：每页底部「幻鹰重构」logo 点击跳 `https://phantalcon.pages.dev/`（新标签页），与全站一致；「锋刃奇点」保持纯图。
- 平台警告：ARM64 / macOS 构建在界面顶部常驻黄色警告条；下载站与 Release 说明同步标注「开发者仅使用 Win64 平台，ARM/mac 未测试」。
- 代码修复：无响应目标不再排在全站诊断结果最前；深度探测按配置端口执行；HTML 报告版本号不再写死 v1.4.0；TCP 调优前自动留快照；更新白名单补齐图标资源；CLI 帮助与命令同步。
- 性能：链路评分与智能选点改为并发 ICMP 采样，超时不再串行累加；抽取公共评分与下拉框刷新函数。
- 对标竞品新增：一键脱敏诊断包（对标 Cloudflare Diagnostics / WinMTR）、持续监测留证与阈值告警（对标 PingPlotter 时间轴）、评分可解释口径（采样次数/间隔/测量方式，对标 biubiu 指标一致性教训）。
- 多平台：GitHub Actions 在 `windows-11-arm` 构建 ARM64 安装包、`macos-latest` 构建 macOS 原生 `.app`（`mac/e-acc_mac.py`，同样只读、清单白名单、不代理）。

## v1.5.0 变更

- 全新品牌标识：几何化「速度 e」＋三条疾驰线＋链路节点，深蓝科技调。
- 交付纯矢量 SVG（字形转 path，跨设备一致）＋ PNG 母版＋ Windows 多尺寸图标。
- 程序图标、下载站 favicon/页头、小蓝页产品图标三处统一为新 logo。
- 顺手修掉下载站遗留的 bat 启动说明（已无 bat，改用无终端快捷方式）。

## v1.4.0 变更（对标同类网络诊断工具）

链路页新增 5 个只读诊断能力，全部不代理、不绕网、不修改系统设置：

- 路由追踪（ traceroute 逐跳，定位延迟/丢包发生在哪一跳）
- Ping 质量统计（20 次连续 Ping，丢包率 / 抖动 Jitter / 标准差 / 最小平均最大）
- DNS 批量基准（全部候选 DNS 的响应延迟 + 域名解析成功率对比，不修改系统 DNS）
- 本机连接与监听端口（TCPView 类，只读看连接表和占用进程）
- 诊断报告导出（HTML / TXT，打包诊断目标清单 + 诊断日志 + 审计日志）

对标对象：PingPlotter / WinMTR（路由追踪、丢包抖动）、GRC DNS Benchmark（DNS 基准）、TCPView / NetStat Agent（连接表）、WinMTR（报告导出）。

## v1.3.0 变更

- 新增系统托盘固定图标：关闭窗口只是收进托盘（不退出），双击托盘图标随时唤起，右键菜单「打开主界面 / 一键开启加速 / 退出」。
- 重复双击快捷方式不会开第二个实例，而是唤醒托盘里已有的窗口。
- 说明：Windows 11 不允许程序自行 pin 到任务栏，那是用户手动右键动作；托盘常驻是程序能可靠控制的"固定"方式。

## v1.1.1 变更

- 链路页新增「网络限制检测」：只读探测默认网关、DNS、TCP 443 直连和系统代理，给出阻断现象判定；不修改代理/hosts，不提供绕过方案。

## v1.1.0 变更

- 链路页输出区可正常向下滚动；netsh 中文输出不再乱码。
- 删除顶栏重复文案；网站加速页按钮不再重叠。
- 新增「开启加速 / 关闭加速」，严守不代理、不绕网红线，全程写审计。
- 每个页面底部加入幻鹰重构 + 锋刃奇点品牌图。

## 配置字段

- tunnels.json：authorized=true 才允许连接；导入默认 false。
- network.json：owned=true（自有，全功能）或 public=true（公开只读诊断）；dnsServers 候选 DNS；mtuProbeHost 探测主机。
- sites.json：group 分组，preconnect 预解析域名数组，cacheDays 缓存天数。

## 自动更新

- 启动时（version.json 里 `checkOnStart=true`）后台静默检查 GitHub Releases 最新版本，发现新版本在底部状态栏提示。
- 点顶栏「检查更新」查看更新说明，确认后下载 release 里的 `e-acc.zip` 并覆盖程序文件。
- 更新安全红线：只覆盖程序白名单文件（e-acc.ps1 / README / version.json / 启动 bat / modules / tests），覆盖前先备份原文件到 `logs/backup-<时间戳>/`；**你的 `config/` 和 `logs/` 数据永不覆盖**。
- 更新需重启 e-acc 生效；版本字段在顶栏显示为 `v<版本号>`。
- 无网络或检查失败时静默跳过，不影响工具正常使用。

## 发布（维护者）

仓库地址 https://github.com/MC-Creator-Jerry/e-acc（公开）。本地 `_publish.py` 一键完成：push 全部文件 → 打 zip → 建 Release → 上传 `e-acc.zip`（用 git 本地凭据，绕过 TLS 吊销问题）。

版本采用三段式 `v主.次.补丁`（如 v1.0.0）。发布流程：
1. 改 `version.json` 的 `version`；
2. 把全部项目文件打成 zip（含 `e-acc.ps1` 在根目录）；
3. push 到 GitHub main 分支；
4. 建 Release，tag = `v<版本号>`，上传 zip 为 release asset（文件名必须是 `e-acc.zip`，与 `version.json` 的 `releaseAsset` 一致）。

## 审计

连接/断开/应用调优、程序更新都写入 logs/audit.log，含时间、动作、对象。只读诊断不写日志。
