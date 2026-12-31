#requires -Version 5.1
# e-acc 已安装软件检测模块（点源加载）
# 合规红线：只读诊断本机已装软件的官方联网域名，不代理、不改写 hosts、不绕过任何网络访问限制。

$script:EA_AppDomainMap = @{
    'Steam'          = @('store.steampowered.com','steamcommunity.com')
    'Epic'           = @('epicgames.com','store.epicgames.com')
    'Battle.net'     = @('battle.net','us.battle.net')
    'Blizzard'       = @('battle.net','worldofwarcraft.com')
    'Origin'         = @('ea.com','origin.com')
    'EA App'         = @('ea.com')
    'Ubisoft'        = @('ubisoft.com','ubisoftconnect.com')
    'Rockstar'       = @('rockstargames.com','socialclub.rockstargames.com')
    'GOG'            = @('gog.com')
    'WeGame'         = @('wegame.com.cn','qq.com')
    '原神'            = @('genshin.hoyoverse.com')
    '崩坏'            = @('hsr.hoyoverse.com','honkaiimpact3.hoyoverse.com')
    '绝区零'          = @('zzz.hoyoverse.com')
    '明日方舟'        = @('ak.hypergryph.com','skland.com')
    '终末地'          = @('endfield.hypergryph.com')
    '来自星尘'        = @('exa.hypergryph.com')
    '泡姆泡姆'        = @('popucom.hypergryph.com')
    '森空岛'          = @('skland.com')
    'Arknights'      = @('ak.hypergryph.com','gryphline.com')
    'Gryphline'      = @('gryphline.com')
    'Discord'        = @('discord.com','discordapp.com')
    '微信'            = @('weixin.qq.com')
    'WeChat'         = @('weixin.qq.com')
    'QQ'             = @('qq.com')
    '哔哩哔哩'        = @('bilibili.com')
    '网易云音乐'      = @('music.163.com')
    'Spotify'        = @('spotify.com')
    'Zoom'           = @('zoom.us')
    'Teams'          = @('teams.microsoft.com')
    'Visual Studio'  = @('visualstudio.microsoft.com','update.code.visualstudio.com')
    'VS Code'        = @('update.code.visualstudio.com','marketplace.visualstudio.com')
    'GitHub'         = @('github.com','api.github.com')
    'Adobe'          = @('adobe.com','creative.adobe.com')
    'Google Chrome'  = @('google.com','clients2.google.com')
    'Mozilla'        = @('mozilla.org','firefox.com')
    'Microsoft'      = @('microsoft.com','update.microsoft.com')
    'Telegram'       = @('telegram.org')
    '钉钉'            = @('dingtalk.com')
    '飞书'            = @('feishu.cn')
    'WPS'            = @('wps.cn')
    '百度网盘'        = @('pan.baidu.com','baidu.com')
    '迅雷'            = @('xunlei.com')
    'OBS'            = @('obsproject.com')
    'Blender'        = @('blender.org')
    'Node.js'        = @('nodejs.org')
    'Python'         = @('python.org')
    'Docker'         = @('docker.com')
    'NVIDIA'         = @('nvidia.com')
    '7-Zip'          = @('7-zip.org')
    'VLC'            = @('videolan.org')
    'Razer'          = @('razer.com')
    'Logitech'       = @('logitech.com')
}

# 软件列表 60 秒缓存：扫描后紧接着点「加入诊断清单」不再重复枚举注册表
$script:EA_AppScanCache = $null

function EA-GetInstalledApps {
    param([switch]$NoCache)
    $now = Get-Date
    if (-not $NoCache -and $script:EA_AppScanCache -and ($now - $script:EA_AppScanCache.At).TotalSeconds -lt 60) {
        return @($script:EA_AppScanCache.Apps)
    }
    $paths = @(
        'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*',
        'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*',
        'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*'
    )
    $apps = @()
    foreach ($p in $paths) {
        try {
            Get-ItemProperty -Path $p -ErrorAction SilentlyContinue |
                Where-Object { $_.DisplayName -and -not $_.SystemComponent } |
                ForEach-Object {
                    $apps += [pscustomobject]@{
                        Name      = [string]$_.DisplayName
                        Publisher = [string]$_.Publisher
                    }
                }
        } catch { }
    }
    $apps = @($apps | Where-Object { $_.Name -and $_.Name.Trim() } | Sort-Object Name -Unique)
    $script:EA_AppScanCache = @{ At = $now; Apps = $apps }
    return @($apps)
}

function EA-MatchAppDomains {
    param([array]$Apps)
    $results = @()
    foreach ($a in $Apps) {
        $name = [string]$a.Name
        $hits = @()
        foreach ($key in $script:EA_AppDomainMap.Keys) {
            if ($name -like ('*' + $key + '*')) {
                $hits += @($script:EA_AppDomainMap[$key])
            }
        }
        if ($hits.Count -gt 0) {
            $uniq = @($hits | Sort-Object -Unique)
            $results += [pscustomobject]@{ Name = $name; Publisher = [string]$a.Publisher; Domains = $uniq }
        }
    }
    return @($results | Sort-Object Name)
}

function EA-TestDomainTcp {
    param([string]$HostName, [int]$Port = 443, [int]$TimeoutMs = 1200)
    $client = $null
    try {
        $client = New-Object System.Net.Sockets.TcpClient
        $sw = [Diagnostics.Stopwatch]::StartNew()
        $iar = $client.BeginConnect($HostName, $Port, $null, $null)
        $ok = $iar.AsyncWaitHandle.WaitOne($TimeoutMs)
        if ($ok) {
            try { $client.EndConnect($iar) } catch { }
            if ($client.Connected) {
                $sw.Stop()
                return [pscustomobject]@{ Host=$HostName; Ms=[long]$sw.ElapsedMilliseconds; Mode="TCP:$Port"; Ok=$true }
            }
        }
    } catch { }
    finally { if ($client) { try { $client.Close() } catch { } } }
    return [pscustomobject]@{ Host=$HostName; Ms=-1; Mode="TCP:$Port"; Ok=$false }
}

function EA-TestDomainReadOnly {
    param([string]$HostName, [int]$Port = 443, [int]$TimeoutMs = 1200)
    # ICMP 优先（异步 + 硬超时，不会卡死），失败回退 TCP 连接测试。只读，不传业务数据。
    $ping = $null
    try {
        $ping = New-Object System.Net.NetworkInformation.Ping
        $task = $ping.SendPingAsync($HostName, $TimeoutMs)
        $done = $false
        try { $done = $task.Wait($TimeoutMs + 300) } catch { $done = $false }
        if ($done -and $task.Status -eq 'RanToCompletion') {
            $r = $task.Result
            if ($r -and $r.Status -eq 'Success') {
                return [pscustomobject]@{ Host=$HostName; Ms=[long]$r.RoundtripTime; Mode='ICMP'; Ok=$true }
            }
        }
    } catch { }
    finally { if ($ping) { try { $ping.Dispose() } catch { } } }
    return (EA-TestDomainTcp -HostName $HostName -Port $Port -TimeoutMs $TimeoutMs)
}

function EA-TestDomainsReadOnly {
    # 并发探测一批域名：全部 ICMP 同时发出，没通的再并发 TCP 回退。
    # 总耗时约等于「单个超时」而不是「域名数 × 超时」。
    param([string[]]$Domains, [int]$Port = 443, [int]$TimeoutMs = 1200)
    $out = @{}
    $list = @($Domains | Where-Object { $_ } | ForEach-Object { ([string]$_).Trim() } | Where-Object { $_ } | Sort-Object -Unique)
    if ($list.Count -eq 0) { return $out }

    $pings = @{}
    foreach ($d in $list) {
        try {
            $p = New-Object System.Net.NetworkInformation.Ping
            $pings[$d] = @{ Ping = $p; Task = $p.SendPingAsync($d, $TimeoutMs) }
        } catch { }
    }
    foreach ($d in $list) {
        $item = $pings[$d]
        if (-not $item) { continue }
        try {
            $done = $false
            try { $done = $item.Task.Wait($TimeoutMs + 300) } catch { $done = $false }
            if ($done -and $item.Task.Status -eq 'RanToCompletion') {
                $r = $item.Task.Result
                if ($r -and $r.Status -eq 'Success') {
                    $out[$d] = [pscustomobject]@{ Host=$d; Ms=[long]$r.RoundtripTime; Mode='ICMP'; Ok=$true }
                }
            }
        } catch { }
        try { $item.Ping.Dispose() } catch { }
    }

    $pending = @($list | Where-Object { (-not $out.ContainsKey($_)) -or (-not $out[$_].Ok) })
    $clients = @{}
    foreach ($d in $pending) {
        try {
            $c = New-Object System.Net.Sockets.TcpClient
            $sw = [Diagnostics.Stopwatch]::StartNew()
            $iar = $c.BeginConnect($d, $Port, $null, $null)
            $clients[$d] = @{ Client = $c; Iar = $iar; Sw = $sw }
        } catch { }
    }
    foreach ($d in $pending) {
        $it = $clients[$d]
        if ($it) {
            $ok = $false; $ms = -1
            try {
                $wait = [Math]::Max(50, $TimeoutMs - [int]$it.Sw.ElapsedMilliseconds)
                if ($it.Iar.AsyncWaitHandle.WaitOne($wait)) {
                    try { $it.Client.EndConnect($it.Iar) } catch { }
                    if ($it.Client.Connected) { $ok = $true; $ms = [long]$it.Sw.ElapsedMilliseconds }
                }
            } catch { }
            try { $it.Client.Close() } catch { }
            if ($ok) { $out[$d] = [pscustomobject]@{ Host=$d; Ms=$ms; Mode="TCP:$Port"; Ok=$true } }
        }
        if ((-not $out.ContainsKey($d)) -or (-not $out[$d].Ok)) {
            $out[$d] = [pscustomobject]@{ Host=$d; Ms=-1; Mode="TCP:$Port"; Ok=$false }
        }
    }
    return $out
}

function EA-SaveAppScan {
    param([string]$Text)
    try {
        $logPath = $EA_LOG_PATH
        if (-not $logPath) { return }
        $dir = Split-Path -Parent $logPath
        if (-not (Test-Path -LiteralPath $dir)) { return }
        [System.IO.File]::WriteAllText((Join-Path $dir 'appscan-latest.txt'), $Text, (New-Object System.Text.UTF8Encoding($false)))
    } catch { }
}

function EA-DiagnoseInstalledApps {
    # 一键：扫描已装软件 → 匹配官方域名 → 并发只读诊断 → 输出报告
    param([int]$TimeoutMs = 1200, [int]$Port = 443)
    if ($TimeoutMs -lt 100) { $TimeoutMs = 100 }
    $swAll = [Diagnostics.Stopwatch]::StartNew()
    $apps = @(EA-GetInstalledApps)
    if ($apps.Count -eq 0) { return '未读取到已安装软件清单。' }
    $matched = @(EA-MatchAppDomains -Apps $apps)
    $lines = @()
    $lines += '=== e-acc 已安装软件联网诊断（只读，不代理/不绕墙） ==='
    if ($matched.Count -eq 0) {
        $lines += ("扫描到软件 {0} 个，未在内置映射表中匹配到已知游戏平台/常用软件。" -f $apps.Count)
        $lines += '可在 modules/e-acc-appscan.ps1 的 $EA_AppDomainMap 里补充软件关键词与官方域名。'
        $txt = ($lines -join "`n")
        EA-SaveAppScan -Text $txt
        return $txt
    }
    $allDomains = @($matched | ForEach-Object { $_.Domains } | Sort-Object -Unique)
    $status = EA-TestDomainsReadOnly -Domains $allDomains -Port $Port -TimeoutMs $TimeoutMs
    $swAll.Stop()
    $lines += ("扫描到软件 {0} 个，命中内置域名表 {1} 个，识别联网端点 {2} 个；并发探测耗时 {3} ms（单点超时 {4} ms）。" -f $apps.Count, $matched.Count, $allDomains.Count, $swAll.ElapsedMilliseconds, $TimeoutMs)
    $lines += ''
    foreach ($m in $matched) {
        $lines += ("【{0}】" -f $m.Name)
        foreach ($d in $m.Domains) {
            $s = $status[$d]
            if ($s -and $s.Ok) {
                $lines += ("  {0,-38} {1,6} ms  [{2}] 通" -f $d, $s.Ms, $s.Mode)
            } else {
                $mode = if ($s) { $s.Mode } else { 'TCP:' + $Port }
                $lines += ("  {0,-38} {1,6}     [{2}] 不通" -f $d, '无响应', $mode)
            }
        }
    }
    $okCount = @($allDomains | Where-Object { $status[$_] -and $status[$_].Ok }).Count
    $bad = @($allDomains | Where-Object { -not ($status[$_] -and $status[$_].Ok) })
    $lines += ''
    $lines += ("汇总：{0}/{1} 个端点连通，{2} 个不通。" -f $okCount, $allDomains.Count, $bad.Count)
    if ($bad.Count -gt 0) {
        $lines += ('不通端点：' + (($bad | ForEach-Object { $_ + ' [' + $status[$_].Mode + ']' }) -join '、'))
    }
    $lines += '提示：不通多为本地网络/防火墙/DNS 策略所致，本工具只报告连通性，不绕过任何访问限制。'
    $lines += '可点[优选DNS]获取更快解析，或把常用域名加入 config/network.json 做长期诊断。'

    # 未匹配软件清单（避免用户误以为漏扫）
    $hitNames = @{}
    foreach ($m in $matched) { $hitNames[$m.Name] = $true }
    $unmatched = @($apps | Where-Object { -not $hitNames.ContainsKey($_.Name) })
    if ($unmatched.Count -gt 0) {
        $lines += ''
        $lines += ("[未匹配] {0} 个软件不在内置域名表中（列前 15 个）：" -f $unmatched.Count)
        $lines += ('  ' + (($unmatched | Select-Object -First 15 | ForEach-Object { $_.Name }) -join '、'))
        if ($unmatched.Count -gt 15) { $lines += '  …其余略；可把关键词与官方域名补进 modules/e-acc-appscan.ps1 的 $EA_AppDomainMap。' }
    }
    $txt = ($lines -join "`n")
    EA-SaveAppScan -Text $txt
    return $txt
}

function EA-InstalledDomains {
    # 供"加入诊断清单"使用：返回所有已识别域名
    $apps = @(EA-GetInstalledApps)
    $matched = @(EA-MatchAppDomains -Apps $apps)
    return @($matched | ForEach-Object { $_.Domains } | Sort-Object -Unique)
}
