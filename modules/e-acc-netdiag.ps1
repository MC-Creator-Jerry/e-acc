#requires -Version 5.1
# e-acc 本机网络体检模块（v1.9.0）
# 对标：NetSetMan / Wi-Fi Analyzer（网卡与无线信息）、PingPlotter（网关第一跳基线）、
#       SSL Labs / curl -w（HTTPS 握手分段耗时与证书）、dig / GRC DNS Benchmark（解析链对照）、
#       GlassWire / 任务管理器（网卡实时吞吐）、IPv6 测试站（IPv6 连通性）。
# 合规红线：全部只读；不改 DNS/路由/代理/hosts；不转发流量；不做代理/VPN/翻墙/绕网。

function EA-SaveNetDiag {
    param([string]$FileName, [string]$Text)
    try {
        $dir = Split-Path -Parent $EA_LOG_PATH
        if (-not (Test-Path -LiteralPath $dir)) { return }
        [System.IO.File]::WriteAllText((Join-Path $dir $FileName), $Text, (New-Object System.Text.UTF8Encoding($false)))
    } catch { }
}

function EA-GetNetAdapters {
    $rows = @()
    try { $adapters = @(Get-NetAdapter -ErrorAction Stop | Where-Object { $_.Status -eq 'Up' }) } catch { return @() }
    foreach ($a in $adapters) {
        $ipv4 = ''; $gw = ''; $dns = ''
        try { $ipv4 = (@(Get-NetIPAddress -InterfaceIndex $a.ifIndex -AddressFamily IPv4 -ErrorAction SilentlyContinue | Where-Object { $_.IPAddress -notlike '169.254.*' } | ForEach-Object { [string]$_.IPAddress }) -join ',') } catch { }
        try { $gw = (@(Get-NetRoute -InterfaceIndex $a.ifIndex -DestinationPrefix '0.0.0.0/0' -ErrorAction SilentlyContinue | Sort-Object RouteMetric | ForEach-Object { [string]$_.NextHop } | Select-Object -Unique) -join ',') } catch { }
        try { $dns = (@(Get-DnsClientServerAddress -InterfaceIndex $a.ifIndex -AddressFamily IPv4 -ErrorAction SilentlyContinue | ForEach-Object { @($_.ServerAddresses) } | ForEach-Object { [string]$_ } | Select-Object -Unique) -join ',') } catch { }
        $rows += [pscustomobject]@{
            Name   = [string]$a.Name
            Desc   = [string]$a.InterfaceDescription
            Speed  = [string]$a.LinkSpeed
            Mac    = [string]$a.MacAddress
            IPv4   = $ipv4
            Gateway = $gw
            Dns    = $dns
            IsWifi = ([string]$a.InterfaceDescription -match '(?i)wi-?fi|wireless|wlan|802\.11')
        }
    }
    return $rows
}

function EA-GetDefaultRoute {
    try {
        $r = @(Get-NetRoute -DestinationPrefix '0.0.0.0/0' -ErrorAction Stop | Where-Object { $_.NextHop -and [string]$_.NextHop -ne '0.0.0.0' } | Sort-Object RouteMetric, InterfaceMetric | Select-Object -First 1)
        if ($r.Count -gt 0) {
            return [pscustomobject]@{ IfIndex = [int]$r[0].InterfaceIndex; Alias = [string]$r[0].InterfaceAlias; NextHop = [string]$r[0].NextHop; Metric = [int]$r[0].RouteMetric }
        }
    } catch { }
    return $null
}

function EA-ParseWlanInterfaces {
    $raw = ''
    try { $raw = [string](EA-RunNetshCapture -NetshArgs @('wlan', 'show', 'interfaces')) } catch { return @() }
    if (-not $raw) { return @() }
    $items = @()
    $cur = $null
    foreach ($ln in @($raw -split "`r?`n")) {
        $t = $ln.Trim()
        if (-not $t) { continue }
        $m = [regex]::Match($t, '(?:^|\s)(?:名称|Name)\s*[:：]\s*(.+)$')
        if ($m.Success) {
            if ($cur) { $items += $cur }
            $cur = [pscustomobject]@{ Name = $m.Groups[1].Value.Trim(); Desc = ''; State = ''; SSID = ''; BSSID = ''; Band = ''; Channel = ''; Radio = ''; Auth = ''; RxRate = ''; TxRate = ''; Signal = ''; Rssi = '' }
            continue
        }
        if (-not $cur) { continue }
        $kv = [regex]::Match($t, '^([^:：]+?)\s*[:：]\s*(.*)$')
        if (-not $kv.Success) { continue }
        $k = $kv.Groups[1].Value.Trim()
        $v = $kv.Groups[2].Value.Trim()
        if ($k -match '^(说明|Description)$') { $cur.Desc = $v }
        elseif ($k -match '^(状态|State)$') { $cur.State = $v }
        elseif ($k -eq 'SSID') { $cur.SSID = $v }
        elseif ($k -match '^(AP BSSID|BSSID)$') { $cur.BSSID = $v }
        elseif ($k -match '^(波段|Band)$') { $cur.Band = $v }
        elseif ($k -match '^(通道|信道|Channel)$') { $cur.Channel = $v }
        elseif ($k -match '^(无线电类型|Radio type)$') { $cur.Radio = $v }
        elseif ($k -match '^(身份验证|Authentication)$') { $cur.Auth = $v }
        elseif ($k -match '^接收速率') { $cur.RxRate = $v }
        elseif ($k -match '^传输速率') { $cur.TxRate = $v }
        elseif ($k -match '^(信号|Signal)$') { $cur.Signal = $v }
        elseif ($k -match '^Rssi$') { $cur.Rssi = $v }
    }
    if ($cur) { $items += $cur }
    return $items
}

function EA-GetProxyInfo {
    try {
        $ps = Get-ItemProperty -Path 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings' -ErrorAction Stop
        if ($ps.ProxyEnable -eq 1 -and $ps.ProxyServer) { return ('已启用 (' + [string]$ps.ProxyServer + ')') }
        if ($ps.AutoConfigURL) { return '未启用，但配置了自动配置脚本' }
        return '未启用'
    } catch { return '未启用/未读取到' }
}

function EA-GetEgressInfo {
    $route = EA-GetDefaultRoute
    if (-not $route) { return $null }
    $adapters = @(EA-GetNetAdapters)
    $a = @($adapters | Where-Object { $_.Name -eq $route.Alias }) | Select-Object -First 1
    $w = @(EA-ParseWlanInterfaces | Where-Object { $_.Name -eq $route.Alias }) | Select-Object -First 1
    $ipv4 = ''; $isWifi = $false
    if ($a) { $ipv4 = [string]$a.IPv4; $isWifi = [bool]$a.IsWifi }
    if (-not $isWifi -and $w -and $w.SSID) { $isWifi = $true }
    return [pscustomobject]@{
        Alias      = $route.Alias
        IPv4       = $ipv4
        Gateway    = $route.NextHop
        Metric     = $route.Metric
        IsWifi     = $isWifi
        WifiSsid   = $(if ($w) { [string]$w.SSID } else { '' })
        WifiSignal = $(if ($w) { [string]$w.Signal } else { '' })
        WifiBand   = $(if ($w) { [string]$w.Band } else { '' })
    }
}

function EA-WifiInfo {
    $lines = @('=== 无线网络信息（只读 · netsh wlan） ===')
    $items = @(EA-ParseWlanInterfaces)
    if ($items.Count -eq 0) {
        $lines += '未检测到无线接口（台式机或无线网卡已禁用），或系统 WLAN 服务不可用。'
        $text = ($lines -join "`n")
        EA-SaveNetDiag -FileName 'wifi-latest.txt' -Text $text
        return $text
    }
    foreach ($w in $items) {
        $parts = @()
        if ($w.State) { $parts += [string]$w.State }
        if ($w.SSID) { $parts += ('SSID ' + $w.SSID) }
        if ($w.Band) { $parts += [string]$w.Band }
        if ($w.Channel) { $parts += ('信道 ' + $w.Channel) }
        if ($w.Signal) { $parts += ('信号 ' + $w.Signal) }
        if ($w.Rssi) { $parts += ('RSSI ' + $w.Rssi) }
        if ($w.Radio) { $parts += [string]$w.Radio }
        if ($w.RxRate -or $w.TxRate) {
            $rx = ([string]$w.RxRate -replace '\s*Mbps', '')
            $tx = ([string]$w.TxRate -replace '\s*Mbps', '')
            $parts += ('协商速率 ' + $rx + '/' + $tx + ' Mbps')
        }
        if ($w.Auth) { $parts += [string]$w.Auth }
        $lines += ('- ' + $w.Name + '：' + ($parts -join ' · '))
    }
    $conn = @($items | Where-Object { $_.SSID } | Select-Object -First 1)
    if ($conn.Count -gt 0) {
        $sig = 0
        if ([string]$conn[0].Signal -match '(\d+)') { $sig = [int]$Matches[1] }
        if ($sig -ge 80) { $judge = '信号优秀，适合游戏/会议' }
        elseif ($sig -ge 60) { $judge = '信号良好，偶发抖动可接受' }
        elseif ($sig -ge 40) { $judge = '信号偏弱，延迟抖动风险高（建议靠近路由器或改接网线）' }
        else { $judge = '信号很弱，容易丢包断流（优先改有线或调整路由器位置）' }
        $lines += ("信号判定：{0}% · {1}" -f $sig, $judge)
        if ([string]$conn[0].Band -match '2\.4') { $lines += '提示：当前连接 2.4 GHz 频段，干扰多、速率低；能连 5 GHz 时优先 5 GHz。' }
    }
    $lines += '说明：只读查询，不修改任何无线配置。'
    $text = ($lines -join "`n")
    EA-SaveNetDiag -FileName 'wifi-latest.txt' -Text $text
    return $text
}

function EA-NetOverview {
    $lines = @('=== 本机网络概览（只读 · 不改任何系统设置） ===')
    $lines += ('时间：' + (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'))
    $lines += ''
    $adapters = @(EA-GetNetAdapters)
    if ($adapters.Count -eq 0) {
        $lines += '未读取到活动网卡（Get-NetAdapter 不可用或全部断开）。'
    } else {
        $lines += ("活动网卡（{0} 个）：" -f $adapters.Count)
        foreach ($a in $adapters) {
            $typ = if ($a.IsWifi) { '无线' } else { '有线' }
            $lines += ("  - {0}（{1}）｜{2}｜{3}｜IPv4 {4}｜网关 {5}｜DNS {6}" -f $a.Name, $typ, $a.Desc, $a.Speed, $(if ($a.IPv4) { $a.IPv4 } else { '无' }), $(if ($a.Gateway) { $a.Gateway } else { '无' }), $(if ($a.Dns) { $a.Dns } else { '无' }))
        }
    }
    $egress = EA-GetDefaultRoute
    if ($egress) {
        $ea = @($adapters | Where-Object { $_.Name -eq $egress.Alias }) | Select-Object -First 1
        $eip = if ($ea -and $ea.IPv4) { $ea.IPv4 } else { '未知' }
        $emode = if ($ea -and $ea.IsWifi) { '无线 Wi-Fi' } else { '有线以太网' }
        $lines += ("主用出口：{0}（{1}） {2} → 网关 {3}（路由跃点 {4}）" -f $egress.Alias, $emode, $eip, $egress.NextHop, $egress.Metric)
        $wifi = @(EA-ParseWlanInterfaces | Where-Object { $_.Name -eq $egress.Alias }) | Select-Object -First 1
        if ($wifi -and $wifi.SSID) {
            $lines += ("无线连接：SSID {0} · {1} · 信道 {2} · 信号 {3} · {4} · 协商速率 {5}" -f $wifi.SSID, $wifi.Band, $wifi.Channel, $wifi.Signal, $wifi.Radio, (([string]$wifi.RxRate -replace '\s*Mbps', '') + ' Mbps'))
        }
        $online = @($adapters | Where-Object { $_.Gateway })
        if ($online.Count -gt 1) {
            $lines += ("并存网卡：{0} 个有默认网关，系统按跃点自动选路（当前走 {1}），无需手动调整。" -f $online.Count, $egress.Alias)
        }
        if ($emode -like '*无线*') { $lines += '提示：当前走无线，延迟抖动优先看信号强度与信道占用；有条件接网线最稳。' }
    } else {
        $lines += '主用出口：未找到默认网关（可能未联网）'
    }
    $lines += ('系统代理：' + (EA-GetProxyInfo))
    $hostsPath = Join-Path $env:SystemRoot 'System32\drivers\etc\hosts'
    $hostsN = -1
    try { $hostsN = @(Get-Content -LiteralPath $hostsPath -ErrorAction Stop | Where-Object { $_.Trim() -and $_.Trim() -notmatch '^#' }).Count } catch { $hostsN = -1 }
    $lines += ("hosts 自定义记录：{0} 条（只读，不改 hosts）" -f $(if ($hostsN -ge 0) { $hostsN } else { '未读取到' }))
    $v6n = 0; $v6route = $false
    try {
        $upNames = @($adapters | ForEach-Object { $_.Name })
        $v6n = @(Get-NetIPAddress -AddressFamily IPv6 -ErrorAction SilentlyContinue | Where-Object { ($_.PrefixOrigin -ne 'WellKnown') -and ([string]$_.IPAddress -notmatch '^(fe80|fec0|ff)') -and ($upNames -contains $_.InterfaceAlias) }).Count
        $v6route = @(Get-NetRoute -DestinationPrefix '::/0' -ErrorAction SilentlyContinue | Where-Object { $upNames -contains $_.InterfaceAlias }).Count -gt 0
    } catch { }
    $lines += ("IPv6：全局地址 {0} 个｜默认路由 {1}（详细看「IPv6检测」）" -f $v6n, $(if ($v6route) { '有' } else { '无' }))
    $lines += '说明：只读读取系统网络状态；不改 DNS/路由/代理/hosts。'
    $text = ($lines -join "`n")
    EA-SaveNetDiag -FileName 'netinfo-latest.txt' -Text $text
    return $text
}

function EA-PingSummary {
    param([string]$HostName, [int]$Count = 12, [int]$IntervalMs = 150, [int]$TimeoutMs = 1000)
    $ok = 0; $lost = 0; $vals = @()
    $ping = New-Object System.Net.NetworkInformation.Ping
    try {
        for ($i = 0; $i -lt $Count; $i++) {
            try {
                $r = $ping.Send($HostName, $TimeoutMs)
                if ($r.Status -eq 'Success') { $ok++; $vals += [double]$r.RoundtripTime } else { $lost++ }
            } catch { $lost++ }
            if ($i -lt $Count - 1 -and $IntervalMs -gt 0) { Start-Sleep -Milliseconds $IntervalMs }
        }
    } finally { try { $ping.Dispose() } catch { } }
    $avg = -1; $min = -1; $max = -1; $jit = 0
    if ($vals.Count -gt 0) {
        $avg = [math]::Round((($vals | Measure-Object -Average).Average), 1)
        $min = ($vals | Measure-Object -Minimum).Minimum
        $max = ($vals | Measure-Object -Maximum).Maximum
        if ($vals.Count -gt 1) {
            $sum = 0
            for ($i = 1; $i -lt $vals.Count; $i++) { $sum += [math]::Abs($vals[$i] - $vals[$i - 1]) }
            $jit = [math]::Round($sum / ($vals.Count - 1), 1)
        }
    }
    return [pscustomobject]@{ Host = $HostName; Sent = $Count; Recv = $ok; LossPct = [math]::Round((100.0 * $lost) / $Count, 1); Avg = $avg; Min = $min; Max = $max; Jitter = $jit }
}

function EA-GatewayCheck {
    param([string]$Target = '', [int]$Count = 12, [int]$IntervalMs = 150)
    if ($Count -lt 3) { $Count = 3 }
    $lines = @('=== 网关基线体检（只读：先测本机到路由器，再测到目标） ===')
    $egress = EA-GetDefaultRoute
    if (-not $egress) {
        $lines += '未找到默认网关（可能未联网），无法做网关基线。'
        $text = ($lines -join "`n")
        EA-SaveNetDiag -FileName 'gateway-latest.txt' -Text $text
        return $text
    }
    $gw = $egress.NextHop
    $gwSum = EA-PingSummary -HostName $gw -Count $Count -IntervalMs $IntervalMs
    $gwStr = if ($gwSum.Avg -lt 0) { ("收到 0/{0} · 全部无响应" -f $Count) } else { ("收到 {0}/{1} · 丢包 {2}% · 平均 {3} ms · 最大 {4} ms · 抖动 {5} ms" -f $gwSum.Recv, $gwSum.Sent, $gwSum.LossPct, $gwSum.Avg, $gwSum.Max, $gwSum.Jitter) }
    $lines += ("网关：{0}（接口 {1}）" -f $gw, $egress.Alias)
    $lines += ('[本机→网关] ' + $gwStr)
    if (-not $Target) {
        $tg = @(EA-DiagTargets) | Select-Object -First 1
        if ($tg) { $Target = [string]$tg.host }
    }
    $tSum = $null
    if ($Target) {
        $null = EA-AssertDiag -HostName $Target
        $tSum = EA-PingSummary -HostName $Target -Count $Count -IntervalMs $IntervalMs
        $tStr = if ($tSum.Avg -lt 0) { ("收到 0/{0} · 全部无响应（可能禁 ICMP）" -f $Count) } else { ("收到 {0}/{1} · 丢包 {2}% · 平均 {3} ms · 最大 {4} ms · 抖动 {5} ms" -f $tSum.Recv, $tSum.Sent, $tSum.LossPct, $tSum.Avg, $tSum.Max, $tSum.Jitter) }
        $lines += ("[本机→目标] {0}：" -f $Target)
        $lines += ('             ' + $tStr)
    }
    $lines += ''
    $gwBad = ($gwSum.Recv -eq 0) -or ($gwSum.LossPct -ge 20) -or ($gwSum.Avg -ge 30) -or ($gwSum.Jitter -ge 15)
    if ($gwSum.Recv -eq 0) {
        $lines += '判定：本机到网关完全不通。先查 Wi-Fi 是否掉线、网线是否松动、路由器是否异常；此时外网结果无参考意义。'
    } elseif ($gwBad) {
        $lines += ("判定：本机到网关质量差（丢包 {0}% / 平均 {1} ms / 抖动 {2} ms）。问题在 Wi-Fi 信号或干扰、网线或路由器负载，不在运营商；外网测试结果会被它拖累。" -f $gwSum.LossPct, $gwSum.Avg, $gwSum.Jitter)
    } elseif (-not $tSum) {
        $lines += '判定：本机到网关正常；未选择外网目标，未做外网对照。'
    } elseif ($tSum.Recv -eq 0) {
        $lines += '判定：网关正常、目标完全无响应。目标可能禁 ICMP（改用 TLS 握手或端口测试判断），或上游不通；本机侧（Wi-Fi/网线/路由器）不是瓶颈。'
    } elseif (($tSum.LossPct -ge 20) -or ($tSum.Avg -ge 200) -or ($tSum.Jitter -ge 50)) {
        $lines += '判定：网关正常但目标质量差 → 问题在路由器之后（上游线路/运营商/对端或出口），本机侧优化空间有限；可在「高级诊断→智能选点」对比其他目标。'
    } else {
        $lines += '判定：本机到网关、网关到目标均正常，未发现本地链路问题。'
    }
    $lines += '说明：只读 ICMP 探测；中间设备可能限制 ICMP，以实际应用体验为准。'
    $text = ($lines -join "`n")
    EA-SaveNetDiag -FileName 'gateway-latest.txt' -Text $text
    return $text
}

function EA-TlsProbe {
    param([string]$Target, [int]$Port = 443)
    if (-not $Target) { throw '请先选择目标。' }
    $null = EA-AssertDiag -HostName $Target
    $lines = @("=== HTTPS 握手诊断 ${Target}:$Port（只读：仅 TCP+TLS 握手，不发送 HTTP 请求） ===")
    $dnsMs = -1; $ips = @()
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    try { $ips = @([Net.Dns]::GetHostAddresses($Target) | ForEach-Object { $_.IPAddressToString }); $dnsMs = $sw.ElapsedMilliseconds } catch { $dnsMs = -1 }
    if ($ips.Count -eq 0) {
        $lines += 'DNS 解析失败：无法得到目标 IP，后续握手跳过。'
        $text = ($lines -join "`n")
        EA-SaveNetDiag -FileName 'tls-latest.txt' -Text $text
        return $text
    }
    $lines += ("1) DNS 解析：{0} ms → {1}" -f $dnsMs, (($ips | Select-Object -First 4) -join ', '))
    $client = New-Object System.Net.Sockets.TcpClient
    $tcpMs = -1; $connected = $false
    $sw.Restart()
    try {
        $iar = $client.BeginConnect($Target, $Port, $null, $null)
        if ($iar.AsyncWaitHandle.WaitOne(4000)) { $client.EndConnect($iar); $connected = $true; $tcpMs = $sw.ElapsedMilliseconds }
    } catch { $connected = $false }
    if (-not $connected) {
        try { $client.Close() } catch { }
        $lines += ("2) TCP {0} 端口：连接失败/超时（4 秒）。端口不可达或被防火墙拦截，不是 TLS 问题。" -f $Port)
        $text = ($lines -join "`n")
        EA-SaveNetDiag -FileName 'tls-latest.txt' -Text $text
        return $text
    }
    $lines += ("2) TCP 建连：{0} ms" -f $tcpMs)
    $tlsMs = -1; $proto = ''; $cipher = ''; $subj = ''; $iss = ''; $notAfter = ''; $days = -9999; $tlsFail = ''
    $ssl = $null
    $sw.Restart()
    try {
        try { [Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12 } catch { }
        $ssl = New-Object System.Net.Security.SslStream($client.GetStream(), $false, ([System.Net.Security.RemoteCertificateValidationCallback]{ param($a, $b, $c, $d) return $true }))
        $ssl.AuthenticateAsClient($Target)
        $tlsMs = $sw.ElapsedMilliseconds
        $proto = [string]$ssl.SslProtocol
        $cipher = [string]$ssl.CipherAlgorithm
        $cert = New-Object System.Security.Cryptography.X509Certificates.X509Certificate2($ssl.RemoteCertificate)
        $subj = [string]$cert.Subject
        $iss = [string]$cert.Issuer
        $notAfter = $cert.NotAfter.ToString('yyyy-MM-dd')
        $days = [int][math]::Floor(($cert.NotAfter - (Get-Date)).TotalDays)
    } catch { $tlsFail = $_.Exception.Message } finally {
        if ($ssl) { try { $ssl.Dispose() } catch { } }
        try { $client.Close() } catch { }
    }
    if ($tlsFail) {
        $lines += ("3) TLS 握手：失败（{0}）" -f $tlsFail)
        $text = ($lines -join "`n")
        EA-SaveNetDiag -FileName 'tls-latest.txt' -Text $text
        return $text
    }
    $lines += ("3) TLS 握手：{0} ms · {1} · {2}" -f $tlsMs, $proto, $cipher)
    $certWarn = ''
    if ($days -lt 0) { $certWarn = '（已过期）' } elseif ($days -lt 30) { $certWarn = ('（30 天内到期，剩 {0} 天）' -f $days) }
    $lines += ("4) 证书：{0}｜签发 {1}｜到期 {2}（剩 {3} 天）{4}" -f $subj, $iss, $notAfter, $days, $certWarn)
    $lines += ("分段耗时：DNS {0} ms → TCP {1} ms → TLS {2} ms，合计 {3} ms" -f $dnsMs, $tcpMs, $tlsMs, ($dnsMs + $tcpMs + $tlsMs))
    $notes = @()
    if ($tcpMs -ge 300) { $notes += 'TCP 建连偏慢（>300ms）：距离远或链路拥塞' }
    if ($tlsMs -ge 500) { $notes += 'TLS 握手偏慢（>500ms）：证书链长或 CDN 节点远' }
    if ($days -lt 0) { $notes += '证书已过期，浏览器会拦截' } elseif ($days -lt 30) { $notes += '证书 30 天内到期，站点维护者需续期' }
    if ($notes.Count -eq 0) { $lines += '结论：HTTPS 握手正常，未发现证书或握手异常。' }
    else { $lines += ('结论：' + ($notes -join '；') + '。') }
    $lines += '说明：仅完成握手并读取证书，不发送业务请求；不改任何设置。'
    $text = ($lines -join "`n")
    EA-SaveNetDiag -FileName 'tls-latest.txt' -Text $text
    return $text
}

function EA-DnsChain {
    param([string]$Target)
    if (-not $Target) { throw '请先选择目标。' }
    $null = EA-AssertDiag -HostName $Target
    $cfg = EA-GetNetworkCfgSafe
    $servers = @()
    if ($cfg -and $cfg.dnsServers) { $servers = @($cfg.dnsServers | ForEach-Object { [string]$_ }) }
    if ($servers.Count -eq 0) { $servers = @('223.5.5.5', '119.29.29.29') }
    $lines = @("=== DNS 解析链诊断 $Target（只读 A 记录查询，不改系统 DNS） ===")
    $sysDns = @()
    try {
        $sysDns = @(Get-DnsClientServerAddress -AddressFamily IPv4 -ErrorAction Stop | Where-Object { $_.ServerAddresses -and $_.InterfaceAlias -notmatch 'Loopback' } | ForEach-Object { @($_.ServerAddresses) } | ForEach-Object { [string]$_ } | Select-Object -Unique)
    } catch { }
    $localAll = @(); $localMs = -1
    $sw = [System.Diagnostics.Stopwatch]::StartNew()
    try { $localAll = @([Net.Dns]::GetHostAddresses($Target) | ForEach-Object { $_.IPAddressToString }); $localMs = $sw.ElapsedMilliseconds } catch { $localMs = -1 }
    $localA = @($localAll | Where-Object { [string]$_ -match '^\d{1,3}(\.\d{1,3}){3}$' } | Sort-Object -Unique)
    $localAaaa = @($localAll | Where-Object { [string]$_ -match ':' })
    $lines += ('系统 DNS：' + $(if ($sysDns.Count -gt 0) { $sysDns -join ', ' } else { '未读取到' }))
    if ($localMs -ge 0) {
        $lines += ("本机解析：{0} ms → A {1}｜AAAA {2}" -f $localMs, $(if ($localA.Count -gt 0) { $localA -join ', ' } else { '无' }), $(if ($localAaaa.Count -gt 0) { '有' } else { '无' }))
    } else { $lines += '本机解析：失败' }
    $hasResolve = $null -ne (Get-Command Resolve-DnsName -ErrorAction SilentlyContinue)
    $allSame = $true
    $diffCount = 0
    $okCount = 0
    $lines += ''
    $lines += '公共 DNS 对照（A 记录）：'
    foreach ($srv in $servers) {
        if (-not $hasResolve) { $lines += ("- {0}：系统不支持 Resolve-DnsName，跳过" -f $srv); continue }
        $ips = @(); $ms = -1; $err = ''
        $sw.Restart()
        try {
            $r = @(Resolve-DnsName -Name $Target -Type A -Server $srv -DnsOnly -QuickTimeout -ErrorAction Stop)
            $ips = @($r | Where-Object { $_.QueryType -eq 'A' -and $_.PSObject.Properties['IPAddress'] } | ForEach-Object { [string]$_.IPAddress } | Sort-Object -Unique)
            $ms = $sw.ElapsedMilliseconds
        } catch { $err = $_.Exception.Message; $ms = $sw.ElapsedMilliseconds }
        if ($err -or $ips.Count -eq 0) { $lines += ("- {0}：查询失败/无结果（{1} ms）{2}" -f $srv, $ms, $(if ($err) { ' ' + $err } else { '' })); continue }
        $okCount++
        $same = (@(Compare-Object -ReferenceObject $localA -DifferenceObject $ips).Count -eq 0)
        if (-not $same) { $allSame = $false; $diffCount++ }
        $lines += ("- {0}：{1} ms → {2}｜{3}" -f $srv, $ms, ($ips -join ', '), $(if ($same) { '与系统解析一致' } else { '与系统解析不同' }))
    }
    $lines += ''
    $privateHit = @($localA | Where-Object { [string]$_ -match '^(127\.|10\.|192\.168\.|169\.254\.|172\.(1[6-9]|2\d|3[01])\.)' }).Count
    if ($privateHit -gt 0) { $lines += ("注意：本机解析结果含私网/回环地址（{0}），可能是 hosts 被改写或本地代理接管，请检查 hosts 与代理设置。" -f ($localA -join ', ')) }
    if ($okCount -gt 0 -and $allSame) { $lines += '结论：各 DNS 返回的 A 记录一致，未见解析分流或差异。' }
    elseif ($diffCount -gt 0) { $lines += '结论：不同 DNS 返回的 IP 不同（常见于 CDN 就近调度或 DNS 分流），不代表故障；以实际访问速度为准。' }
    else { $lines += '结论：对照数据不足，仅显示本机解析结果。' }
    $lines += '说明：只读查询 A 记录；不修改系统 DNS，不提供任何绕过方式。'
    $text = ($lines -join "`n")
    EA-SaveNetDiag -FileName 'dnschain-latest.txt' -Text $text
    return $text
}

function EA-FormatRate {
    param([double]$BytesPerSec)
    if ($BytesPerSec -lt 1024) { return ("{0:N0} B/s" -f $BytesPerSec) }
    if ($BytesPerSec -lt 1048576) { return ("{0:N1} KB/s" -f ($BytesPerSec / 1024)) }
    return ("{0:N2} MB/s（{1:N1} Mbps）" -f ($BytesPerSec / 1048576), ($BytesPerSec * 8 / 1000000))
}

function EA-NetThroughput {
    param([int]$Seconds = 3)
    if ($Seconds -lt 1) { $Seconds = 1 }
    if ($Seconds -gt 10) { $Seconds = 10 }
    $lines = @("=== 网卡实时吞吐（采样 $Seconds 秒 · 只读，非带宽测速） ===")
    $adapters = @()
    try { $adapters = @(Get-NetAdapter -ErrorAction Stop | Where-Object { $_.Status -eq 'Up' }) } catch { }
    if ($adapters.Count -eq 0) {
        $lines += '未读取到活动网卡。'
        return ($lines -join "`n")
    }
    $before = @{}
    foreach ($a in $adapters) { try { $before[[string]$a.Name] = Get-NetAdapterStatistics -Name $a.Name -ErrorAction Stop } catch { } }
    Start-Sleep -Seconds $Seconds
    $totRx = 0.0; $totTx = 0.0
    $lines += ("采样间隔：{0} 秒" -f $Seconds)
    foreach ($a in $adapters) {
        $nm = [string]$a.Name
        if (-not $before.ContainsKey($nm)) { continue }
        try { $af = Get-NetAdapterStatistics -Name $nm -ErrorAction Stop } catch { continue }
        $rx = [double]($af.ReceivedBytes - $before[$nm].ReceivedBytes) / $Seconds
        $tx = [double]($af.SentBytes - $before[$nm].SentBytes) / $Seconds
        if ($rx -lt 0) { $rx = 0 }
        if ($tx -lt 0) { $tx = 0 }
        $totRx += $rx; $totTx += $tx
        $lines += ("- {0}：下行 {1} · 上行 {2}" -f $nm, (EA-FormatRate -BytesPerSec $rx), (EA-FormatRate -BytesPerSec $tx))
    }
    $lines += ("合计：下行 {0} · 上行 {1}" -f (EA-FormatRate -BytesPerSec $totRx), (EA-FormatRate -BytesPerSec $totTx))
    if ($totRx -lt 10240 -and $totTx -lt 10240) { $lines += '判定：链路基本空闲（<10 KB/s）。' }
    else { $lines += '判定：有程序在持续收发；若同时延迟高，先关掉占带宽的程序再测。' }
    $lines += '说明：仅统计采样窗口内网卡字节增量，不抓包、不测速、不改设置。'
    $text = ($lines -join "`n")
    EA-SaveNetDiag -FileName 'throughput-latest.txt' -Text $text
    return $text
}

function EA-Ipv6Check {
    $lines = @('=== IPv6 连通性检测（只读） ===')
    $adapters = @()
    try { $adapters = @(Get-NetAdapter -ErrorAction Stop | Where-Object { $_.Status -eq 'Up' }) } catch { }
    $names = @($adapters | ForEach-Object { [string]$_.Name })
    $globalAddrs = @()
    $dns6 = @()
    foreach ($a in $adapters) {
        try {
            $globalAddrs += @(Get-NetIPAddress -InterfaceIndex $a.ifIndex -AddressFamily IPv6 -ErrorAction Stop | Where-Object { [string]$_.IPAddress -notmatch '^(fe80|fec0|ff)' -and [string]$_.IPAddress -ne '::1' } | ForEach-Object { [pscustomobject]@{ If = [string]$a.Name; Addr = [string]$_.IPAddress; Origin = [string]$_.PrefixOrigin } })
        } catch { }
        try { $dns6 += @(Get-DnsClientServerAddress -InterfaceIndex $a.ifIndex -AddressFamily IPv6 -ErrorAction Stop | ForEach-Object { @($_.ServerAddresses) } | ForEach-Object { [string]$_ }) } catch { }
    }
    $dns6 = @($dns6 | Where-Object { $_ -and $_ -notmatch '^fec0' } | Select-Object -Unique)
    $routes = @()
    try { $routes = @(Get-NetRoute -DestinationPrefix '::/0' -ErrorAction Stop | Where-Object { $names -contains [string]$_.InterfaceAlias } | ForEach-Object { [pscustomobject]@{ If = [string]$_.InterfaceAlias; Next = [string]$_.NextHop; Metric = [int]$_.RouteMetric } }) } catch { }
    $lines += ('活动接口：' + $(if ($names.Count -gt 0) { $names -join ', ' } else { '未读取到' }))
    if ($globalAddrs.Count -gt 0) {
        $lines += ("全局 IPv6 地址（{0} 个）：" -f $globalAddrs.Count)
        foreach ($g in ($globalAddrs | Select-Object -First 6)) { $lines += ("  - {0}　{1}（{2}）" -f $g.If, $g.Addr, $g.Origin) }
    } else { $lines += '全局 IPv6 地址：无（只有链路本地 fe80:: 或不支持）' }
    if ($routes.Count -gt 0) { $lines += ('IPv6 默认路由：' + (($routes | ForEach-Object { ('{0} → {1}' -f $_.If, $_.Next) }) -join '；')) }
    else { $lines += 'IPv6 默认路由：无' }
    $lines += ('IPv6 DNS：' + $(if ($dns6.Count -gt 0) { ($dns6 | Select-Object -First 4) -join ', ' } else { '无/未读取到' }))
    $probes = @(
        [pscustomobject]@{ Name = '阿里DNS'; Addr = '2400:3200::1' },
        [pscustomobject]@{ Name = 'DNSPod'; Addr = '2402:4e00::' }
    )
    $anyOk = $false
    foreach ($pr in $probes) {
        try {
            $ping = New-Object System.Net.NetworkInformation.Ping
            $r = $ping.Send($pr.Addr, 1500)
            if ($r.Status -eq 'Success') { $anyOk = $true; $lines += ("探测 {0}（{1}）：可达 {2} ms" -f $pr.Name, $pr.Addr, $r.RoundtripTime) }
            else { $lines += ("探测 {0}（{1}）：{2}" -f $pr.Name, $pr.Addr, [string]$r.Status) }
        } catch { $lines += ("探测 {0}（{1}）：失败 {2}" -f $pr.Name, $pr.Addr, $_.Exception.Message) }
    }
    if ($globalAddrs.Count -eq 0 -and $routes.Count -eq 0) {
        $lines += '判定：未启用 IPv6（无全局地址与默认路由），只走 IPv4，不影响上网。'
    } elseif ($routes.Count -eq 0) {
        $lines += '判定：有 IPv6 地址但没有默认路由，IPv6 不可出网；若浏览器/应用优先尝试 IPv6，可能造成首包等待。'
    } elseif (-not $anyOk) {
        $lines += '判定：已配置 IPv6 但探测不可达（上游可能只下发地址未通 IPv6）；应用先试 IPv6 再回落 IPv4，表现为首包慢。'
    } else {
        $lines += '判定：IPv6 已启用且可出网。'
    }
    $lines += '说明：只读查询与探测，不修改任何网络设置。'
    $text = ($lines -join "`n")
    EA-SaveNetDiag -FileName 'ipv6-latest.txt' -Text $text
    return $text
}
