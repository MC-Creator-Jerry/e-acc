#requires -Version 5.1
# e-acc 竞品补齐模块 P0-P6（2026-12-17）
# 红线：只读诊断，不代理/VPN/翻墙/绕网；不改系统 DNS/路由；不拦截连接。
# 依赖 e-acc-core.ps1 已点源（提供 EA-AssertDiag / EA-DiagTargets / EA-ReadJson / EA-WriteAudit 等）。

function EA-ProbePing {
    param([string]$HostName, [int]$TimeoutMs = 1000)
    $p = New-Object System.Net.NetworkInformation.Ping
    try {
        $r = $p.Send($HostName, $TimeoutMs)
        if ($r.Status -eq 'Success') { return [pscustomobject]@{ Ok = $true; Ms = [long]$r.RoundtripTime } }
        return [pscustomobject]@{ Ok = $false; Ms = -1 }
    } catch { return [pscustomobject]@{ Ok = $false; Ms = -1 } }
}

# ---------- P0-1 逐跳丢包与稳定性 ----------
function EA-TraceHops {
    param([string]$Target, [int]$Probes = 4, [int]$MaxHops = 20, [int]$TimeoutMs = 900, [switch]$AsObject)
    EA-AssertDiag -HostName $Target | Out-Null
    $ping = New-Object System.Net.NetworkInformation.Ping
    $targetIps = @()
    try { $targetIps = @([Net.Dns]::GetHostAddresses($Target) | ForEach-Object { $_.IPAddressToString }) } catch { }
    $rows = @()
    for ($ttl = 1; $ttl -le $MaxHops; $ttl++) {
        $opts = New-Object System.Net.NetworkInformation.PingOptions
        $opts.TTL = $ttl
        $buf = New-Object byte[] 32
        $samples = @()
        $lost = 0
        $addr = ''
        for ($p = 1; $p -le $Probes; $p++) {
            try {
                $r = $ping.Send($Target, $TimeoutMs, $buf, $opts)
                if ($r.Status -eq 'Success') {
                    $samples += [long]$r.RoundtripTime
                    if ($r.Address) { $addr = [string]$r.Address }
                } else { $lost++ }
            } catch { $lost++ }
        }
        $lossPct = [math]::Round((100.0 * $lost) / $Probes, 1)
        $avg = -1; $min = -1; $max = -1; $jit = 0
        if ($samples.Count -gt 0) {
            $avg = [math]::Round((($samples | Measure-Object -Average).Average), 1)
            $min = ($samples | Measure-Object -Minimum).Minimum
            $max = ($samples | Measure-Object -Maximum).Maximum
            for ($i = 1; $i -lt $samples.Count; $i++) { $jit += [math]::Abs($samples[$i] - $samples[$i - 1]) }
            $jit = [math]::Round($jit / ($samples.Count - 1), 1)
        }
        $name = $addr
        if ($addr -and -not ($targetIps -contains $addr)) {
            try { $h = ([Net.Dns]::GetHostEntry($addr)).HostName; if ($h) { $name = $h } } catch { }
        }
        $rows += [pscustomobject]@{ Hop = $ttl; Address = $addr; Name = $name; LossPct = $lossPct; Avg = $avg; Min = $min; Max = $max; Jitter = $jit }
        if ($addr -and ($targetIps -contains $addr)) { break }
    }
    if ($AsObject) { return $rows }
    $lines = @("=== 逐跳丢包与稳定性 $Target（每跳 $Probes 次，只读） ===")
    $lines += ("{0,3}  {1,-30} {2,7} {3,8} {4,7} {5,7} {6,7}  {7}" -f '跳', '地址/主机', '丢包%', '平均ms', '最小', '最大', '抖动', '判定')
    $bottleneck = ''
    foreach ($r in $rows) {
        $flag = ''
        if ($r.Avg -lt 0) { $flag = 'ICMP受限' }
        elseif ($r.LossPct -ge 50) { $flag = '高丢包' }
        elseif ($r.Avg -ge 200) { $flag = '高延迟' }
        elseif ($r.Jitter -ge 50) { $flag = '抖动大' }
        if ($flag -and $flag -ne 'ICMP受限' -and -not $bottleneck) { $bottleneck = ("第 {0} 跳 {1}（{2}）" -f $r.Hop, $r.Name, $flag) }
        $nm = [string]$r.Name
        if ($nm.Length -gt 30) { $nm = $nm.Substring(0, 30) }
        $lines += ("{0,3}  {1,-30} {2,7} {3,8} {4,7} {5,7} {6,7}  {7}" -f $r.Hop, $nm, $r.LossPct, $r.Avg, $r.Min, $r.Max, $r.Jitter, $flag)
    }
    $lines += ''
    if ($bottleneck) { $lines += ("瓶颈提示：$bottleneck。中间跳不回 ICMP 不等于丢包，以最后一跳为准。") }
    else { $lines += '瓶颈提示：未发现明显高丢包/高延迟跳；中间跳无响应多为 ICMP 限速，非链路故障。' }
    $text = ($lines -join "`n")
    try { [System.IO.File]::WriteAllText((Join-Path (Split-Path -Parent $EA_LOG_PATH) 'hops-latest.txt'), $text, (New-Object System.Text.UTF8Encoding($false))) } catch { }
    return $text
}

# ---------- P0-2 单目标深度探测 ----------
function EA-DeepProbe {
    param([string]$Target, [int]$Count = 12, [int]$Port = 0)
    $cfgHost = EA-AssertDiag -HostName $Target
    if (-not $Port) { $Port = if ($cfgHost.port) { [int]$cfgHost.port } else { 443 } }
    $lines = @("=== 单目标深度探测 $Target（只读） ===")
    $lines += ''
    $lines += (EA-PingStats -Target $Target -Count $Count -IntervalMs 200)
    $lines += ''
    $lines += (EA-TestPort -Target $Target -Port $Port)
    $lines += ''
    $lines += (EA-TraceHops -Target $Target -Probes 3 -MaxHops 16 -TimeoutMs 800)
    return ($lines -join "`n")
}

# ---------- P1-1 延迟趋势 ----------
function EA-LatencyTrend {
    param([string]$Target, [int]$Samples = 12, [int]$IntervalMs = 500, [switch]$AsObject)
    EA-AssertDiag -HostName $Target | Out-Null
    $pts = @()
    for ($i = 0; $i -lt $Samples; $i++) {
        $r = EA-ProbePing -HostName $Target -TimeoutMs 1200
        $pts += [pscustomobject]@{ Index = $i + 1; Ms = $r.Ms; Ok = $r.Ok; At = (Get-Date -Format 'HH:mm:ss') }
        if ($i -lt $Samples - 1) { Start-Sleep -Milliseconds $IntervalMs }
    }
    if ($AsObject) { return $pts }
    $good = @($pts | Where-Object { $_.Ok })
    $lines = @("=== 延迟趋势 $Target（$Samples 样本，间隔 ${IntervalMs}ms，只读） ===")
    if ($good.Count -eq 0) {
        $lines += '全部丢包：主机不可达或禁 ICMP。'
        $text = ($lines -join "`n")
        try { [System.IO.File]::WriteAllText((Join-Path (Split-Path -Parent $EA_LOG_PATH) 'trend-latest.txt'), $text, (New-Object System.Text.UTF8Encoding($false))) } catch { }
        return $text
    }
    $maxMs = ($good | Measure-Object -Property Ms -Maximum).Maximum
    if ($maxMs -le 0) { $maxMs = 1 }
    $blocks = @([char]0x2581, [char]0x2582, [char]0x2583, [char]0x2584, [char]0x2585, [char]0x2586, [char]0x2587, [char]0x2588)
    $spark = ''
    foreach ($pt in $pts) {
        if ($pt.Ok) {
            $idx = [int][math]::Round(($pt.Ms / $maxMs) * 7)
            if ($idx -lt 0) { $idx = 0 }
            if ($idx -gt 7) { $idx = 7 }
            $spark += [string]$blocks[$idx]
        } else { $spark += '*' }
    }
    $avg = [math]::Round((($good | Measure-Object -Property Ms -Average).Average), 1)
    $minMs = ($good | Measure-Object -Property Ms -Minimum).Minimum
    $worst = $good | Sort-Object -Property Ms -Descending | Select-Object -First 1
    $lines += ("走势：{0}" -f $spark)
    $lossCount = $pts.Count - $good.Count
    $lines += ("最小 {0} ms / 平均 {1} ms / 最大 {2} ms / 抖动 {3} ms / 丢包 {4}/{5}" -f $minMs, $avg, $maxMs, ($maxMs - $minMs), $lossCount, $Samples)
    $lines += ("最差样本：第 {0} 个（{1}），约 {2} ms 处" -f $worst.Index, $worst.At, ($worst.Index * $IntervalMs))
    $lines += '说明：走势图每格代表一个样本，* 为丢包；间歇性抖动看最差样本时刻。'
    $text = ($lines -join "`n")
    try { [System.IO.File]::WriteAllText((Join-Path (Split-Path -Parent $EA_LOG_PATH) 'trend-latest.txt'), $text, (New-Object System.Text.UTF8Encoding($false))) } catch { }
    return $text
}

# ---------- P1-2 丢包时间分布 ----------
function EA-LossTimeline {
    param([string]$Target, [int]$Samples = 20, [int]$IntervalMs = 250)
    EA-AssertDiag -HostName $Target | Out-Null
    $marks = ''
    $lostCount = 0
    $run = 0; $maxRun = 0
    for ($i = 0; $i -lt $Samples; $i++) {
        $r = EA-ProbePing -HostName $Target -TimeoutMs 1000
        if ($r.Ok) { $marks += '.'; $run = 0 }
        else { $marks += 'X'; $lostCount++; $run++; if ($run -gt $maxRun) { $maxRun = $run } }
        if ($i -lt $Samples - 1) { Start-Sleep -Milliseconds $IntervalMs }
    }
    $lossPct = [math]::Round((100.0 * $lostCount) / $Samples, 1)
    $lines = @("=== 丢包时间分布 $Target（$Samples 样本，间隔 ${IntervalMs}ms） ===")
    $lines += ("序列：{0}" -f $marks)
    $lines += ("丢包 {0}/{1} = {2}%，最长连续丢包 {3} 个（约 {4} ms）" -f $lostCount, $Samples, $lossPct, $maxRun, ($maxRun * $IntervalMs))
    if ($maxRun -ge 3) { $lines += '判定：存在集中丢包段，更像短时拥塞或无线干扰；单次随机丢包则多为 ICMP 限速。' }
    else { $lines += '判定：未见集中丢包段。' }
    return ($lines -join "`n")
}

# ---------- P2 一键网络体检 ----------
function EA-NetworkCheckup {
    $lines = @("=== e-acc 一键网络体检（只读，不改任何设置） ===")
    $lines += ("时间：{0}　工具：e-acc" -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'))
    $lines += ''
    $cfg = EA-GetNetworkCfgSafe
    $targets = @(EA-DiagTargets)
    $issues = 0
    # 1. DNS
    $dns = @()
    if ($cfg -and $cfg.dnsServers) { $dns = @($cfg.dnsServers) }
    $dnsLine = if ($dns.Count -gt 0) { ("DNS 候选 {0} 个：{1}" -f $dns.Count, (($dns | ForEach-Object { [string]$_ }) -join ', ')) } else { 'DNS 候选：未配置（不影响上网，仅缺少优选参考）' }
    $lines += ("[DNS]   " + $dnsLine)
    # 2. 端到端质量
    if ($targets.Count -gt 0) {
        $t = [string]$targets[0].host
        $ok = 0; $sum = 0
        for ($i = 0; $i -lt 5; $i++) {
            $r = EA-ProbePing -HostName $t -TimeoutMs 1000
            if ($r.Ok) { $ok++; $sum += $r.Ms }
            Start-Sleep -Milliseconds 120
        }
        $loss = [math]::Round((100.0 * (5 - $ok)) / 5, 1)
        $avg = if ($ok -gt 0) { [math]::Round($sum / $ok, 1) } else { -1 }
        $lines += ("[链路] 样本 {0}：5 次探测成功 {1}，丢包 {2}%，平均 {3} ms" -f $t, $ok, $loss, $avg)
        if ($ok -eq 0) { $lines += '       → 建议：先查本机 Wi-Fi/网线与网关，再查 DNS。'; $issues++ }
        elseif ($loss -ge 20) { $lines += '       → 建议：丢包偏高，查无线干扰/拥塞；中间跳无响应不算丢包。'; $issues++ }
        elseif ($avg -ge 200) { $lines += '       → 建议：延迟偏高，属链路质量而非本工具可优化范围。'; $issues++ }
        else { $lines += '       → 正常。' }
    } else { $lines += '[链路] 无可诊断目标，请在 config/network.json 添加。'; $issues++ }
    # 3. MTU
    try {
        $mtu = EA-TestMtu
        $last = @($mtu -split "`n") | Where-Object { $_ -match '\d' } | Select-Object -Last 1
        $lines += ("[MTU]  " + $(if ($last) { $last.Trim() } else { '探测完成' }))
    } catch { $lines += '[MTU]  探测失败：' + $_.Exception.Message; $issues++ }
    # 4. TCP 全局参数（netsh 中文在部分终端 GBK 乱码，这里只取冒号后的英文值）
    try {
        $tcpRaw = @(& netsh int tcp show global 2>$null)
        $tcpVals = @()
        foreach ($ln in $tcpRaw) {
            if ($ln -match ':\s*(\S+)') { $v = $Matches[1]; if ($v -match '^[A-Za-z0-9_]+$') { $tcpVals += $v } }
        }
        $lines += ("[TCP]  全局参数值：" + $(if ($tcpVals.Count) { ($tcpVals | Select-Object -First 6) -join ', ' } else { '未读取到（非管理员可只读查看）' }))
    } catch { $lines += '[TCP]  读取跳过（非管理员或系统限制）。' }
    # 5. 代理与网墙
    $proxyOn = @([Environment]::GetEnvironmentVariables('Process').GetEnumerator() | Where-Object { $_.Key -match '(?i)proxy' -and $_.Value }).Count
    $lines += ("[代理] 进程级代理环境变量 {0} 个" -f $proxyOn)
    try {
        $wall = EA-DetectNetworkWall
        $wallKey = @($wall -split "`n") | Where-Object { $_ -match '限制|失败|阻断|不可达|代理' } | Select-Object -First 2
        if ($wallKey.Count -gt 0) { $lines += '[环境] ' + (($wallKey | ForEach-Object { $_.Trim() }) -join ' | '); $issues++ }
        else { $lines += '[环境] 未发现明显网络限制（DNS/TCP443/网关/代理）' }
    } catch { $lines += '[环境] 限制检测跳过：' + $_.Exception.Message }
    # 5b. 本机上网方式与网关基线（对标 PingPlotter 第一跳；缺模块时静默跳过）
    try {
        $eg = EA-GetEgressInfo
        if ($eg) {
            $mode = if ($eg.IsWifi) { '无线 Wi-Fi' } else { '有线以太网' }
            $wx = if ($eg.IsWifi -and $eg.WifiSsid) { (" · SSID {0} · 信号 {1}" -f $eg.WifiSsid, $eg.WifiSignal) } else { '' }
            $lines += ("[本机] 主用出口 {0}（{1}）IPv4 {2} → 网关 {3}{4}" -f $eg.Alias, $mode, $(if ($eg.IPv4) { $eg.IPv4 } else { '未知' }), $eg.Gateway, $wx)
            $gwSm = EA-PingSummary -HostName $eg.Gateway -Count 5 -IntervalMs 100 -TimeoutMs 800
            $lines += ("[网关] {0}：收到 {1}/{2} · 丢包 {3}% · 平均 {4} ms" -f $eg.Gateway, $gwSm.Recv, $gwSm.Sent, $gwSm.LossPct, $gwSm.Avg)
            if ($gwSm.Recv -eq 0 -or $gwSm.LossPct -ge 20 -or $gwSm.Avg -ge 30) {
                $lines += '       → 建议：本机到路由器质量差，优先查 Wi-Fi 信号/干扰、网线或路由器负载。'
                $issues++
            }
        }
    } catch { $lines += '[本机] 概览读取跳过' }
    # 6. 加速状态
    try {
        $st = EA-GetAccelStatus
        if ($st -and $st.enabled) { $lines += ("[加速] 运行中：预热 {0} 域名，延迟 {1} ms" -f $st.dnsWarmed, $st.afterMs) }
        else { $lines += '[加速] 未开启（e-acc 不会自动改系统设置）' }
    } catch { $lines += '[加速] 状态未读取' }
    $lines += ''
    if ($issues -eq 0) { $lines += '=== 体检结论：网络状态良好（未发现需处理项） ===' }
    else { $lines += ("=== 体检结论：发现 {0} 项需关注，见上方「→ 建议」 ===" -f $issues) }
    $lines += '说明：全部为只读检查。本工具不代理、不绕网、不改 DNS/路由；加速需你手动开启。'
    $text = ($lines -join "`n")
    $audit = Join-Path (Split-Path -Parent $EA_LOG_PATH) 'checkup-latest.txt'
    try { [System.IO.File]::WriteAllText($audit, $text, (New-Object System.Text.UTF8Encoding($false))) } catch { }
    EA-WriteAudit -Action 'NETWORK_CHECKUP' -Detail ("issues=$issues") | Out-Null
    return $text
}

function EA-GetNetworkCfgSafe {
    try { return EA-GetNetworkCfg } catch { return $null }
}

# ---------- P3-1 分组批量诊断 ----------
function EA-DiagGroup {
    param([string]$Group, [int]$Count = 2)
    $cfg = EA-GetNetworkCfg
    $list = @($cfg.targets | Where-Object { $_.group -eq $Group -and ($_.owned -eq $true -or $_.public -eq $true) })
    if ($list.Count -eq 0) {
        $groups = @($cfg.targets | ForEach-Object { [string]$_.group } | Where-Object { $_ } | Sort-Object -Unique)
        return ("分组 [$Group] 无可诊断目标。现有分组：" + ($groups -join ' / '))
    }
    $lines = @("=== 分组批量诊断 [$Group]（$($list.Count) 个目标，只读） ===")
    $okCount = 0
    foreach ($t in $list) {
        $hostName = [string]$t.host
        $r = EA-ProbePing -HostName $hostName -TimeoutMs 1000
        $port = if ($t.port) { [int]$t.port } else { 443 }
        $lines += ("- {0} ({1}): {2}; :{3} {4}" -f $t.name, $hostName, $(if ($r.Ok) { "$($r.Ms) ms" } else { '无响应' }), $port, $(if ($r.Ok) { '在线' } else { '待查' }))
        if ($r.Ok) { $okCount++ }
    }
    $lines += ("小计：在线 {0}/{1}。" -f $okCount, $list.Count)
    return ($lines -join "`n")
}

# ---------- P3-2 自定义目标增删 ----------
function EA-AddCustomTarget {
    param([string]$Name, [string]$HostName, [int]$Port = 443, [string]$Group = '自定义')
    if (-not $Name -or -not $HostName) { throw '名称与主机不能为空。' }
    if ($HostName -notmatch '^[A-Za-z0-9][A-Za-z0-9.-]{1,252}$') { throw '主机名不合法（仅域名/IP，不允许 * 或路径）。' }
    if ($Port -lt 1 -or $Port -gt 65535) { throw '端口必须在 1-65535。' }
    $cfg = EA-GetNetworkCfg
    $list = @($cfg.targets)
    if (@($list | Where-Object { $_.host -eq $HostName }).Count -gt 0) { throw "目标 $HostName 已存在。" }
    $new = [pscustomobject]@{ name = $Name; host = $HostName; port = $Port; owned = $false; public = $true; group = $Group; custom = $true }
    $cfg.targets = @($list) + @($new)
    $json = $cfg | ConvertTo-Json -Depth 6
    [System.IO.File]::WriteAllText($EA_NETWORK_CONFIG, $json, (New-Object System.Text.UTF8Encoding($false)))
    EA-WriteAudit -Action 'ADD_TARGET' -Detail ("$Name|$HostName|$Port|$Group") | Out-Null
    return "已加入只读诊断清单：$Name (${HostName}:$Port)。"
}

function EA-RemoveCustomTarget {
    param([string]$HostName)
    $cfg = EA-GetNetworkCfg
    $list = @($cfg.targets)
    $t = @($list | Where-Object { $_.host -eq $HostName -and $_.custom -eq $true }) | Select-Object -First 1
    if (-not $t) { throw "未找到可删除的自定义目标 $HostName（内置目标禁止删除）。" }
    $cfg.targets = @($list | Where-Object { $_.host -ne $HostName })
    $json = $cfg | ConvertTo-Json -Depth 6
    [System.IO.File]::WriteAllText($EA_NETWORK_CONFIG, $json, (New-Object System.Text.UTF8Encoding($false)))
    EA-WriteAudit -Action 'REMOVE_TARGET' -Detail $HostName | Out-Null
    return "已移除自定义目标：$HostName。"
}

# ---------- P4 阈值告警 ----------
function EA-GetAlertSettings {
    $def = [pscustomobject]@{ alertLatencyMs = 200; alertLossPct = 10 }
    $o = EA-ReadJson -Path $EA_SETTINGS_CONFIG -Default $null
    $lat = 200; $loss = 10
    if ($o -and $o.PSObject.Properties['alertLatencyMs']) { $lat = [int]$o.alertLatencyMs }
    if ($o -and $o.PSObject.Properties['alertLossPct']) { $loss = [double]$o.alertLossPct }
    return [pscustomobject]@{ alertLatencyMs = $lat; alertLossPct = $loss }
}

function EA-SetAlertSettings {
    param([int]$AlertLatencyMs, [double]$AlertLossPct)
    if ($AlertLatencyMs -lt 10 -or $AlertLatencyMs -gt 10000) { throw '延迟阈值需在 10-10000 ms。' }
    if ($AlertLossPct -lt 0 -or $AlertLossPct -gt 100) { throw '丢包阈值需在 0-100%。' }
    $o = EA-ReadJson -Path $EA_SETTINGS_CONFIG -Default ([pscustomobject]@{})
    if (-not $o -or -not $o.PSObject.Properties['autoAccelerateOnLaunch']) { }
    $ordered = [ordered]@{}
    $ordered['autoAccelerateOnLaunch'] = if ($o -and $o.PSObject.Properties['autoAccelerateOnLaunch']) { [bool]$o.autoAccelerateOnLaunch } else { $false }
    $ordered['runAtStartup'] = if ($o -and $o.PSObject.Properties['runAtStartup']) { [bool]$o.runAtStartup } else { $false }
    $ordered['alertLatencyMs'] = $AlertLatencyMs
    $ordered['alertLossPct'] = $AlertLossPct
    $json = $ordered | ConvertTo-Json -Depth 3
    [System.IO.File]::WriteAllText($EA_SETTINGS_CONFIG, $json, (New-Object System.Text.UTF8Encoding($false)))
    EA-WriteAudit -Action 'SET_ALERTS' -Detail ("latency=$AlertLatencyMs; loss=$AlertLossPct") | Out-Null
    return ("告警阈值已保存：延迟 > {0} ms 或 丢包 > {1}% 触发提示。" -f $AlertLatencyMs, $AlertLossPct)
}

function EA-CheckAlerts {
    param([string]$Target, [double]$LatencyMs, [double]$LossPct)
    $s = EA-GetAlertSettings
    $hits = @()
    if ($LatencyMs -ge 0 -and $LatencyMs -gt $s.alertLatencyMs) { $hits += ("延迟 {0} ms 超阈值 {1} ms" -f $LatencyMs, $s.alertLatencyMs) }
    if ($LossPct -gt $s.alertLossPct) { $hits += ("丢包 {0}% 超阈值 {1}%" -f $LossPct, $s.alertLossPct) }
    if ($hits.Count -eq 0) { return ("[正常] $Target 未触发告警（阈值 {0}ms / {1}%）。" -f $s.alertLatencyMs, $s.alertLossPct) }
    $msg = ("[告警] {0}：{1}" -f $Target, ($hits -join '；'))
    EA-WriteAudit -Action 'ALERT' -Detail $msg | Out-Null
    return $msg
}


# ---------- P7 多维链路评分与智能选点（对标竞品"智能链路优化"，纯本地只读，不转发流量） ----------
function EA-ScoreLatency {
    param([double]$Ms)
    if ($Ms -lt 0) { return 0 }
    if ($Ms -le 20) { return 100 }
    if ($Ms -le 100) { return [math]::Round(100 - (($Ms - 20) / 80) * 40) }
    if ($Ms -le 200) { return [math]::Round(60 - (($Ms - 100) / 100) * 30) }
    if ($Ms -le 400) { return [math]::Round(30 - (($Ms - 200) / 200) * 30) }
    return 0
}
function EA-ScoreJitter {
    param([double]$Ms)
    if ($Ms -lt 0) { return 0 }
    $v = [math]::Round(100 - ($Ms / 100) * 100)
    if ($v -lt 0) { $v = 0 }; if ($v -gt 100) { $v = 100 }
    return $v
}
function EA-ScoreLoss {
    param([double]$Pct)
    if ($Pct -le 0) { return 100 }
    $v = [math]::Round(100 - ($Pct / 20) * 100)
    if ($v -lt 0) { $v = 0 }; if ($v -gt 100) { $v = 100 }
    return $v
}
function EA-ScoreFromSamples {
    param([string]$Target, [array]$Samples, [int]$Total, [int]$IntervalMs = 150)
    if (-not $Samples -or $Samples.Count -eq 0) {
        return [pscustomobject]@{ Target=$Target; Score=0; Grade='D'; AvgMs=-1; JitterMs=-1; LossPct=100; Samples=0; IntervalMs=$IntervalMs; Method='本地 ICMP 只读'; Advice='全部丢包，主机不可达；仅诊断，不做转发' }
    }
    $avg = [math]::Round((($Samples | Measure-Object -Average).Average), 1)
    $jitter = 0
    for ($i = 1; $i -lt $Samples.Count; $i++) { $jitter += [math]::Abs($Samples[$i] - $Samples[$i - 1]) }
    if ($Samples.Count -gt 1) { $jitter = [math]::Round($jitter / ($Samples.Count - 1), 1) }
    $lost = [math]::Max(0, $Total - $Samples.Count)
    $lossPct = [math]::Round(($lost / $Total) * 100, 1)
    $sLat = EA-ScoreLatency -Ms $avg
    $sJit = EA-ScoreJitter -Ms $jitter
    $sLoss = EA-ScoreLoss -Pct $lossPct
    $score = [math]::Round($sLat * 0.5 + $sJit * 0.2 + $sLoss * 0.3)
    $grade = if ($score -ge 85) { 'A' } elseif ($score -ge 70) { 'B' } elseif ($score -ge 50) { 'C' } else { 'D' }
    $advice = switch ($grade) {
        'A' { '链路优秀，无需调整' }
        'B' { '链路良好，可保持' }
        'C' { '延迟/抖动偏高，建议换用更近节点或错峰（只读建议，不改设置）' }
        'D' { '链路较差，建议排查本地网络或联系授权方（不做代理绕行）' }
    }
    return [pscustomobject]@{ Target=$Target; Score=$score; Grade=$grade; AvgMs=$avg; JitterMs=$jitter; LossPct=$lossPct; Samples=$Total; IntervalMs=$IntervalMs; Method='本地 ICMP 只读'; Advice=$advice }
}
function EA-LinkScore {
    param([string]$Target, [int]$Count = 10, [int]$IntervalMs = 150)
    EA-AssertDiag -HostName $Target | Out-Null
    # 并发发出探测、按间隔错峰发起：超时不再串行累加，总耗时大幅下降
    $tasks = @()
    for ($i = 0; $i -lt $Count; $i++) {
        try {
            $p = New-Object System.Net.NetworkInformation.Ping
            $tasks += $p.SendPingAsync($Target, 1500)
        } catch { }
        if ($i -lt $Count - 1 -and $IntervalMs -gt 0) { Start-Sleep -Milliseconds $IntervalMs }
    }
    $samples = @()
    foreach ($t in $tasks) {
        try {
            $r = $t.GetAwaiter().GetResult()
            if ($r.Status -eq 'Success') { $samples += [long]$r.RoundtripTime }
        } catch { }
    }
    return (EA-ScoreFromSamples -Target $Target -Samples $samples -Total $Count -IntervalMs $IntervalMs)
}
function EA-FormatLinkScore {
    param($S)
    $n = if ($S.PSObject.Properties['Samples']) { [int]$S.Samples } else { 0 }
    $iv = if ($S.PSObject.Properties['IntervalMs']) { [int]$S.IntervalMs } else { 0 }
    $m = if ($S.PSObject.Properties['Method']) { [string]$S.Method } else { '本地 ICMP 只读' }
    return ("[{0}] {1}  评分 {2}/100  延迟 {3} ms · 抖动 {4} ms · 丢包 {5}%`n     口径：{6} · 采样 {7} 次 · 间隔 {8}ms（样本量影响可信度）`n     建议：{9}" -f $S.Grade, $S.Target, $S.Score, $S.AvgMs, $S.JitterMs, $S.LossPct, $m, $n, $iv, $S.Advice)
}
function EA-RecommendTargets {
    param([int]$Count = 6, [int]$Samples = 6, [string]$Group = '')
    $cfg = EA-GetNetworkCfg
    $targets = @($cfg.targets | Where-Object { $_.owned -eq $true -or $_.public -eq $true })
    if ($Group) { $targets = @($targets | Where-Object { [string]$_.group -eq $Group }) }
    $targets = @($targets | Select-Object -First $Count)
    if ($targets.Count -eq 0) { return '无可推荐目标。' }
    # 全部目标同时并发采样，避免逐个目标串行等待
    $all = @()
    foreach ($tg in $targets) {
        $h = [string]$tg.host
        for ($i = 0; $i -lt $Samples; $i++) {
            try {
                $p = New-Object System.Net.NetworkInformation.Ping
                $all += [pscustomobject]@{ Target=$h; Task=$p.SendPingAsync($h, 1500) }
            } catch { }
            if ($i -lt $Samples - 1) { Start-Sleep -Milliseconds 60 }
        }
    }
    $byTarget = @{}
    foreach ($item in $all) {
        try {
            $r = $item.Task.GetAwaiter().GetResult()
            if ($r.Status -eq 'Success') {
                if (-not $byTarget.ContainsKey($item.Target)) { $byTarget[$item.Target] = @() }
                $byTarget[$item.Target] += [long]$r.RoundtripTime
            }
        } catch { }
    }
    $rows = @()
    foreach ($tg in $targets) {
        $h = [string]$tg.host
        $vals = if ($byTarget.ContainsKey($h)) { @($byTarget[$h]) } else { @() }
        $rows += (EA-ScoreFromSamples -Target $h -Samples $vals -Total $Samples -IntervalMs 60)
    }
    $sorted = @($rows | Sort-Object -Property Score -Descending)
    if ($sorted.Count -eq 0) { return '采样失败，无可用结果。' }
    $lines = @("=== 智能选点报告（只读采样 $Samples 次/目标，按综合评分排序，不转发任何流量） ===")
    $rank = 1
    foreach ($r in $sorted) {
        $lines += ("{0}. [{1}] {2}  评分 {3}/100  延迟 {4}ms · 抖动 {5}ms · 丢包 {6}%" -f $rank, $r.Grade, $r.Target, $r.Score, $r.AvgMs, $r.JitterMs, $r.LossPct)
        $rank++
    }
    $best = $sorted[0]
    $lines += ("`n推荐：{0}（评分 {1}，等级 {2}）—— {3}" -f $best.Target, $best.Score, $best.Grade, $best.Advice)
    $lines += '说明：本报告仅对已授权/公开目标做只读探测，推荐结果用于诊断参考，不进行任何流量转发或代理。'
    return ($lines -join "`n")
}

# ---------- P8 连续监测留证（对标 PingPlotter 时间轴取证，只读、本地落盘） ----------
function EA-MonitorRound {
    param([string]$Target, [int]$Count = 10, [int]$IntervalMs = 2000)
    EA-AssertDiag -HostName $Target | Out-Null
    $log = Join-Path (Split-Path -Parent $EA_LOG_PATH) 'timeline.jsonl'
    $lines = @("=== 持续监测 $Target（$Count 次 · 间隔 ${IntervalMs}ms · 只读留证） ===")
    for ($i = 0; $i -lt $Count; $i++) {
        $p = EA-ProbePing -HostName $Target -TimeoutMs 1200
        $lat = if ($p.Ok) { [double]$p.Ms } else { -1 }
        $loss = if ($p.Ok) { 0 } else { 100 }
        $rec = [ordered]@{ at=(Get-Date).ToString('yyyy-MM-dd HH:mm:ss'); target=$Target; ms=$lat; lossPct=$loss }
        try { Add-Content -LiteralPath $log -Value ($rec | ConvertTo-Json -Compress) -Encoding UTF8 } catch { }
        if ($p.Ok) { $lines += ("[{0}] {1}  {2} ms" -f $rec.at, $Target, $lat) }
        else { $lines += ("[{0}] {1}  无响应" -f $rec.at, $Target) }
        try {
            $alert = EA-CheckAlerts -Target $Target -LatencyMs $lat -LossPct $loss
            if ($alert -like '[告警]*') { $lines += ('  ' + $alert) }
        } catch { }
        if ($i -lt $Count - 1) { Start-Sleep -Milliseconds $IntervalMs }
    }
    $lines += ("样本已追加到 logs/timeline.jsonl（当前目录累计 $(@(Get-Content -LiteralPath $log -ErrorAction SilentlyContinue).Count) 条）。")
    return ($lines -join "`n")
}
