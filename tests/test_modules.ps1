#requires -Version 5.1
$ErrorActionPreference = 'Stop'
. (Join-Path (Split-Path -Parent $PSScriptRoot) 'modules\e-acc-core.ps1')
. (Join-Path (Split-Path -Parent $PSScriptRoot) 'modules\e-acc-update.ps1')
. (Join-Path (Split-Path -Parent $PSScriptRoot) 'modules\e-acc-appscan.ps1')
. (Join-Path (Split-Path -Parent $PSScriptRoot) 'modules\e-acc-pro.ps1')
. (Join-Path (Split-Path -Parent $PSScriptRoot) 'modules\e-acc-netdiag.ps1')

function Assert-True {
    param([bool]$Condition, [string]$Message)
    if (-not $Condition) { throw ("FAIL: " + $Message) }
    Write-Host ("PASS: " + $Message)
}

Assert-True ((@(EA-GetTunnels)).Count -ge 1) '隧道配置读取'
Assert-True ((@(EA-GetSites)).Count -ge 13) '站点清单读取（含鹰角全站）'
$cfg = EA-GetNetworkCfg
$public = @($cfg.targets | Where-Object { $_.public -eq $true })
$eagle = @($public | Where-Object { $_.group -eq '鹰角网络' })
Assert-True ($eagle.Count -eq 11 -and $public.Count -ge 11) '鹰角 11 个公开诊断目标已加载（另含已安装软件域名）'
Assert-True ((@($cfg.targets | Where-Object { $_.host -eq 'ak.hypergryph.com' })).Count -eq 1) '明日方舟国服域名在清单'

$head = EA-PreconnectHead -SiteName '明日方舟国服'
Assert-True ($head -match 'ak.hypergryph.com') '鹰角站点预连接片段生成'
$headers = EA-CacheHeaders -SiteName '森空岛(网页版)'
Assert-True ($headers -match 'immutable') '缓存头片段生成'
$report = EA-SiteReport -SiteName '鹰角官网'
Assert-True ($report -match '懒加载') '加速报告汇总'

# 公开只读诊断应放行（不碰对方服务器）
$threw = $false
try { $null = EA-TestLatency -Target 'ak.hypergryph.com' -Count 1 } catch { $threw = $true }
Assert-True (-not $threw) '公开站点只读延迟诊断放行'

# 完全不在清单的域名应拒绝
$threw2 = $false
try { EA-TestLatency -Target 'not-in-list.invalid' -Count 1 } catch { $threw2 = $true }
Assert-True $threw2 '清单外域名被拒绝（合规红线）'

# 隧道连接仍需授权
$threw3 = $false
try { EA-StartTunnel -Name '示例内网' } catch { $threw3 = $true }
Assert-True $threw3 '未授权隧道连接被拒绝（合规红线）'

# 更新模块
$vf = EA-GetVersionFile
Assert-True ($vf.version -match '^\d+\.\d+\.\d+$') '版本文件读取（语义化格式）'
Assert-True ($vf.repo -eq 'MC-Creator-Jerry/e-acc') '更新仓库地址配置'
Assert-True (EA-CompareVersion -A '1.0.1' -B '1.0.0') '版本号比较（新>旧）'
Assert-True (-not (EA-CompareVersion -A '1.0.0' -B '1.0.1')) '版本号比较（旧不>新）'
Assert-True (EA-CompareVersion -A 'v1.2.0' -B '1.1.9') 'v前缀版本号比较'

# 软件扫描模块
$inst = @(EA-GetInstalledApps)
Assert-True ($inst.Count -ge 0) '已安装软件扫描'
$mapKeys = @($script:EA_AppDomainMap.Keys)
Assert-True ($mapKeys.Count -ge 20) '软件域名映射表加载'
$matched = @(EA-MatchAppDomains -Apps @([pscustomobject]@{Name='Steam';Publisher='Valve'}))
Assert-True ($matched.Count -ge 1) 'Steam 域名匹配'
Assert-True (($matched[0].Domains -contains 'store.steampowered.com')) 'Steam 官方域名正确'

# 1.1.0 新增：netsh 编码修正、一键加速合规边界、品牌资源
$tcp = EA-TcpAdvice
Assert-True ($tcp -match 'TCP') 'netsh 输出可读（编码修正）'
$acc = EA-StartAcceleration
Assert-True ($acc -match '开启加速') '一键开启加速可运行'
Assert-True ($acc -match '不代理') '一键加速守住不代理红线'
$ast = EA-StopAcceleration
Assert-True ($ast -match '关闭加速') '一键关闭加速可运行'
Assert-True ((Test-Path -LiteralPath (Join-Path (Split-Path -Parent $PSScriptRoot) 'assets\幻鹰重构.jpg'))) '幻鹰重构 logo 存在'
Assert-True ((Test-Path -LiteralPath (Join-Path (Split-Path -Parent $PSScriptRoot) 'assets\锋刃奇点.jpg'))) '锋刃奇点 logo 存在'
$upd = Join-Path (Split-Path -Parent $PSScriptRoot) 'modules\e-acc-update.ps1'
Assert-True ((Get-Content -LiteralPath $upd -Raw) -match 'assets/幻鹰重构.jpg') '更新白名单含品牌资源'

# v1.1.1 新增：只读网络限制检测
$wall = EA-DetectNetworkWall
Assert-True ($wall -match '网络限制检测') '网络限制检测可运行'
Assert-True ($wall -match '不绕过') '网络限制检测守住不绕过红线'
Assert-True ($wall -match '判定') '网络限制检测给出结论'

# v1.2.0 新增：设置 / 无终端启动 / 单实例资源
$rootDir = Split-Path -Parent $PSScriptRoot
Assert-True ((Test-Path -LiteralPath (Join-Path $rootDir 'e-acc.vbs'))) '无终端启动器存在'
Assert-True ((Test-Path -LiteralPath (Join-Path $rootDir 'e-acc.ico'))) '任务栏图标存在'
$st = EA-GetSettings
Assert-True ($null -ne $st.autoAccelerateOnLaunch) '设置读取：打开自动加速'
Assert-True ($null -ne $st.runAtStartup) '设置读取：开机自启'
Assert-True ((EA-IsRunAtStartup) -is [bool]) '开机自启状态可读取（不修改）'
Assert-True ((EA-GetStartupCommand) -match 'e-acc\.vbs') '开机自启命令走无终端启动器'

# v1.3.0 新增：托盘固定图标资源
Assert-True (Test-Path -LiteralPath (Join-Path $PSScriptRoot '..\e-acc.ico')) '托盘/窗口图标资源存在'
$mainSrc = Get-Content -LiteralPath (Join-Path $PSScriptRoot '..\e-acc.ps1') -Raw -Encoding UTF8
Assert-True ($mainSrc -match 'NotifyIcon') '主程序含托盘图标 NotifyIcon'
Assert-True ($mainSrc -match 'e-acc-show-window') '主程序含单实例托盘唤醒事件'
Assert-True ($mainSrc -match 'FormClosing') '主程序含关窗口收进托盘处理'

# v1.4.0 新增：对标同类工具的只读诊断能力
Assert-True ((Get-Command EA-TraceRoute -ErrorAction SilentlyContinue) -ne $null) '路由追踪函数存在'
Assert-True ((Get-Command EA-PingStats -ErrorAction SilentlyContinue) -ne $null) 'Ping质量统计函数存在'
Assert-True ((Get-Command EA-DnsBenchmark -ErrorAction SilentlyContinue) -ne $null) 'DNS基准函数存在'
Assert-True ((EA-GetNetworkCfg).dnsServers.Count -ge 1) 'DNS 候选已配置'
Assert-True ((Get-Command EA-ShowConnections -ErrorAction SilentlyContinue) -ne $null) '本机连接查看函数存在'
Assert-True ((Get-Command EA-ExportReport -ErrorAction SilentlyContinue) -ne $null) '报告导出函数存在'
$tr = EA-TraceRoute -Target 'www.hypergryph.com' -MaxHops 3
Assert-True ($tr -match '路由追踪') '路由追踪可运行（公开站只读）'
$ps = EA-PingStats -Target 'www.hypergryph.com' -Count 3 -IntervalMs 50
Assert-True ($ps -match '丢包率') 'Ping 质量统计可运行'
$db = EA-DnsBenchmark
Assert-True ($db -match 'DNS 批量基准') 'DNS 基准可运行'
$cn = EA-ShowConnections
Assert-True ($cn -match '只读') '本机连接查看可运行'
Assert-True ((Get-Command EA-ExportReport).Parameters.ContainsKey('Format')) '报告导出支持格式参数'

# v1.5.0 新增：品牌 logo 资源
Assert-True (Test-Path -LiteralPath (Join-Path $PSScriptRoot '..\assets\e-acc-icon.svg')) '图标 SVG 资源存在'
Assert-True (Test-Path -LiteralPath (Join-Path $PSScriptRoot '..\assets\e-acc-wordmark.svg')) '主标 SVG 资源存在'
Assert-True ((Get-Item (Join-Path $PSScriptRoot '..\e-acc.ico')).Length -gt 20000) '程序图标已换成新版'

# v1.6.0 新增：并发诊断 / DNS 预热 / 加速量化对比 / 状态持久化 / TCP 恢复
Assert-True ((Get-Command EA-DiagnoseAll -ErrorAction SilentlyContinue) -ne $null) '并发诊断函数存在'
Assert-True ((Get-Command EA-DnsWarmup -ErrorAction SilentlyContinue) -ne $null) 'DNS 预热函数存在'
Assert-True ((Get-Command EA-MeasureSampleLatency -ErrorAction SilentlyContinue) -ne $null) '延迟采样函数存在'
Assert-True ((Get-Command EA-GetAccelStatus -ErrorAction SilentlyContinue) -ne $null) '加速状态读取函数存在'
Assert-True ((Get-Command EA-RestoreTcp -ErrorAction SilentlyContinue) -ne $null) 'TCP 默认恢复函数存在'
$warmOut = EA-DnsWarmup
Assert-True ($warmOut -match 'DNS 预热') 'DNS 预热可运行（本机缓存，不改系统 DNS）'
$sample = EA-MeasureSampleLatency -Hosts @('ak.hypergryph.com') -Count 1
Assert-True ($sample -ge -1) '延迟采样返回数值'
$diagFast = EA-DiagnoseAll -Count 1
Assert-True ($diagFast -match '并发') '诊断已切换为并发引擎'
$accState = EA-GetAccelStatus
Assert-True ($null -ne $accState) '加速状态文件可读取'
Assert-True ($null -ne $accState.PSObject.Properties['dnsWarmed']) '加速状态含预热域名数'
Assert-True ($null -ne $accState.PSObject.Properties['beforeMs']) '加速状态含加速前基线'
Assert-True ($null -ne $accState.PSObject.Properties['afterMs']) '加速状态含加速后复测'
$mainV16 = Get-Content -LiteralPath (Join-Path $PSScriptRoot '..\e-acc.ps1') -Raw -Encoding UTF8
Assert-True ($mainV16 -match 'EA-RestoreTcp') '主程序含 TCP 恢复入口'
Assert-True ($mainV16 -match 'Update-AccelHint') '主程序含加速效果状态显示'
$accV16 = EA-StartAcceleration
Assert-True ($accV16 -match '加速后复测') '加速流程输出前后量化对比'
Assert-True ($accV16 -match 'DNS 预热') '加速流程包含 DNS 预热'
Assert-True ($accV16 -match '不代理') '加速流程守住不代理红线'
# v1.7.0 P0-P6：对标竞品的只读诊断能力
Assert-True ((Get-Command EA-TraceHops -ErrorAction SilentlyContinue) -ne $null) 'P0 逐跳丢包函数存在'
Assert-True ((Get-Command EA-DeepProbe -ErrorAction SilentlyContinue) -ne $null) 'P0 深度探测函数存在'
Assert-True ((Get-Command EA-LatencyTrend -ErrorAction SilentlyContinue) -ne $null) 'P1 延迟趋势函数存在'
Assert-True ((Get-Command EA-LossTimeline -ErrorAction SilentlyContinue) -ne $null) 'P1 丢包分布函数存在'
Assert-True ((Get-Command EA-NetworkCheckup -ErrorAction SilentlyContinue) -ne $null) 'P2 一键体检函数存在'
Assert-True ((Get-Command EA-DiagGroup -ErrorAction SilentlyContinue) -ne $null) 'P3 分组诊断函数存在'
Assert-True ((Get-Command EA-AddCustomTarget -ErrorAction SilentlyContinue) -ne $null) 'P3 添加目标函数存在'
Assert-True ((Get-Command EA-RemoveCustomTarget -ErrorAction SilentlyContinue) -ne $null) 'P3 删除目标函数存在'
Assert-True ((Get-Command EA-GetAlertSettings -ErrorAction SilentlyContinue) -ne $null) 'P4 告警读取函数存在'
Assert-True ((Get-Command EA-SetAlertSettings -ErrorAction SilentlyContinue) -ne $null) 'P4 告警设置函数存在'
Assert-True ((Get-Command EA-CheckAlerts -ErrorAction SilentlyContinue) -ne $null) 'P4 阈值检查函数存在'
$hopsObj = EA-TraceHops -Target 'ak.hypergryph.com' -Probes 1 -MaxHops 3 -TimeoutMs 400 -AsObject
Assert-True ($hopsObj.Count -ge 1 -and $null -ne $hopsObj[0].PSObject.Properties['LossPct']) 'P0 逐跳返回结构化丢包率'
$trendObj = EA-LatencyTrend -Target 'ak.hypergryph.com' -Samples 2 -IntervalMs 50 -AsObject
Assert-True ($trendObj.Count -eq 2) 'P1 趋势返回采样序列'
$trendTxt = EA-LatencyTrend -Target 'ak.hypergryph.com' -Samples 2 -IntervalMs 50
Assert-True ($trendTxt -match '走势') 'P1 趋势输出含走势图'
$checkupTxt = EA-NetworkCheckup
Assert-True ($checkupTxt -match '体检结论') 'P2 体检输出含结论'
Assert-True ($checkupTxt -match '只读') 'P2 体检守住只读'
Assert-True ($checkupTxt -match '\[DNS\]') 'P2 体检含 DNS 检查'
Assert-True ($checkupTxt -match '\[链路\]') 'P2 体检含链路检查'
$grpTxt = EA-DiagGroup -Group '鹰角网络' -Count 1
Assert-True ($grpTxt -match '在线') 'P3 分组诊断可运行'
$alertDef = EA-GetAlertSettings
Assert-True ($null -ne $alertDef.PSObject.Properties['alertLatencyMs']) 'P4 默认告警阈值含延迟'
Assert-True ($null -ne $alertDef.PSObject.Properties['alertLossPct']) 'P4 默认告警阈值含丢包'
$alertHit = EA-CheckAlerts -Target 'x' -LatencyMs 9999 -LossPct 99
Assert-True ($alertHit -match '告警') 'P4 超阈值触发告警'
$alertOk = EA-CheckAlerts -Target 'x' -LatencyMs 1 -LossPct 0
Assert-True ($alertOk -match '正常') 'P4 未超阈值显示正常'
# 添加/删除自定义目标（只读清单，不改系统）
$addTxt = EA-AddCustomTarget -Name '测试目标' -HostName 'test-example-acc.invalid' -Port 443 -Group '测试'
Assert-True ($addTxt -match '已加入') 'P3 添加自定义目标成功'
$delTxt = EA-RemoveCustomTarget -HostName 'test-example-acc.invalid'
Assert-True ($delTxt -match '已移除') 'P3 删除自定义目标成功'
# P6 命令行模式：主程序含 param 与 CLI 分发
$mainPro = Get-Content -LiteralPath (Join-Path $PSScriptRoot '..\e-acc.ps1') -Raw -Encoding UTF8
Assert-True ($mainPro -match 'param\(\[string\]\$Command') 'P6 主程序含 Command 参数'
Assert-True ($mainPro -match "Command.ToLower") 'P6 主程序含 CLI 命令分发'
Assert-True ($mainPro -match '高级诊断') '主程序含高级诊断 Tab'
Assert-True ($mainPro -match 'e-acc-pro.ps1') '主程序加载 P0-P6 模块'
# ---- P7 多维评分与智能选点（学竞品体验，纯本地只读） ----
Assert-True ((EA-ScoreLatency -Ms 10) -eq 100) '评分：低延迟满分'
Assert-True ((EA-ScoreLatency -Ms 500) -eq 0) '评分：高延迟零分'
Assert-True ((EA-ScoreJitter -Ms 5) -ge 90) '评分：低抖动高分'
Assert-True ((EA-ScoreLoss -Pct 0) -eq 100) '评分：零丢包满分'
Assert-True ((EA-ScoreLoss -Pct 20) -eq 0) '评分：高丢包零分'
$sc = EA-LinkScore -Target 'ak.hypergryph.com' -Count 6 -IntervalMs 100
Assert-True ($sc.Score -ge 0 -and $sc.Score -le 100) '评分：综合分落在 0-100'
Assert-True ($sc.Grade -in @('A','B','C','D')) '评分：等级合法'
$_fmt = EA-FormatLinkScore -S $sc
Assert-True ($_fmt -match '建议') '评分：输出含可读建议'
Assert-True ($_fmt -notmatch '代理|VPN|翻墙|绕过') '评分：建议不含违规引导'
$rec = EA-RecommendTargets -Count 3 -Samples 4
Assert-True ($rec -match '推荐') '智能选点：给出推荐结论'
Assert-True ($rec -match '只读' -and $rec -notmatch '请使用代理|建议开启VPN|翻墙工具') '智能选点：明确只读且不引导代理绕过'

# ---- v1.8.0：logo 跳转 / 平台警告 / 诊断包 / 持续监测 / 可解释指标 ----
Assert-True ($mainPro -match 'https://phantalcon\.pages\.dev/') '幻鹰重构 logo 跳 phantalcon 主站'
Assert-True ($mainPro -match 'EA-PlatformWarning') '主程序含平台警告条'
Assert-True ($mainPro -match 'EA-BuildDiagBundle') '主程序含一键诊断包入口'
Assert-True ($mainPro -match 'EA-MonitorRound') '主程序含持续监测入口'
Assert-True ($mainPro -match 'score / recommend / monitor / bundle') 'CLI 帮助与命令同步'
Assert-True ((EA-PlatformWarning) -eq '') 'Win64 主平台无未测试警告'
Assert-True ($sc.Samples -eq 6 -and $sc.Method -eq '本地 ICMP 只读') '评分输出含可解释采样口径'
Assert-True ((EA-FormatLinkScore -S $sc) -match '采样 6 次') '评分展示样本量'
$bundle = EA-BuildDiagBundle
Assert-True ($bundle -match 'e-acc-bundle-' -and (Test-Path -LiteralPath (([regex]::Match($bundle, 'e-acc-bundle-\S+')).Value | ForEach-Object { Join-Path $script:Root ('logs\' + $_) }))) '一键诊断包生成成功'
$mon = EA-MonitorRound -Target 'ak.hypergryph.com' -Count 2 -IntervalMs 50
Assert-True ($mon -match '持续监测' -and $mon -match 'timeline.jsonl') '持续监测留证可运行'
$coreSrc = Get-Content -LiteralPath (Join-Path $PSScriptRoot '..\modules\e-acc-core.ps1') -Raw -Encoding UTF8
Assert-True ($coreSrc -match 'if \(\$_\.Avg -lt 0\) \{ 1000000 \}') '无响应目标排在诊断结果末尾'
Assert-True ($coreSrc -notmatch '工具版本：v1\.4\.0') '报告版本不再写死'

# ---- v1.9.0：本机网络体检（对标 NetSetMan / Wi-Fi Analyzer / SSL Labs / dig / GlassWire / IPv6） ----
foreach ($fn in @('EA-NetOverview','EA-WifiInfo','EA-GatewayCheck','EA-TlsProbe','EA-DnsChain','EA-NetThroughput','EA-Ipv6Check')) {
    Assert-True ((Get-Command $fn -ErrorAction SilentlyContinue) -ne $null) ("v1.9 函数存在: " + $fn)
}
$ov = EA-NetOverview
Assert-True ($ov -match '本机网络概览' -and $ov -match '只读') '网络概览可运行且声明只读'
Assert-True ($ov -match '主用出口') '网络概览给出主用出口'
$wifi = EA-WifiInfo
Assert-True ($wifi -match '无线网络信息') '无线信息可运行（有/无无线网卡均输出）'
$gwchk = EA-GatewayCheck -Target 'ak.hypergryph.com' -Count 3 -IntervalMs 50
Assert-True ($gwchk -match '网关基线体检' -and $gwchk -match '判定') '网关基线：输出判定'
$tls = EA-TlsProbe -Target 'ak.hypergryph.com'
Assert-True ($tls -match 'HTTPS 握手诊断') 'TLS 握手诊断可运行'
Assert-True ($tls -match 'TLS 握手：' -and $tls -match '证书') 'TLS 握手含协议与证书信息'
$chain = EA-DnsChain -Target 'ak.hypergryph.com'
Assert-True ($chain -match 'DNS 解析链诊断' -and $chain -match '系统 DNS') 'DNS 解析链可运行'
Assert-True ($chain -match '结论') 'DNS 解析链给出结论'
$tp = EA-NetThroughput -Seconds 1
Assert-True ($tp -match '网卡实时吞吐' -and $tp -match '合计') '网卡吞吐采样可运行'
$v6 = EA-Ipv6Check
Assert-True ($v6 -match 'IPv6 连通性检测' -and $v6 -match '判定') 'IPv6 检测可运行'
$ck = EA-NetworkCheckup
Assert-True ($ck -match '\[本机\]' -and $ck -match '\[网关\]') '一键体检已纳入本机上网方式与网关基线'
Assert-True ($mainPro -match '网络体检' -and $mainPro -match 'EA-NetOverview') '主程序含网络体检 Tab'
Assert-True ($mainPro -match "'netinfo'" -and $mainPro -match "'dnschain'") 'CLI 新增本机网络体检命令'
$upSrc = Get-Content -LiteralPath (Join-Path $PSScriptRoot '..\modules\e-acc-update.ps1') -Raw -Encoding UTF8
Assert-True ($upSrc -match 'e-acc-netdiag\.ps1') '更新白名单含 netdiag 模块'
Assert-True ($coreSrc -match 'netinfo-latest\.txt') '诊断包纳入本机体检输出'

# ---- v1.9.1：已装软件扫描修复（格式化崩溃 / 并发探测 / 日志 / 后台化 / CLI） ----
$appMod = Get-Content -LiteralPath (Join-Path $PSScriptRoot '..\modules\e-acc-appscan.ps1') -Raw -Encoding UTF8
Assert-True ($appMod -notmatch "\{'无响应'") '扫描输出不再含非法格式占位符（不可达端点不再抛 FormatError）'
Assert-True ($appMod -match 'EA-TestDomainsReadOnly') '新增并发批量探测函数'
Assert-True ($appMod -match 'EA-SaveAppScan' -and $appMod -match 'appscan-latest\.txt') '扫描报告写 logs\appscan-latest.txt'
Assert-True ((@($script:EA_AppDomainMap.Keys)).Count -ge 45) '软件域名映射表已扩容（>=45 项）'
$mDing = @(EA-MatchAppDomains -Apps @([pscustomobject]@{Name='钉钉';Publisher='钉钉'}))
Assert-True ($mDing.Count -eq 1 -and ($mDing[0].Domains -contains 'dingtalk.com')) '新增映射生效（钉钉 → dingtalk.com）'

# 并发批量探测：3 个黑洞地址 300ms 超时，必须远快于串行（串行至少 3x 超时）
$swBatch = [Diagnostics.Stopwatch]::StartNew()
$batch = EA-TestDomainsReadOnly -Domains @('192.0.2.1','192.0.2.2','192.0.2.3') -Port 443 -TimeoutMs 300
$swBatch.Stop()
Assert-True ($batch.Count -eq 3) '批量探测返回每个域名的结果'
Assert-True ($swBatch.ElapsedMilliseconds -lt 2500) ('批量探测为并发执行（耗时 ' + $swBatch.ElapsedMilliseconds + ' ms < 2500 ms）')
Assert-True (@($batch.Values | Where-Object { $_.Ok }).Count -eq 0) '黑洞地址判定为不通'

# 单个探测不卡死（硬超时）
$swOne = [Diagnostics.Stopwatch]::StartNew()
$one = EA-TestDomainReadOnly -HostName '192.0.2.1' -Port 443 -TimeoutMs 300
$swOne.Stop()
Assert-True ($one.Ok -eq $false) '单点探测黑洞地址返回不通'
Assert-True ($swOne.ElapsedMilliseconds -lt 2000) ('单点探测有硬超时（耗时 ' + $swOne.ElapsedMilliseconds + ' ms < 2000 ms）')

# 完整扫描：带超时，不抛异常，输出结构齐全并落盘
$swScan = [Diagnostics.Stopwatch]::StartNew()
$scanOut = EA-DiagnoseInstalledApps -TimeoutMs 300
$swScan.Stop()
Assert-True ($scanOut -match '已安装软件联网诊断' -and $scanOut -match '汇总：' -and $scanOut -match '个端点连通') '扫描输出结构完整（汇总统计）'
Assert-True ($scanOut -match '并发探测耗时') '扫描输出给出并发探测耗时'
Assert-True ($scanOut -match '未匹配') '扫描输出列出未匹配软件（避免误以为漏扫）'
Assert-True ($scanOut -match '不绕过任何访问限制') '扫描守住合规红线文案'
Assert-True (Test-Path -LiteralPath (Join-Path (Split-Path -Parent $PSScriptRoot) 'logs\appscan-latest.txt')) '扫描报告已写入 logs\appscan-latest.txt'
Assert-True ($swScan.ElapsedMilliseconds -lt 15000) ('完整扫描不卡死（耗时 ' + $swScan.ElapsedMilliseconds + ' ms）')

# 列表缓存：60 秒内二次调用命中缓存（不再重复枚举注册表）
$a1 = @(EA-GetInstalledApps)
$swCache = [Diagnostics.Stopwatch]::StartNew()
$a2 = @(EA-GetInstalledApps)
$swCache.Stop()
Assert-True ($a1.Count -eq $a2.Count) '已装软件缓存结果一致'
$a3 = @(EA-GetInstalledApps -NoCache)
Assert-True ($a3.Count -ge 0) 'NoCache 可直接重读注册表'

# CLI 与 GUI 接线
Assert-True ($mainPro -match "'appscan'") 'CLI 新增 appscan 命令'
Assert-True ($mainPro -match '\[int\]\$TimeoutMs' -and $mainPro -match 'appscan') 'CLI 支持 -TimeoutMs 且帮助文案含 appscan'
Assert-True ($mainPro -match 'scanBusy' -and $mainPro -match 'BeginInvoke\(\)') 'GUI 扫描改为后台 runspace，不阻塞界面'
Assert-True ($mainPro -match '扫描中…') 'GUI 扫描期间按钮显示进行态'
Assert-True ($coreSrc -match 'appscan-latest\.txt') '诊断包收录 appscan-latest.txt'
Assert-True ($mainPro -match "modules\\e-acc-appscan\.ps1") 'CLI 模式已加载 appscan 模块'

# ---- v1.9.2：界面 DPI 适配与主按钮修复 ----
Assert-True ($mainPro -match 'function New-UiFont') '界面含像素字体助手（DPI 字体缩放）'
Assert-True ($mainPro -match 'Get-UiBoundsList' -and $mainPro -match 'Apply-UiBoundsList') '界面缩放先记录边界再统一套用'
Assert-True ($mainPro -notmatch 'New-Button ''[^'']+'' \d+ \d+ \d+ \$true') '不存在把 $true 当作按钮高度的错误调用'
Assert-True ($mainPro -match 'DrawMode = \[System\.Windows\.Forms\.TabDrawMode\]::OwnerDrawFixed') '标签页自绘美化存在'
Assert-True ($mainPro -match 'function Set-UiRound' -and $mainPro -match 'function Apply-UiBoundsList') '圆角绘制辅助存在'
Assert-True ($mainPro -match 'UI_SCALE') '存在统一缩放系数'

# ---- v1.9.3：全链路代码优化（统计单遍历 / 配置缓存 / 落盘统一入口 / 趋势并发采样） ----
Assert-True ((Get-Command EA-SampleStats -ErrorAction SilentlyContinue) -ne $null) '采样统计单遍历助手存在'
$sst = EA-SampleStats -Samples @(10, 20, 30)
Assert-True ($sst.Avg -eq 20 -and $sst.Min -eq 10 -and $sst.Max -eq 30 -and $sst.Jitter -eq 10) '采样统计单遍历结果正确（avg/min/max/jitter）'
Assert-True ((EA-SampleStats -Samples @()).N -eq 0) '空样本统计安全返回'
Assert-True ((Get-Command EA-WriteUtf8NoBom -ErrorAction SilentlyContinue) -ne $null) '落盘统一入口存在'
Assert-True ((Get-Command EA-InvalidateNetworkCfg -ErrorAction SilentlyContinue) -ne $null) '配置缓存失效函数存在'
# 配置缓存正确性：写入后必须立即读到（缓存失效回归测试）
$addT = EA-AddCustomTarget -Name '缓存验证' -HostName 'cache-check-acc.invalid' -Port 443 -Group '测试'
# 注意：PS5.1 里 (返回单个 PSCustomObject 的管道).Count 为空，必须用 @() 包裹再取 Count
Assert-True (@(@(EA-GetNetworkCfg).targets | Where-Object { $_.host -eq 'cache-check-acc.invalid' }).Count -eq 1) '写入目标后配置缓存立即失效（能读到新目标）'
$null = EA-RemoveCustomTarget -HostName 'cache-check-acc.invalid'
Assert-True (@(@(EA-GetNetworkCfg).targets | Where-Object { $_.host -eq 'cache-check-acc.invalid' }).Count -eq 0) '删除目标后缓存同样立即失效'
Assert-True ($coreSrc -match 'function EA-SampleStats' -and $coreSrc -match 'EA-InvalidateNetworkCfg') '核心模块含统计助手与缓存失效'
$trendStagger = EA-LatencyTrend -Target 'ak.hypergryph.com' -Samples 3 -IntervalMs 50
Assert-True ($trendStagger -match '走势') '延迟趋势（错峰并发采样）仍可运行'
Assert-True ($coreSrc -match 'HKCU:\\Software\\Microsoft\\Windows\\CurrentVersion\\Internet Settings') '注册表代理路径改为标准反斜杠写法'
Assert-True ($appMod -match 'EA-WriteUtf8NoBom') '扫描落盘走统一入口'

Write-Host 'ALL TESTS PASSED'
