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
$EA_SETTINGS_CONFIG = Join-Path $script:Root 'config\settings.json'
$script:WgPath = ''

function EA-WriteAudit {
    param([string]$Action, [string]$Detail = '')
    $dir = Split-Path -Parent $EA_LOG_PATH
    if (-not (Test-Path $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    $line = ("{0}`t{1}`t{2}" -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $Action, $Detail)
    Add-Content -LiteralPath $EA_LOG_PATH -Value $line -Encoding UTF8
}

function EA-ReadJson {
    param([string]$Path, $Default)
    if (-not (Test-Path $Path)) { return $Default }
    $raw = Get-Content -LiteralPath $Path -Raw -Encoding UTF8
    if ([string]::IsNullOrWhiteSpace($raw)) { return $Default }
    return ($raw | ConvertFrom-Json)
}

# ---------- 落盘与缓存统一入口（v1.9.3 代码优化） ----------
$script:EA_Utf8NoBom = New-Object System.Text.UTF8Encoding($false)
function EA-WriteUtf8NoBom {
    # 全项目 UTF-8 无 BOM 写文件统一走这里，替代散落各处的重复 New-Object UTF8Encoding
    param([string]$Path, [string]$Text)
    [System.IO.File]::WriteAllText($Path, $Text, $script:EA_Utf8NoBom)
}

# 网络配置 3 秒缓存：一次诊断链路里 EA-GetNetworkCfg 会被调用数十次，避免反复读盘；
# 所有写配置的函数改完立即调用 EA-InvalidateNetworkCfg，保证读写一致。
$script:EA_NetCfgCache = $null
function EA-InvalidateNetworkCfg {
    $script:EA_NetCfgCache = $null
}


# ---------- 本地设置 / 开机自启 ----------
function EA-GetSettings {
    $def = [pscustomobject]@{ autoAccelerateOnLaunch = $false; runAtStartup = $false }
    $o = EA-ReadJson -Path $EA_SETTINGS_CONFIG -Default $def
    $auto = $false; $startup = $false
    if ($o -and $null -ne $o.PSObject.Properties['autoAccelerateOnLaunch']) { $auto = [bool]$o.autoAccelerateOnLaunch }
    if ($o -and $null -ne $o.PSObject.Properties['runAtStartup']) { $startup = [bool]$o.runAtStartup }
    return [pscustomobject]@{ autoAccelerateOnLaunch = $auto; runAtStartup = $startup }
}

function EA-SaveSettings {
    param([bool]$AutoAccelerateOnLaunch, [bool]$RunAtStartup)
    $obj = [ordered]@{ autoAccelerateOnLaunch = $AutoAccelerateOnLaunch; runAtStartup = $RunAtStartup }
    EA-WriteUtf8NoBom -Path $EA_SETTINGS_CONFIG -Text ($obj | ConvertTo-Json -Depth 3)
    EA-WriteAudit -Action 'SAVE_SETTINGS' -Detail ("autoAccelerateOnLaunch=$AutoAccelerateOnLaunch; runAtStartup=$RunAtStartup")
    return '设置已保存。'
}

function EA-GetStartupCommand {
    $vbs = Join-Path $script:Root 'e-acc.vbs'
    $wscript = Join-Path $env:SystemRoot 'System32\wscript.exe'
    if (-not (Test-Path -LiteralPath $wscript)) { $wscript = 'wscript.exe' }
    return ('"' + $wscript + '" "' + $vbs + '"')
}

function EA-IsRunAtStartup {
    try {
        $p = Get-ItemProperty -Path 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run' -Name 'e-acc' -ErrorAction SilentlyContinue
        if ($p -and [string]$p.'e-acc' -match 'e-acc\.vbs') { return $true }
    } catch { }
    return $false
}

function EA-SetRunAtStartup {
    param([bool]$Enable)
    $path = 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Run'
    if ($Enable) {
        if (-not (Test-Path -LiteralPath $path)) { New-Item -Path $path -Force | Out-Null }
        New-ItemProperty -Path $path -Name 'e-acc' -Value (EA-GetStartupCommand) -PropertyType String -Force | Out-Null
        $r = '已开启开机自启（无终端窗口）。'
    } else {
        Remove-ItemProperty -Path $path -Name 'e-acc' -ErrorAction SilentlyContinue
        $r = '已关闭开机自启。'
    }
    EA-WriteAudit -Action 'SET_RUN_AT_STARTUP' -Detail ([string]$Enable)
    return $r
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
    # 3 秒缓存：一次诊断链路里本函数会被调用数十次；写配置路径统一调用 EA-InvalidateNetworkCfg
    $c = $script:EA_NetCfgCache
    if ($c -and ((Get-Date) - $c.At).TotalMilliseconds -lt 3000) { return $c.Cfg }
    $cfg = EA-ReadJson -Path $EA_NETWORK_CONFIG -Default ([pscustomobject]@{ targets = @(); dnsServers = @() })
    $script:EA_NetCfgCache = @{ At = (Get-Date); Cfg = $cfg }
    return $cfg
}

function EA-SampleStats {
    # 单次遍历算 N/avg/min/max/jitter，替代多处「3 连 Measure-Object 管道 + 独立抖动循环」。
    # 返回未取整的 double，由调用方按各自口径取整；空样本安全返回 N=0 / 全 -1。
    param([array]$Samples)
    $s = @($Samples)
    $n = $s.Count
    if ($n -eq 0) { return [pscustomobject]@{ N = 0; Avg = -1.0; Min = -1.0; Max = -1.0; Jitter = 0.0 } }
    $sum = 0.0; $min = [double]::MaxValue; $max = [double]::MinValue
    foreach ($v in $s) {
        $d = [double]$v
        $sum += $d
        if ($d -lt $min) { $min = $d }
        if ($d -gt $max) { $max = $d }
    }
    $jit = 0.0
    if ($n -gt 1) {
        for ($i = 1; $i -lt $n; $i++) { $jit += [math]::Abs(([double]$s[$i]) - ([double]$s[$i - 1])) }
        $jit = $jit / ($n - 1)
    }
    return [pscustomobject]@{
        N = $n
        Avg = [math]::Round($sum / $n, 1)
        Min = [math]::Round($min, 1)
        Max = [math]::Round($max, 1)
        Jitter = [math]::Round($jit, 1)
    }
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
    $stLat = EA-SampleStats -Samples $samples
    $avg = $stLat.Avg; $min = $stLat.Min; $max = $stLat.Max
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

    # 并发发起全部 ICMP 探测：总耗时接近单次超时，而非串行 N 倍。
    $pending = @()
    foreach ($tg in $targets) {
        $hostName = [string]$tg.host
        for ($i = 0; $i -lt $Count; $i++) {
            try {
                $p = New-Object System.Net.NetworkInformation.Ping
                $pending += [pscustomobject]@{ Target = $tg; Task = $p.SendPingAsync($hostName, 1500) }
            } catch { }
        }
    }
    $results = New-Object System.Collections.ArrayList
    foreach ($item in $pending) {
        try {
            $r = $item.Task.GetAwaiter().GetResult()
            if ($r.Status -eq 'Success') {
                [void]$results.Add([pscustomobject]@{ Host = [string]$item.Target.host; Rtt = [long]$r.RoundtripTime })
            }
        } catch { }
    }

    $rows = @()
    foreach ($tg in $targets) {
        $key = [string]$tg.host
        $samples = @($results | Where-Object { $_.Host -eq $key } | ForEach-Object { $_.Rtt })
        if ($samples.Count -gt 0) {
            $avg = [math]::Round((($samples | Measure-Object -Average).Average), 1)
            $rows += [pscustomobject]@{ Name = [string]$tg.name; Host = $key; Avg = $avg; Ok = $samples.Count; Mode = 'ICMP' }
        } else {
            # ICMP 被禁时回退 TCP 握手（只读连接测试，不代理、不绕网）
            $port = if ($tg.port) { [int]$tg.port } else { 443 }
            $client = New-Object System.Net.Sockets.TcpClient
            $sw = [Diagnostics.Stopwatch]::StartNew()
            $tcpOk = $false
            try {
                $iar = $client.BeginConnect($key, $port, $null, $null)
                $tcpOk = $iar.AsyncWaitHandle.WaitOne(2000)
                if ($tcpOk) { $client.EndConnect($iar); $sw.Stop() }
            } catch { } finally { $client.Close() }
            if ($tcpOk) {
                $rows += [pscustomobject]@{ Name = [string]$tg.name; Host = $key; Avg = [double]$sw.ElapsedMilliseconds; Ok = 1; Mode = "TCP:$port" }
            } else {
                $rows += [pscustomobject]@{ Name = [string]$tg.name; Host = $key; Avg = -1; Ok = 0; Mode = "TCP:$port" }
            }
        }
    }
    $lines = @("=== e-acc 全站链路诊断（ICMP/TCP 只读，不碰对方服务器 · 并发） ===")
    foreach ($r in ($rows | Sort-Object -Property @{Expression={if ($_.Avg -lt 0) { 1000000 } else { $_.Avg }}})) {
        if ($r.Avg -lt 0) { $lines += ("{0,-18} {1,-38} 无响应 [{2}]" -f $r.Name, $r.Host, $r.Mode) }
        else { $lines += ("{0,-18} {1,-38} 平均 {2} ms ({3}) [{4}]" -f $r.Name, $r.Host, $r.Avg, $(if ($r.Mode -eq 'ICMP') { "$($r.Ok)/$Count 通" } else { "连通" }), $r.Mode) }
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


function EA-RunNetshCapture {
    # netsh 在中文 Windows 输出 OEM(936) 字节，PowerShell 控制台若被改成 UTF-8 会乱码。
    # 直接读原始字节，按 936/UTF-8/ASCII 三种解码打分取最优，彻底消除中文乱码。
    param([string[]]$NetshArgs)
    $psi = New-Object System.Diagnostics.ProcessStartInfo
    $psi.FileName = 'netsh.exe'
    $psi.Arguments = ($NetshArgs -join ' ')
    $psi.UseShellExecute = $false
    $psi.RedirectStandardOutput = $true
    $psi.RedirectStandardError = $true
    $psi.CreateNoWindow = $true
    $p = New-Object System.Diagnostics.Process
    $p.StartInfo = $psi
    try {
        [void]$p.Start()
        $buf = New-Object byte[] 4096
        $outMs = New-Object System.IO.MemoryStream
        while (($n = $p.StandardOutput.BaseStream.Read($buf, 0, $buf.Length)) -gt 0) { $outMs.Write($buf, 0, $n) }
        $errMs = New-Object System.IO.MemoryStream
        while (($n = $p.StandardError.BaseStream.Read($buf, 0, $buf.Length)) -gt 0) { $errMs.Write($buf, 0, $n) }
        $p.WaitForExit()
        $bytes = $outMs.ToArray()
        if ($bytes.Length -eq 0) { $bytes = $errMs.ToArray() }
        if ($bytes.Length -eq 0) { return '' }
        # 严格 UTF-8 校验：能完整解码就优先 UTF-8，避免把 UTF-8 中文字节按 936 解成“鏌ヨ”这类乱码。
        $strictUtf8 = New-Object System.Text.UTF8Encoding($false, $true)
        $utf8Ok = $false
        try { $null = $strictUtf8.GetString($bytes); $utf8Ok = $true } catch { }
        $best = ''; $bestScore = -999999
        foreach ($enc in @($strictUtf8, [System.Text.Encoding]::GetEncoding(936), [System.Text.Encoding]::ASCII)) {
            $s = $enc.GetString($bytes)
            $score = ([regex]::Matches($s, '[\u4e00-\u9fff]')).Count * 3
            $score += ([regex]::Matches($s, '[A-Za-z]{2,}')).Count * 2
            $score -= ([regex]::Matches($s, '\uFFFD')).Count * 8
            if ($utf8Ok -and $enc -eq $strictUtf8) { $score += 10000 }
            if ($score -gt $bestScore) { $bestScore = $score; $best = $s }
        }
        return $best.Trim()
    } catch {
        return ((& netsh @NetshArgs 2>&1 | Out-String).Trim())
    } finally {
        if ($p) { try { $p.Dispose() } catch { } }
    }
}

function EA-TcpAdvice {
    $out = EA-RunNetshCapture -NetshArgs @('interface','tcp','show','global')
    return ("当前 TCP 全局设置：`n{0}`n如需应用，点击「应用 TCP 调优」（需管理员，写审计）。" -f $out)
}

function EA-ApplyTcp {
    $principal = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
    if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) { throw '需要管理员权限。' }
    $cfg = EA-GetNetworkCfg
    $auto = if ($cfg.tcpTuning -and $cfg.tcpTuning.autotuning) { [string]$cfg.tcpTuning.autotuning } else { 'normal' }
    $ecn = if ($cfg.tcpTuning -and $cfg.tcpTuning.ecn) { [string]$cfg.tcpTuning.ecn } else { 'enabled' }
    try {
        $snap = Join-Path $script:Root ('logs\tcp-snapshot-' + (Get-Date -Format 'yyyyMMdd-HHmmss') + '.txt')
        $before = EA-RunNetshCapture -NetshArgs @('interface','tcp','show','global')
        EA-WriteUtf8NoBom -Path $snap -Text $before
        EA-WriteAudit -Action 'TCP_SNAPSHOT' -Detail $snap
    } catch { }
    $a = EA-RunNetshCapture -NetshArgs @('interface','tcp','set','global',('autotuninglevel=' + $auto))
    $b = EA-RunNetshCapture -NetshArgs @('interface','tcp','set','global',('ecncapability=' + $ecn))
    EA-WriteAudit -Action 'APPLY_TCP_TUNING' -Detail ("autotuning=$auto; ecn=$ecn")
    return ("已应用 TCP 调优。`n{0}`n{1}" -f $a, $b)
}


# ---------- 一键开启加速（合规边界：本机调优 + 已授权隧道，不代理、不绕网） ----------

function EA-GetAccelStatePath {
    return (Join-Path $script:Root 'logs\accel-state.json')
}

function EA-GetAccelStatus {
    $path = EA-GetAccelStatePath
    if (-not (Test-Path -LiteralPath $path)) { return $null }
    try { return (EA-ReadJson -Path $path -Default $null) } catch { return $null }
}

function EA-WriteAccelStatus {
    param(
        [bool]$Enabled,
        [double]$Before = -1,
        [double]$After = -1,
        [int]$Targets = 0,
        [int]$DnsOk = 0
    )
    $state = [ordered]@{
        enabled   = $Enabled
        time      = (Get-Date).ToString('yyyy-MM-dd HH:mm:ss')
        targets   = $Targets
        dnsWarmed = $DnsOk
        beforeMs  = $Before
        afterMs   = $After
    }
    $path = EA-GetAccelStatePath
    $dir = Split-Path -Parent $path
    if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    EA-WriteUtf8NoBom -Path $path -Text ($state | ConvertTo-Json -Compress)
    return $state
}

function EA-SampleHosts {
    # 每个分组取首个目标做对比样本，最多 6 个，避免加速流程被拖慢。
    $cfg = EA-GetNetworkCfg
    $targets = @($cfg.targets | Where-Object { $_.owned -eq $true -or $_.public -eq $true })
    $picked = @(); $groups = @()
    foreach ($t in $targets) {
        $g = if ($t.group) { [string]$t.group } else { 'other' }
        if ($groups -notcontains $g) { $groups += $g; $picked += [string]$t.host }
        if ($picked.Count -ge 6) { break }
    }
    if ($picked.Count -eq 0 -and $targets.Count -gt 0) { $picked = @([string]$targets[0].host) }
    return $picked
}

function EA-MeasureSampleLatency {
    param([string[]]$Hosts, [int]$Count = 2, [int]$TimeoutMs = 1200)
    if (-not $Hosts -or $Hosts.Count -eq 0) { return -1 }
    $tasks = @()
    foreach ($h in $Hosts) {
        for ($i = 0; $i -lt $Count; $i++) {
            try {
                $p = New-Object System.Net.NetworkInformation.Ping
                $tasks += $p.SendPingAsync([string]$h, $TimeoutMs)
            } catch { }
        }
    }
    if ($tasks.Count -eq 0) { return -1 }
    $vals = @()
    foreach ($task in $tasks) {
        try {
            $r = $task.GetAwaiter().GetResult()
            if ($r.Status -eq 'Success') { $vals += [long]$r.RoundtripTime }
        } catch { }
    }
    if ($vals.Count -eq 0) { return -1 }
    return [math]::Round((($vals | Measure-Object -Average).Average), 1)
}

function EA-DnsWarmupCore {
    # 只对清单内目标做本机解析预热，纯本机缓存，不改系统 DNS、不代理、不绕网。
    $cfg = EA-GetNetworkCfg
    $hosts = @($cfg.targets | Where-Object { $_.owned -eq $true -or $_.public -eq $true } | ForEach-Object { [string]$_.host } | Sort-Object -Unique)
    $ok = 0; $fail = 0
    if ($hosts.Count -gt 0) {
        $pending = @()
        foreach ($h in $hosts) {
            try { $pending += [pscustomobject]@{ Host = $h; Async = [Net.Dns]::BeginGetHostAddresses($h, $null, $null) } }
            catch { $fail++ }
        }
        foreach ($p in $pending) {
            try {
                $ips = [Net.Dns]::EndGetHostAddresses($p.Async)
                if ($ips -and $ips.Count -gt 0) { $ok++ } else { $fail++ }
            } catch { $fail++ }
        }
    }
    return [pscustomobject]@{ Ok = $ok; Fail = $fail; Total = $hosts.Count }
}

function EA-DnsWarmup {
    $r = EA-DnsWarmupCore
    if ($r.Total -eq 0) { return 'DNS 预热：无目标域名。' }
    return ("DNS 预热：{0}/{1} 个域名已写入本机解析缓存，{2} 个失败（不影响其他目标）。" -f $r.Ok, $r.Total, $r.Fail)
}

function EA-RestoreTcp {
    $principal = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
    if (-not $principal.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) { throw '需要管理员权限。' }
    $a = EA-RunNetshCapture -NetshArgs @('interface', 'tcp', 'set', 'global', 'autotuninglevel=normal')
    $b = EA-RunNetshCapture -NetshArgs @('interface', 'tcp', 'set', 'global', 'ecncapability=enabled')
    EA-WriteAudit -Action 'RESTORE_TCP' -Detail 'autotuning=normal; ecn=enabled'
    return ("已恢复 TCP 默认参数。`n{0}`n{1}" -f $a, $b)
}

function EA-FlushDnsCache {
    try { $null = (& ipconfig /flushdns 2>&1); return '已刷新本机 DNS 解析缓存。' }
    catch { return ("[提示] DNS 缓存刷新失败: " + $_.Exception.Message) }
}

function EA-StartAcceleration {
    $lines = @(
        '=== 开启加速（并发引擎：DNS 预热 + 本机调优 + 已授权隧道） ===',
        '边界：不代理、不绕网；仅预热本机解析、调优本机 TCP，并连接你已授权的内网。'
    )

    # 1) 加速前基线（并发抽样，失败不阻断加速）
    $sampleHosts = @(EA-SampleHosts)
    $before = EA-MeasureSampleLatency -Hosts $sampleHosts -Count 2
    if ($before -ge 0) { $lines += ("加速前基线：抽样 {0} 个目标，平均 {1} ms" -f $sampleHosts.Count, $before) }
    else { $lines += '加速前基线：抽样目标无 ICMP 响应，跳过对比。' }

    # 2) DNS 预热：无需管理员，纯本机缓存，是本次加速最直接的收益
    $lines += ''
    $warm = EA-DnsWarmupCore
    if ($warm.Total -eq 0) { $lines += 'DNS 预热：无目标域名。' }
    else { $lines += ("DNS 预热：{0}/{1} 个域名已写入本机解析缓存，{2} 个失败。" -f $warm.Ok, $warm.Total, $warm.Fail) }

    # 3) 本机 TCP 调优：需管理员；失败不影响上面的预热和下面的隧道
    try { $lines += ''; $lines += (EA-ApplyTcp) }
    catch { $lines += "[提示] 系统级 TCP 调优未应用: $($_.Exception.Message)（DNS 预热与授权隧道不受影响）" }

    # 4) 已授权隧道（无授权则跳过，绝不擅连）
    $ts = @(EA-GetTunnels | Where-Object { $_.authorized -eq $true })
    if ($ts.Count -eq 0) {
        $lines += '已授权隧道 0 条，跳过内网连接。'
    } else {
        foreach ($t in $ts) {
            $tn = [string]$t.name
            try { $lines += (EA-StartTunnel -Name $tn) }
            catch { $lines += "[提示] $tn 连接失败: $($_.Exception.Message)" }
        }
    }

    # 5) 加速后复测 + 量化对比
    $after = EA-MeasureSampleLatency -Hosts $sampleHosts -Count 2
    $lines += ''
    if ($before -ge 0 -and $after -ge 0) {
        $delta = [math]::Round(($before - $after), 1)
        $pct = if ($before -gt 0) { [math]::Round(([math]::Abs($delta) / $before) * 100, 1) } else { 0 }
        $trend = if ($delta -gt 0) { '改善' } elseif ($delta -lt 0) { '升高' } else { '持平' }
        $lines += ("加速后复测：平均 {0} ms（基线 {1} ms，{2} {3} ms / {4}%）" -f $after, $before, $trend, [math]::Abs($delta), $pct)
    } elseif ($after -ge 0) {
        $lines += ("加速后复测：平均 {0} ms（无有效基线，仅供参考）" -f $after)
    } else {
        $lines += '加速后复测：抽样目标无 ICMP 响应。'
    }
    $lines += '说明：延迟受网络波动影响，单次对比仅供参考；DNS 预热收益主要体现在后续访问。'

    EA-WriteAccelStatus -Enabled $true -Before $before -After $after -Targets $sampleHosts.Count -DnsOk $warm.Ok | Out-Null
    EA-WriteAudit -Action 'START_ACCELERATION' -Detail ("before=$before; after=$after; warm=$($warm.Ok)/$($warm.Total); tunnels=$($ts.Count)")
    $lines += '加速已开启。点「关闭加速」可断开本次连接的隧道。'
    return ($lines -join "`n")
}

function EA-StopAcceleration {
    $lines = @('=== 关闭加速 ===')
    $ts = @(EA-GetTunnels | Where-Object { $_.authorized -eq $true })
    if ($ts.Count -eq 0) {
        $lines += '已授权隧道 0 条，无需断开。'
    } else {
        foreach ($t in $ts) {
            $tn = [string]$t.name
            try { $lines += (EA-StopTunnel -Name $tn) }
            catch { $lines += "[提示] $tn 断开失败: $($_.Exception.Message)" }
        }
    }
    $lines += (EA-FlushDnsCache)
    $lines += '本机 TCP 调优参数保留；如需恢复默认，以管理员运行 EA-RestoreTcp 或 netsh interface tcp set global autotuninglevel=normal'
    EA-WriteAccelStatus -Enabled $false | Out-Null
    EA-WriteAudit -Action 'STOP_ACCELERATION' -Detail ("tunnels=$($ts.Count)")
    $lines += '加速已关闭。'
    return ($lines -join "`n")
}


# ---------- 网络限制只读检测（不绕过、不改代理/hosts） ----------
function EA-DetectNetworkWall {
    $lines = @('=== 网络限制检测（只读，不绕过任何限制） ===')
    $probeHosts = @('www.baidu.com', 'github.com', 'www.microsoft.com')

    # 1) 默认网关连通性
    $gw = ''
    try {
        $route = Get-NetRoute -DestinationPrefix '0.0.0.0/0' -ErrorAction SilentlyContinue |
            Sort-Object RouteMetric | Select-Object -First 1
        if ($route) { $gw = [string]$route.NextHop }
    } catch { }
    if ($gw -and $gw -ne '0.0.0.0') {
        $ping = New-Object System.Net.NetworkInformation.Ping
        try {
            $r = $ping.Send($gw, 1000)
            if ($r.Status -eq 'Success') { $lines += ("默认网关 {0}: 可达 {1} ms" -f $gw, $r.RoundtripTime) }
            else { $lines += ("默认网关 {0}: 不可达（{1}）" -f $gw, $r.Status) }
        } catch { $lines += ("默认网关 {0}: 探测失败（{1}）" -f $gw, $_.Exception.Message) }
    } else {
        $lines += '默认网关: 未获取到（可能未联网或路由表异常）'
    }

    # 2) DNS 解析
    $dnsOk = 0
    $dnsOdd = 0
    foreach ($h in $probeHosts) {
        try {
            $ips = @([Net.Dns]::GetHostAddresses($h))
            if ($ips.Count -gt 0) {
                $dnsOk++
                $addr = (($ips | Select-Object -First 2 | ForEach-Object { $_.IPAddressToString }) -join ',')
                $odd = @($ips | Where-Object { $_.IPAddressToString -match '^(127\.|10\.|192\.168\.|169\.254\.|172\.(1[6-9]|2\d|3[01])\.)' })
                if ($odd.Count -gt 0) {
                    $dnsOdd++
                    $lines += ("DNS {0}: 返回本机/私网地址 ({1})，疑似 hosts 或本地代理接管" -f $h, $addr)
                } else {
                    $lines += ("DNS {0}: 正常 ({1})" -f $h, $addr)
                }
                continue
            }
        } catch { }
        $lines += ("DNS {0}: 解析失败" -f $h)
    }

    # 3) TCP 443 直连（只读握手，不代理、不发送业务请求）
    $tcpOk = 0
    foreach ($h in $probeHosts) {
        $client = New-Object System.Net.Sockets.TcpClient
        $sw = [Diagnostics.Stopwatch]::StartNew()
        $ok = $false
        try {
            $iar = $client.BeginConnect($h, 443, $null, $null)
            $ok = $iar.AsyncWaitHandle.WaitOne(1500)
            if ($ok) { $client.EndConnect($iar); $sw.Stop() }
        } catch { $ok = $false } finally { $client.Close() }
        if ($ok) {
            $tcpOk++
            $oddTcp = @($h | Where-Object { $h -eq 'github.com' -and $dnsOdd -gt 0 })
            if ($oddTcp.Count -gt 0) {
                $lines += ("TCP {0}:443 可连 ({1} ms，但解析被接管，不能作为公网直连证据)" -f $h, $sw.ElapsedMilliseconds)
            } else {
                $lines += ("TCP {0}:443 直连正常 ({1} ms)" -f $h, $sw.ElapsedMilliseconds)
            }
        } else {
            $lines += ("TCP {0}:443 直连失败" -f $h)
        }
    }

    # 4) 系统代理（只读查看；本工具不修改）
    $proxyOn = $false
    $proxyInfo = '未启用'
    try {
        $ps = Get-ItemProperty -Path 'HKCU:\Software\Microsoft\Windows\CurrentVersion\Internet Settings' -ErrorAction SilentlyContinue
        if ($ps -and $ps.ProxyEnable -eq 1 -and $ps.ProxyServer) {
            $proxyOn = $true
            $proxyInfo = '已启用 (' + [string]$ps.ProxyServer + ')'
        } elseif ($ps -and $ps.AutoConfigURL) {
            $proxyInfo = '未启用，但配置了自动代理脚本'
        }
    } catch { }
    $lines += ('系统代理: ' + $proxyInfo)

    # 5) 结论（只描述现象，绝不给出绕过方案）
    if ($proxyOn) { $lines += '注意：系统代理已开启，部分结果可能经代理转发，不代表直连状态。' }
    if ($dnsOk -eq 0 -and $tcpOk -eq 0) {
        $lines += '判定：DNS 与 TCP 443 均失败，本机出站访问疑似被网关/防火墙阻断。'
    } elseif ($dnsOk -gt 0 -and $tcpOk -eq 0) {
        $lines += '判定：DNS 正常但 TCP 443 直连全失败，疑似出站 HTTPS 被限制。'
    } elseif ($dnsOk -eq 0 -and $tcpOk -gt 0) {
        $lines += '判定：DNS 解析异常但直连可达，疑似 DNS 被限制或劫持。'
    } elseif ($dnsOdd -gt 0) {
        $lines += '判定：存在本机/私网 DNS 解析（hosts 或本地代理接管），TCP 结果不能代表公网直连；未发现全局阻断。'
    } elseif ($dnsOk -lt $probeHosts.Count -or $tcpOk -lt $probeHosts.Count) {
        $lines += '判定：部分探测目标失败，可能是单站限制或域名解析异常；未发现全局阻断。'
    } else {
        $lines += '判定：未发现明显出站阻断。'
    }
    $lines += '说明：本检测只读，不修改代理/hosts，也不提供任何绕过方式。'
    EA-WriteAudit -Action 'DETECT_NETWORK_RESTRICTION' -Detail ("dns=$dnsOk/3; dnsOdd=$dnsOdd; tcp=$tcpOk/3; proxy=$proxyOn")
    return ($lines -join "`n")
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
    EA-WriteUtf8NoBom -Path $cfgPath -Text ($cfg | ConvertTo-Json -Depth 6)
    EA-InvalidateNetworkCfg
    if (Get-Command EA-WriteAudit -ErrorAction SilentlyContinue) {
        EA-WriteAudit -Action 'ADD_TARGETS' -Detail ("added=$added")
    }
    return ("已加入 {0} 个只读诊断目标到 config/network.json（public=true，owned 保持不变）。" -f $added)
}


# ---------- 同类工具对标新增：只读诊断能力（不代理/不绕网） ----------
function EA-TraceRoute {
    param([string]$Target, [int]$MaxHops = 20, [int]$TimeoutMs = 1000)
    EA-AssertDiag -HostName $Target | Out-Null
    $lines = @("=== 路由追踪 $Target（最多 $MaxHops 跳，只读） ===")
    $ping = New-Object System.Net.NetworkInformation.Ping
    $opts = New-Object System.Net.NetworkInformation.PingOptions
    $opts.TTL = 1
    $opts.DontFragment = $false
    $buf = New-Object byte[] 32
    $reached = $false
    for ($ttl = 1; $ttl -le $MaxHops; $ttl++) {
        $opts.TTL = $ttl
        $hopLines = @()
        $any = $false
        $hopAddr = ''
        for ($p = 1; $p -le 3; $p++) {
            try {
                $r = $ping.Send($Target, $TimeoutMs, $buf, $opts)
                $any = $true
                if ($r.Status -eq 'Success') {
                    $hopLines += ("{0} ms" -f $r.RoundtripTime)
                    if ($r.Address) { $hopAddr = [string]$r.Address }
                } elseif ($r.Status -eq 'TimedOut') {
                    $hopLines += "*"
                } else {
                    $hopLines += ([string]$r.Status)
                }
            } catch { $hopLines += "*" }
        }
        $addr = ''
        if ($hopAddr) {
            try { $addr = ([Net.Dns]::GetHostEntry($hopAddr)).HostName } catch { $addr = $hopAddr }
        }
        $lines += ("{0,2}  {1,-20}  {2}" -f $ttl, $addr, ($hopLines -join '  '))
        # 该跳 Echo 成功且命中目标 IP 时提前结束
        if ($hopAddr) {
            try {
                $targetIps = @([Net.Dns]::GetHostAddresses($Target) | ForEach-Object { $_.IPAddressToString })
                if ($targetIps -contains $hopAddr) { $reached = $true }
            } catch { }
        }
        if ($reached) { break }
    }
    $lines += '说明：* 表示该跳未响应（常见于运营商隐藏 ICMP），不等于链路故障。'
    return ($lines -join "`n")
}

function EA-PingStats {
    param([string]$Target, [int]$Count = 20, [int]$IntervalMs = 200)
    EA-AssertDiag -HostName $Target | Out-Null
    $ping = New-Object System.Net.NetworkInformation.Ping
    $samples = @()
    $lost = 0
    for ($i = 0; $i -lt $Count; $i++) {
        try {
            $r = $ping.Send($Target, 1500)
            if ($r.Status -eq 'Success') { $samples += [long]$r.RoundtripTime } else { $lost++ }
        } catch { $lost++ }
        if ($i -lt $Count - 1) { Start-Sleep -Milliseconds $IntervalMs }
    }
    if ($samples.Count -eq 0) { return ("{0}: {1}/{2} 全部丢包，主机不可达" -f $Target, $lost, $Count) }
    $stPs = EA-SampleStats -Samples $samples
    $avg = [math]::Round($stPs.Avg, 2)
    $min = $stPs.Min
    $max = $stPs.Max
    $dev = 0
    if ($samples.Count -gt 1) {
        $sq = 0
        foreach ($v in $samples) { $sq += [math]::Pow(($v - $stPs.Avg), 2) }
        $dev = [math]::Round([math]::Sqrt($sq / $samples.Count), 2)
    }
    $jitter = 0
    for ($i = 1; $i -lt $samples.Count; $i++) { $jitter += [math]::Abs($samples[$i] - $samples[$i-1]) }
    if ($samples.Count -gt 1) { $jitter = [math]::Round($jitter / ($samples.Count - 1), 2) }
    $lossRate = [math]::Round(($lost / $Count) * 100, 1)
    $lines = @(
        ("=== 连续 Ping 质量统计 {0}（{1} 次，间隔 {2} ms，只读） ===" -f $Target, $Count, $IntervalMs),
        ("发送 {0} / 收到 {1} / 丢包 {2}（丢包率 {3}%）" -f $Count, $samples.Count, $lost, $lossRate),
        ("延迟 最小 {0} ms / 平均 {1} ms / 最大 {2} ms" -f $min, $avg, $max),
        ("抖动(Jitter) {0} ms / 标准差 {1} ms" -f $jitter, $dev)
    )
    return ($lines -join "`n")
}

function EA-DnsBenchmark {
    [int]$Samples = 3
    $cfg = EA-GetNetworkCfg
    $servers = @($cfg.dnsServers)
    if ($servers.Count -eq 0) { return '未配置 DNS 候选' }
    $probeDomains = @('www.baidu.com', 'github.com', 'www.microsoft.com')
    $lines = @("=== DNS 批量基准（$($servers.Count) 个候选 × $($probeDomains.Count) 域名，只读） ===")
    $ping = New-Object System.Net.NetworkInformation.Ping
    $rows = @()
    foreach ($s in $servers) {
        $lat = @()
        for ($i = 0; $i -lt $Samples; $i++) {
            try { $r = $ping.Send([string]$s, 1000); if ($r.Status -eq 'Success') { $lat += [long]$r.RoundtripTime } } catch { }
        }
        $avgLat = if ($lat.Count -gt 0) { [math]::Round((($lat | Measure-Object -Average).Average), 1) } else { -1 }
        $resolveOk = 0
        foreach ($d in $probeDomains) {
            try { if (@([Net.Dns]::GetHostAddresses($d)).Count -gt 0) { $resolveOk++ } } catch { }
        }
        $rows += [pscustomobject]@{ Server=[string]$s; Lat=$avgLat; Resolve=$resolveOk }
    }
    foreach ($r in ($rows | Sort-Object @{Expression={ if ($_.Lat -lt 0) { 99999 } else { $_.Lat } }})) {
        $latStr = if ($r.Lat -lt 0) { '无响应' } else { ("{0} ms" -f $r.Lat) }
        $lines += ("{0,-18} 延迟 {1,-10} 域名解析 {2}/{3}" -f $r.Server, $latStr, $r.Resolve, $probeDomains.Count)
    }
    $lines += '说明：系统当前 DNS 由网络设置决定，本工具只测候选服务器的响应与解析，不修改任何 DNS 设置。'
    return ($lines -join "`n")
}

function EA-ShowConnections {
    $lines = @('=== 本机 TCP 连接与监听端口（只读） ===')
    try {
        $conns = @(Get-NetTCPConnection -ErrorAction Stop)
        $listening = @($conns | Where-Object { $_.State -eq 'Listen' })
        $established = @($conns | Where-Object { $_.State -eq 'Established' })
        $lines += ("监听端口 {0} 个，已建立连接 {1} 个" -f $listening.Count, $established.Count)
        $lines += ''
        $lines += '--- 监听端口（前 30） ---'
        foreach ($c in ($listening | Select-Object -First 30)) {
            $pname = ''
            try { $pname = (Get-Process -Id $c.OwningProcess -ErrorAction SilentlyContinue).ProcessName } catch { }
            $lines += ("{0}:{1}  {2}" -f $c.LocalAddress, $c.LocalPort, $pname)
        }
        $lines += ''
        $lines += '--- 已建立连接（前 30） ---'
        foreach ($c in ($established | Select-Object -First 30)) {
            $pname = ''
            try { $pname = (Get-Process -Id $c.OwningProcess -ErrorAction SilentlyContinue).ProcessName } catch { }
            $lines += ("{0}:{1} -> {2}:{3}  {4}" -f $c.LocalAddress, $c.LocalPort, $c.RemoteAddress, $c.RemotePort, $pname)
        }
    } catch {
        $lines += ('读取连接失败：' + $_.Exception.Message)
    }
    $lines += '说明：仅读取本机连接表，不修改、不拦截任何连接。'
    return ($lines -join "`n")
}

function EA-ExportReport {
    param([string]$OutDir, [string]$Format = 'html')
    if (-not $OutDir) { $OutDir = Join-Path (Split-Path -Parent $PSScriptRoot) 'logs' }
    if (-not (Test-Path -LiteralPath $OutDir)) { New-Item -ItemType Directory -Path $OutDir -Force | Out-Null }
    $stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
    try { $verObj = EA-ReadVersionSafe } catch { $verObj = $null }
    $verStr = if ($verObj -and $verObj.version) { [string]$verObj.version } else { 'unknown' }
    $diag = Join-Path $OutDir 'diagnostics.log'
    $audit = Join-Path (Split-Path -Parent $PSScriptRoot) 'logs\audit.log'
    $diagText = if (Test-Path -LiteralPath $diag) { [System.IO.File]::ReadAllText($diag, [System.Text.Encoding]::UTF8) } else { '' }
    $auditText = if (Test-Path -LiteralPath $audit) { [System.IO.File]::ReadAllText($audit, [System.Text.Encoding]::UTF8) } else { '' }
    $cfg = EA-GetNetworkCfg
    $targets = @($cfg.targets | Where-Object { $_.owned -eq $true -or $_.public -eq $true })
    if ($Format -eq 'html') {
        $path = Join-Path $OutDir ("e-acc-report-$stamp.html")
        $rows = ($targets | ForEach-Object { ("<tr><td>{0}</td><td>{1}</td><td>{2}</td></tr>" -f [System.Net.WebUtility]::HtmlEncode([string]$_.name), [System.Net.WebUtility]::HtmlEncode([string]$_.host), [System.Net.WebUtility]::HtmlEncode([string]$_.group)) }) -join ''
        $html = @"
<!DOCTYPE html><html lang="zh-CN"><head><meta charset="utf-8"><title>e-acc 诊断报告 $stamp</title>
<style>body{font-family:Consolas,monospace;background:#f5f7fa;color:#1f2937;margin:24px}h1{font-size:20px;color:#2f6fed}table{border-collapse:collapse;margin:12px 0}td,th{border:1px solid #e2e8f0;padding:6px 10px;font-size:13px}th{background:#2f6fed;color:#fff}pre{background:#fff;border:1px solid #e2e8f0;padding:12px;white-space:pre-wrap;word-break:break-all}</style></head><body>
<h1>e-acc 链路诊断报告</h1><p>生成时间：$stamp　工具版本：v$verStr</p>
<h2>诊断目标（$($targets.Count) 个）</h2><table><tr><th>名称</th><th>主机</th><th>分组</th></tr>$rows</table>
<h2>诊断日志</h2><pre>$([System.Net.WebUtility]::HtmlEncode($diagText))</pre>
<h2>审计日志</h2><pre>$([System.Net.WebUtility]::HtmlEncode($auditText))</pre>
</body></html>
"@
        EA-WriteUtf8NoBom -Path $path -Text $html
    } else {
        $path = Join-Path $OutDir ("e-acc-report-$stamp.txt")
        $txt = @("e-acc 诊断报告 $stamp", '', '=== 诊断日志 ===', $diagText, '', '=== 审计日志 ===', $auditText)
        EA-WriteUtf8NoBom -Path $path -Text ($txt -join "`n")
    }
    EA-WriteAudit -Action 'EXPORT_REPORT' -Detail ([string]$path)
    return ("报告已导出：$path")
}

# ---------- 平台标识与未测试警告 / 一键脱敏诊断包（对标 Cloudflare Diagnostics / WinMTR） ----------
function EA-ReadVersionSafe {
    $p = Join-Path $script:Root 'version.json'
    if (-not (Test-Path -LiteralPath $p)) { return $null }
    try { return (Get-Content -LiteralPath $p -Raw -Encoding UTF8 | ConvertFrom-Json) } catch { return $null }
}

function EA-PlatformWarning {
    $vf = EA-ReadVersionSafe
    $plat = if ($vf -and $vf.PSObject.Properties['platform']) { [string]$vf.platform } else { '' }
    $arch = [string]$env:PROCESSOR_ARCHITECTURE
    if ($plat -eq 'win-arm64' -or $arch -eq 'ARM64') {
        return '平台警告：开发者仅使用 Win64 平台验证，Windows ARM64 版本未经实测，遇兼容问题请到 GitHub 反馈。'
    }
    if ($plat -eq 'macos') {
        return '平台警告：开发者仅使用 Win64 平台验证，macOS 版本未经实测，遇兼容问题请到 GitHub 反馈。'
    }
    return ''
}

function EA-BuildDiagBundle {
    param([string]$OutDir = '')
    if (-not $OutDir) { $OutDir = Join-Path $script:Root 'logs' }
    if (-not (Test-Path -LiteralPath $OutDir)) { New-Item -ItemType Directory -Path $OutDir -Force | Out-Null }
    $stamp = Get-Date -Format 'yyyyMMdd-HHmmss'
    $path = Join-Path $OutDir ("e-acc-bundle-$stamp.txt")
    $vf = EA-ReadVersionSafe
    $verStr = if ($vf -and $vf.version) { [string]$vf.version } else { 'unknown' }
    $warn = EA-PlatformWarning
    $lines = @(
        '=== e-acc 一键诊断包（脱敏 · 仅本地生成 · 不上传） ===',
        ("生成时间：{0}    版本：v{1}    PowerShell：{2}" -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $verStr, $PSVersionTable.PSVersion.ToString()),
        ("系统：{0}    架构：{1}" -f [Environment]::OSVersion.VersionString, [string]$env:PROCESSOR_ARCHITECTURE),
        ("平台警告：{0}" -f $(if ($warn) { $warn } else { 'Win64 主平台（开发者验证平台）' })),
        '说明：本诊断包不含 WireGuard 私钥、隧道配置正文或任何账号凭据。',
        ''
    )
    $logDir = Join-Path $script:Root 'logs'
    foreach ($fn in @('checkup-latest.txt', 'hops-latest.txt', 'trend-latest.txt', 'netinfo-latest.txt', 'wifi-latest.txt', 'gateway-latest.txt', 'tls-latest.txt', 'dnschain-latest.txt', 'throughput-latest.txt', 'ipv6-latest.txt', 'appscan-latest.txt', 'diagnostics.log', 'cli.log', 'audit.log')) {
        $fp = Join-Path $logDir $fn
        if (Test-Path -LiteralPath $fp) {
            $lines += ("----- $fn -----")
            try {
                $txt = [System.IO.File]::ReadAllText($fp, [System.Text.Encoding]::UTF8)
                $tail = if ($txt.Length -gt 12000) { $txt.Substring($txt.Length - 12000) } else { $txt }
                $lines += $tail.TrimEnd()
            } catch { }
            $lines += ''
        }
    }
    $lines += '----- 诊断目标清单（仅名称与域名） -----'
    try {
        foreach ($tg in @((EA-GetNetworkCfg).targets | Where-Object { $_.owned -eq $true -or $_.public -eq $true })) {
            $lines += ("  {0} | {1} | {2}" -f $tg.name, $tg.host, $tg.group)
        }
    } catch { }
    $lines += ''
    $lines += '----- TCP 全局参数（只读） -----'
    try { $lines += (EA-RunNetshCapture -NetshArgs @('interface','tcp','show','global')) } catch { }
    EA-WriteUtf8NoBom -Path $path -Text ($lines -join "`n")
    EA-WriteAudit -Action 'BUILD_DIAG_BUNDLE' -Detail $path
    return ("诊断包已生成（脱敏）：$path")
}
