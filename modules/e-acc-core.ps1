#requires -Version 5.1
# e-acc 核心逻辑：统一加载，避免多模块函数互覆盖。
# 加载方式：. .\modules\e-accCore.ps1 （点源）

$ErrorActionPreference = 'Stop'

$script:Root = Split-Path -Parent $PSScriptRoot
$EA_TUNNEL_CONFIG = Join-Path $script:Root 'config\tunnels.json'
$EA_CONF_DIR = Join-Path $script:Root 'config\tunnels'
$EA_LOG_PATH = Join-Path $script:Root 'logs\audit.log'
$EA_NETWORK_CONFIG = Join-Path $script:Root 'config\network.json'
$EA_SITE_CONFIG = Join-Path $script:Root 'config\sites.json'
$script:WgPath = ''

function EA-WriteAudit {
    param([string]$Action, [string]$Detail = '')
    $dir = Split-Path -Parent $EA_LOG_PATH
    if (-not (Test-Path $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    $line = '{0}`t{1}`t{2}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $Action, $Detail
    Add-Content -LiteralPath $EA_LOG_PATH -Value $line -Encoding UTF8
}

function EA-ReadJson {
    param([string]$Path, $Default)
    if (-not (Test-Path $Path)) { return $Default }
    $raw = Get-Content -LiteralPath $Path -Raw -Encoding UTF8
    if ([string]::IsNullOrWhiteSpace($raw)) { return $Default }
    return ($raw | ConvertFrom-Json)
}

# ---------- 内网连接 ----------
function EA-GetTunnels {
    $obj = EA-ReadJson -Path $EA_TUNNEL_CONFIG -Default ([pscustomobject]@{ tunnels = @() })
    return @($obj.tunnels)
}

function EA-SaveTunnels {
    param([array]$Tunnels)
    $obj = [ordered]@{ tunnels = @($Tunnels) }
    ($obj | ConvertTo-Json -Depth 5) | Set-Content -LiteralPath $EA_TUNNEL_CONFIG -Encoding UTF8
}

function EA-FindWgExe {
    if ($script:WgPath -and (Test-Path $script:WgPath)) { return $script:WgPath }
    $candidates = @(
        (Join-Path $env:ProgramFiles 'WireGuard\wg.exe'),
        (Join-Path ${env:ProgramFiles(x86)} 'WireGuard\wg.exe'),
        (Join-Path $env:LOCALAPPDATA 'Programs\WireGuard\wg.exe')
    )
    foreach ($c in $candidates) { if ($c -and (Test-Path $c)) { $script:WgPath = $c; return $c } }
    $cmd = Get-Command wg.exe -ErrorAction SilentlyContinue
    if ($cmd) { $script:WgPath = $cmd.Source; return $script:WgPath }
    return $null
}

function EA-FindWgGui {
    $wg = EA-FindWgExe
    if (-not $wg) { return $null }
    $gui = Join-Path (Split-Path -Parent $wg) 'wireguard.exe'
    if (Test-Path $gui) { return $gui }
    return $wg
}

function EA-ImportTunnel {
    param([string]$SourcePath, [string]$Name)
    if (-not (Test-Path -LiteralPath $SourcePath)) { throw "源文件不存在: $SourcePath" }
    if (-not (Test-Path $EA_CONF_DIR)) { New-Item -ItemType Directory -Path $EA_CONF_DIR -Force | Out-Null }
    $base = if ($Name) { $Name } else { [IO.Path]::GetFileNameWithoutExtension($SourcePath) }
    Copy-Item -LiteralPath $SourcePath -Destination (Join-Path $EA_CONF_DIR ($base + '.conf')) -Force
    $tunnels = @(EA-GetTunnels)
    $hit = $false
    for ($i = 0; $i -lt $tunnels.Count; $i++) {
        if ($tunnels[$i].name -eq $base) { $tunnels[$i].conf = ($base + '.conf'); $hit = $true; break }
    }
    if (-not $hit) {
        $tunnels += [pscustomobject]@{ name = $base; conf = ($base + '.conf'); authorized = $false; note = '导入后请确认授权' }
    }
    EA-SaveTunnels -Tunnels $tunnels
    EA-WriteAudit -Action 'IMPORT_TUNNEL' -Detail $base
    return ("已导入: {0}（默认未授权。确认是你拥有或获授权的内网后，把 config\tunnels.json 中该隧道 authorized 改为 true）" -f $base)
}

function EA-SetAuthorized {
    param([string]$Name, [bool]$Authorized)
    $tunnels = @(EA-GetTunnels)
    $hit = $false
    for ($i = 0; $i -lt $tunnels.Count; $i++) {
        if ($tunnels[$i].name -eq $Name) { $tunnels[$i].authorized = $Authorized; $hit = $true; break }
    }
    if (-not $hit) { throw "隧道不存在: $Name" }
    EA-SaveTunnels -Tunnels $tunnels
    EA-WriteAudit -Action 'SET_AUTHORIZED' -Detail ($Name + '=' + $Authorized)
    return ("已更新授权状态: {0} = {1}" -f $Name, $Authorized)
}

function EA-StartTunnel {
    param([string]$Name)
    $t = @(EA-GetTunnels) | Where-Object { $_.name -eq $Name } | Select-Object -First 1
    if (-not $t) { throw "隧道不存在: $Name" }
    if (-not $t.authorized) { throw "隧道未授权。e-acc 只连接你拥有或已获明确授权的内网。" }
    $conf = Join-Path $EA_CONF_DIR $t.conf
    if (-not (Test-Path $conf)) { throw "配置文件不存在: $conf" }
    $gui = EA-FindWgGui
    if (-not $gui) { throw "未找到 WireGuard for Windows。请先安装官方客户端。" }
    $output = & $gui '/installtunnelservice' "$conf" 2>&1 | Out-String
    EA-WriteAudit -Action 'START_TUNNEL' -Detail $Name
    return ("已请求连接: {0}`n{1}" -f $Name, $output.Trim())
}

function EA-StopTunnel {
    param([string]$Name)
    $t = @(EA-GetTunnels) | Where-Object { $_.name -eq $Name } | Select-Object -First 1
    if (-not $t) { throw "隧道不存在: $Name" }
    $gui = EA-FindWgGui
    if (-not $gui) { throw "未找到 WireGuard for Windows。" }
    $output = & $gui '/uninstalltunnelservice' "$Name" 2>&1 | Out-String
    EA-WriteAudit -Action 'STOP_TUNNEL' -Detail $Name
    return ("已请求断开: {0}`n{1}" -f $Name, $output.Trim())
}

function EA-TunnelStatus {
    param([string]$Name)
    $wg = EA-FindWgExe
    if (-not $wg) { return 'WireGuard 未安装' }
    if ($Name) { return (& $wg show $Name 2>&1 | Out-String) }
    return (& $wg show 2>&1 | Out-String)
}

# ---------- 链路优化 ----------
function EA-GetNetworkCfg {
    return (EA-ReadJson -Path $EA_NETWORK_CONFIG -Default ([pscustomobject]@{ targets = @(); dnsServers = @() }))
}

function EA-OwnedTargets {
    $cfg = EA-GetNetworkCfg
    return @($cfg.targets | Where-Object { $_.owned -eq $true })
}

function EA-DiagTargets {
    $cfg = EA-GetNetworkCfg
    return @($cfg.targets | Where-Object { $_.owned -eq $true -or $_.public -eq $true })
}

function EA-AssertDiag {
    param([string]$HostName)
    $cfg = EA-GetNetworkCfg
    $t = @($cfg.targets) | Where-Object { $_.host -eq $HostName -and ($_.owned -eq $true -or $_.public -eq $true) } | Select-Object -First 1
    if (-not $t) { throw "目标 $HostName 不在可诊断清单（owned 自有 或 public 公开只读）中。" }
    return $t
}

function EA-TestLatency {
    param([string]$Target, [int]$Count = 4)
    EA-AssertDiag -HostName $Target | Out-Null
    $ping = New-Object System.Net.NetworkInformation.Ping
    $samples = @()
    for ($i = 0; $i -lt $Count; $i++) {
        try { $r = $ping.Send($Target, 1500); if ($r.Status -eq 'Success') { $samples += [long]$r.RoundtripTime } } catch { }
    }
    if ($samples.Count -eq 0) { return ("{0}: 无响应" -f $Target) }
    $avg = [math]::Round((($samples | Measure-Object -Average).Average), 1)
    $min = ($samples | Measure-Object -Minimum).Minimum
    $max = ($samples | Measure-Object -Maximum).Maximum
    return ("{0}: 平均 {1} ms，最小 {2} ms，最大 {3} ms（{4}/{5} 通）" -f $Target, $avg, $min, $max, $samples.Count, $Count)
}

function EA-TestPort {
    param([string]$Target, [int]$Port, [int]$TimeoutMs = 1500)
    EA-AssertDiag -HostName $Target | Out-Null
    $sw = [Diagnostics.Stopwatch]::StartNew()
    $client = New-Object System.Net.Sockets.TcpClient
    try {
        $iar = $client.BeginConnect($Target, $Port, $null, $null)
        $ok = $iar.AsyncWaitHandle.WaitOne($TimeoutMs)
        $sw.Stop()
        if ($ok) { $client.EndConnect($iar); return ("{0}:{1} 可达，耗时 {2} ms" -f $Target, $Port, $sw.ElapsedMilliseconds) }
        return ("{0}:{1} 不可达（超时）" -f $Target, $Port)
    } catch {
        return ("{0}:{1} 不可达（{2}）" -f $Target, $Port, $_.Exception.Message)
    } finally { $client.Close() }
}

function EA-DiagnoseAll {
    param([int]$Count = 3)
    $cfg = EA-GetNetworkCfg
    $targets = @($cfg.targets | Where-Object { $_.owned -eq $true -or $_.public -eq $true })
    if ($targets.Count -eq 0) { return '无诊断目标' }
    $rows = @()
    $ping = New-Object System.Net.NetworkInformation.Ping
    foreach ($tg in $targets) {
        $samples = @()
        for ($i = 0; $i -lt $Count; $i++) {
            try { $r = $ping.Send([string]$tg.host, 1500); if ($r.Status -eq 'Success') { $samples += [long]$r.RoundtripTime } } catch { }
        }
        if ($samples.Count -gt 0) {
            $avg = [math]::Round((($samples | Measure-Object -Average).Average), 1)
            $rows += [pscustomobject]@{ Name=[string]$tg.name; Host=[string]$tg.host; Avg=$avg; Ok=$samples.Count; Mode='ICMP' }
        } else {
            # ICMP 被禁时回退到 TCP 端口探测（只读连接测试）
            $port = if ($tg.port) { [int]$tg.port } else { 443 }
            $client = New-Object System.Net.Sockets.TcpClient
            $sw = [Diagnostics.Stopwatch]::StartNew()
            $tcpOk = $false
            try {
                $iar = $client.BeginConnect([string]$tg.host, $port, $null, $null)
                $tcpOk = $iar.AsyncWaitHandle.WaitOne(2000)
                if ($tcpOk) { $client.EndConnect($iar); $sw.Stop() }
            } catch { } finally { $client.Close() }
            if ($tcpOk) {
                $rows += [pscustomobject]@{ Name=[string]$tg.name; Host=[string]$tg.host; Avg=[double]$sw.ElapsedMilliseconds; Ok=1; Mode="TCP:$port" }
            } else {
                $rows += [pscustomobject]@{ Name=[string]$tg.name; Host=[string]$tg.host; Avg=-1; Ok=0; Mode="TCP:$port" }
            }
        }
    }
    $lines = @("=== e-acc 全站链路诊断（ICMP 只读，不碰对方服务器） ===")
    foreach ($r in ($rows | Sort-Object Avg)) {
        if ($r.Avg -lt 0) { $lines += ("{0,-18} {1,-38} 无响应 [{2}]" -f $r.Name, $r.Host, $r.Mode) }
        else { $lines += ("{0,-18} {1,-38} 平均 {2} ms ({3}) [{4}]" -f $r.Name, $r.Host, $r.Avg, $(if($r.Mode -eq 'ICMP'){"$($r.Ok)/$Count 通"}else{"连通"}), $r.Mode) }
    }
    return ($lines -join "`n")
}

function EA-PreferredDns {
    $cfg = EA-GetNetworkCfg
    $servers = @($cfg.dnsServers)
    if ($servers.Count -eq 0) { return '未配置 DNS 候选' }
    $ping = New-Object System.Net.NetworkInformation.Ping
    $rows = @()
    foreach ($s in $servers) {
        try { $r = $ping.Send([string]$s, 1000); if ($r.Status -eq 'Success') { $rows += [pscustomobject]@{ S = [string]$s; L = [long]$r.RoundtripTime } } } catch { }
    }
    if ($rows.Count -eq 0) { return '所有 DNS 候选均无响应' }
    $sorted = $rows | Sort-Object L
    $lines = $sorted | ForEach-Object { ("{0} - {1} ms" -f $_.S, $_.L) }
    return ("推荐 DNS: {0}`n{1}" -f $sorted[0].S, ($lines -join "`n"))
}

function EA-TestMtu {
    param([string]$ProbeHost)
    if (-not $ProbeHost) { $ProbeHost = (EA-GetNetworkCfg).mtuProbeHost }
    if (-not $ProbeHost) { $ProbeHost = '223.5.5.5' }
    for ($size = 1472; $size -ge 1200; $size -= 8) {
        $out = & ping.exe -n 1 -f -l $size $ProbeHost 2>&1 | Out-String
        if ($out -match 'Reply from') { return ("最大 MTU = {0} 字节（探测主机 {1}）" -f ($size + 28), $ProbeHost) }
    }
    return 'MTU 探测失败：目标禁止 ICMP 或链路异常'
}

function EA-TcpAdvice {
    $out = (& netsh interface tcp show global 2>&1 | Out-String)
    return ("当前 TCP 全局设置：`n{0}`n如需应用，点击「应用 TCP 调优」（需管理员，写审计）。" -f $out.Trim())
}

function EA-ApplyTcp {
    $principal = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
    if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) { throw '需要管理员权限。' }
    $cfg = EA-GetNetworkCfg
    $auto = if ($cfg.tcpTuning -and $cfg.tcpTuning.autotuning) { [string]$cfg.tcpTuning.autotuning } else { 'normal' }
    $ecn = if ($cfg.tcpTuning -and $cfg.tcpTuning.ecn) { [string]$cfg.tcpTuning.ecn } else { 'enabled' }
    $a = & netsh interface tcp set global autotuninglevel=$auto 2>&1 | Out-String
    $b = & netsh interface tcp set global ecncapability=$ecn 2>&1 | Out-String
    EA-WriteAudit -Action 'APPLY_TCP_TUNING' -Detail ("autotuning=$auto; ecn=$ecn")
    return ("已应用 TCP 调优。`n{0}`n{1}" -f $a.Trim(), $b.Trim())
}

# ---------- 网站加速配置生成 ----------
function EA-GetSites {
    $obj = EA-ReadJson -Path $EA_SITE_CONFIG -Default ([pscustomobject]@{ sites = @() })
    return @($obj.sites)
}

function EA-ResolveSite {
    param([string]$SiteName)
    $s = @(EA-GetSites) | Where-Object { $_.name -eq $SiteName } | Select-Object -First 1
    if (-not $s) { throw "站点未配置: $SiteName" }
    return $s
}

function EA-PreconnectHead {
    param([string]$SiteName)
    $s = EA-ResolveSite -SiteName $SiteName
    $lines = @('<!-- e-acc 预连接片段：放到 <head> 内 -->')
    foreach ($u in @($s.preconnect)) {
        $lines += ('<link rel="preconnect" href="{0}" crossorigin>' -f $u)
        $lines += ('<link rel="dns-prefetch" href="{0}">' -f $u)
    }
    return ($lines -join "`n")
}

function EA-CacheHeaders {
    param([string]$SiteName)
    $s = EA-ResolveSite -SiteName $SiteName
    $sec = [int]$s.cacheDays * 86400
    @(
        '# e-acc 缓存头（Cloudflare Pages / Netlify _headers 格式）',
        '/*',
        '  X-Content-Type-Options: nosniff',
        '  Referrer-Policy: strict-origin-when-cross-origin',
        '',
        '/assets/*',
        ('  Cache-Control: public, max-age={0}, immutable' -f $sec),
        '/*.css',
        ('  Cache-Control: public, max-age={0}, immutable' -f $sec),
        '/*.js',
        ('  Cache-Control: public, max-age={0}, immutable' -f $sec)
    ) -join "`n"
}

function EA-LazyJs {
    @'
<!-- e-acc 懒加载片段：放到 </body> 前，图片用 data-src -->
<script>
(function () {
  var imgs = document.querySelectorAll('img[data-src]');
  if (!('IntersectionObserver' in window)) {
    imgs.forEach(function (i) { i.src = i.getAttribute('data-src'); });
    return;
  }
  var io = new IntersectionObserver(function (es) {
    es.forEach(function (e) {
      if (e.isIntersecting) {
        e.target.src = e.target.getAttribute('data-src');
        e.target.removeAttribute('data-src');
        io.unobserve(e.target);
      }
    });
  }, { rootMargin: '200px' });
  imgs.forEach(function (i) { io.observe(i); });
})();
</script>
'@
}

function EA-SiteReport {
    param([string]$SiteName)
    $s = EA-ResolveSite -SiteName $SiteName
    @(
        ("站点: {0} ({1})" -f $s.name, $s.url),
        '',
        '=== 1. 预连接（放入 <head>） ===',
        (EA-PreconnectHead -SiteName $SiteName),
        '',
        '=== 2. 缓存头（保存为 _headers） ===',
        (EA-CacheHeaders -SiteName $SiteName),
        '',
        '=== 3. 图片懒加载（放到 </body> 前） ===',
        (EA-LazyJs)
    ) -join "`n"
}

function EA-AddDomainsToTargets {
    param([string[]]$Domains)
    $cfgPath = Join-Path (Split-Path -Parent $PSScriptRoot) 'config\network.json'
    $cfg = EA-GetNetworkCfg
    $targets = @($cfg.targets)
    $existing = @($targets | ForEach-Object { [string]$_.host })
    $added = 0
    foreach ($d in @($Domains)) {
        if (-not $d) { continue }
        if ($existing -contains $d) { continue }
        $targets += [pscustomobject]@{
            name = [string]$d
            host = [string]$d
            port = 443
            owned = $false
            public = $true
            group = '已安装软件'
        }
        $existing += $d
        $added++
    }
    $cfg.targets = $targets
    $json = $cfg | ConvertTo-Json -Depth 6
    [System.IO.File]::WriteAllText($cfgPath, $json, (New-Object System.Text.UTF8Encoding($false)))
    if (Get-Command EA-WriteAudit -ErrorAction SilentlyContinue) {
        EA-WriteAudit -Action 'ADD_TARGETS' -Detail ("added=$added")
    }
    return ("已加入 {0} 个只读诊断目标到 config/network.json（public=true，owned 保持不变）。" -f $added)
}
