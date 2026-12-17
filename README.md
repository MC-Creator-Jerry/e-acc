# e-acc

本地 Windows 网络工具箱。三个模块，全部在本机运行，不代理外部流量。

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

三个标签页：

1. 内网连接：导入 .conf，连接/断开隧道，查看状态。连接必须先把 authorized 设为 true。
2. 链路优化：选目标测延迟/端口，优选 DNS，探测 MTU，TCP 调优建议；「全站诊断（鹰角优先）」批量测全部域名（鹰角排最前）；「开启加速」一键做本机 TCP 调优 + DNS 缓存刷新 + 连接已授权隧道，再点一次可关闭；「网络限制检测」只读判断是否有出站阻断。
3. 网站加速：选站点，生成 preconnect、缓存头、懒加载片段。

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
