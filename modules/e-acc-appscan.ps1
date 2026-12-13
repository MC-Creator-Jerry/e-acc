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
}

function EA-GetInstalledApps {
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
    return @($apps | Sort-Object Name -Unique)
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

function EA-TestDomainReadOnly {
    param([string]$HostName, [int]$Port = 443, [int]$TimeoutMs = 1200)
    # ICMP 优先，失败回退 TCP 连接测试。只读，不传业务数据。
    try {
        $ping = New-Object System.Net.NetworkInformation.Ping
        $r = $ping.Send($HostName, $TimeoutMs)
        if ($r.Status -eq 'Success') {
            return [pscustomobject]@{ Host=$HostName; Ms=[long]$r.RoundtripTime; Mode='ICMP'; Ok=$true }
        }
    } catch { }
    try {
        $client = New-Object System.Net.Sockets.TcpClient
        $sw = [Diagnostics.Stopwatch]::StartNew()
        $iar = $client.BeginConnect($HostName, $Port, $null, $null)
        $ok = $iar.AsyncWaitHandle.WaitOne($TimeoutMs)
        if ($ok) {
            $client.EndConnect($iar)
            $sw.Stop()
            $client.Close()
            return [pscustomobject]@{ Host=$HostName; Ms=[long]$sw.ElapsedMilliseconds; Mode="TCP:$Port"; Ok=$true }
        }
        $client.Close()
    } catch { }
    return [pscustomobject]@{ Host=$HostName; Ms=-1; Mode="TCP:$Port"; Ok=$false }
}

function EA-DiagnoseInstalledApps {
    # 一键：扫描已装软件 → 匹配官方域名 → 全部只读诊断 → 输出报告
    param([int]$TimeoutMs = 1200)
    $apps = @(EA-GetInstalledApps)
    if ($apps.Count -eq 0) { return '未读取到已安装软件清单。' }
    $matched = @(EA-MatchAppDomains -Apps $apps)
    $lines = @()
    $lines += '=== e-acc 已安装软件联网诊断（只读，不代理/不绕墙） ==='
    $lines += ("扫描到软件 {0} 个，识别联网端点 {1} 个。" -f $apps.Count, @($matched | ForEach-Object { $_.Domains } | Sort-Object -Unique).Count)
    $lines += ''
    if ($matched.Count -eq 0) {
        $lines += '未在内置映射表中匹配到已知游戏平台/常用软件。'
        $lines += '可在 modules/e-acc-appscan.ps1 的 $EA_AppDomainMap 里补充软件关键词与官方域名。'
        return ($lines -join "`n")
    }
    $allDomains = @($matched | ForEach-Object { $_.Domains } | Sort-Object -Unique)
    $status = @{}
    foreach ($d in $allDomains) {
        $status[$d] = EA-TestDomainReadOnly -HostName $d -TimeoutMs $TimeoutMs
    }
    foreach ($m in $matched) {
        $lines += ("【{0}】" -f $m.Name)
        foreach ($d in $m.Domains) {
            $s = $status[$d]
            if ($s.Ok) {
                $lines += ("  {0,-38} {1,6} ms  [{2}] 通" -f $d, $s.Ms, $s.Mode)
            } else {
                $lines += ("  {0,-38} {'无响应',6}      [{1}] 不通" -f $d, $s.Mode)
            }
        }
    }
    $okCount = @($allDomains | Where-Object { $status[$_].Ok }).Count
    $lines += ''
    $lines += ("汇总：{0}/{1} 个端点连通。" -f $okCount, $allDomains.Count)
    $lines += '提示：不通多为本地网络/防火墙/DNS 策略所致，本工具只报告连通性，不绕过任何访问限制。'
    $lines += '可点[优选DNS]获取更快解析，或把常用域名加入 config/network.json 做长期诊断。'
    return ($lines -join "`n")
}

function EA-InstalledDomains {
    # 供"加入诊断清单"使用：返回所有已识别域名
    $apps = @(EA-GetInstalledApps)
    $matched = @(EA-MatchAppDomains -Apps $apps)
    return @($matched | ForEach-Object { $_.Domains } | Sort-Object -Unique)
}
