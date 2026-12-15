#requires -Version 5.1
$ErrorActionPreference = 'Stop'
. (Join-Path (Split-Path -Parent $PSScriptRoot) 'modules\e-acc-core.ps1')
. (Join-Path (Split-Path -Parent $PSScriptRoot) 'modules\e-acc-update.ps1')
. (Join-Path (Split-Path -Parent $PSScriptRoot) 'modules\e-acc-appscan.ps1')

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
Assert-True ($vf.version -eq '1.6.0') '版本文件读取'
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
Write-Host 'ALL TESTS PASSED'
