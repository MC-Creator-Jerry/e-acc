#requires -Version 5.1
param([string]$Command = '', [string]$Target = '', [int]$Count = 3, [string]$Group = '', [string]$Format = 'html', [int]$TimeoutMs = 0)

# ===== P6 命令行无人值守模式：不加载 WinForms、不开窗口、不进单实例 =====
if ($Command) {
    $ErrorActionPreference = 'Stop'
    . (Join-Path $PSScriptRoot 'modules\e-acc-core.ps1')
    . (Join-Path $PSScriptRoot 'modules\e-acc-pro.ps1')
. (Join-Path $PSScriptRoot 'modules\e-acc-netdiag.ps1')
    . (Join-Path $PSScriptRoot 'modules\e-acc-appscan.ps1')
    $cliLogDir = Join-Path $script:Root 'logs'
    if (-not (Test-Path -LiteralPath $cliLogDir)) { New-Item -ItemType Directory -Path $cliLogDir -Force | Out-Null }
    function Write-CliOut { param([string]$S)
        [Console]::Out.WriteLine($S)
        try { Add-Content -LiteralPath (Join-Path $cliLogDir 'cli.log') -Value ("{0}`t{1}" -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $S) -Encoding UTF8 } catch { }
    }
    try {
        switch ($Command.ToLower()) {
            'checkup' { Write-CliOut (EA-NetworkCheckup) }
            'diag'    { Write-CliOut (EA-DiagnoseAll -Count $Count) }
            'group'   { Write-CliOut (EA-DiagGroup -Group $Group -Count $Count) }
            'hops'    { Write-CliOut (EA-TraceHops -Target $Target) }
            'deep'    { Write-CliOut (EA-DeepProbe -Target $Target) }
            'trend'   { Write-CliOut (EA-LatencyTrend -Target $Target) }
            'loss'    { Write-CliOut (EA-LossTimeline -Target $Target) }
            'score'   { Write-CliOut (EA-FormatLinkScore (EA-LinkScore -Target $Target -Count $Count)) }
            'recommend' { Write-CliOut (EA-RecommendTargets -Count $Count -Group $Group) }
            'bundle'  { Write-CliOut (EA-BuildDiagBundle) }
            'monitor' { Write-CliOut (EA-MonitorRound -Target $Target -Count $Count) }
            'netinfo' { Write-CliOut (EA-NetOverview) }
            'wifi'    { Write-CliOut (EA-WifiInfo) }
            'gateway' { Write-CliOut (EA-GatewayCheck -Target $Target) }
            'tls'     { Write-CliOut (EA-TlsProbe -Target $Target) }
            'dnschain' { Write-CliOut (EA-DnsChain -Target $Target) }
            'throughput' { Write-CliOut (EA-NetThroughput -Seconds $Count) }
            'ipv6'    { Write-CliOut (EA-Ipv6Check) }
            'appscan' {
                $tm = if ($TimeoutMs -gt 0) { $TimeoutMs } else { 1200 }
                Write-CliOut (EA-DiagnoseInstalledApps -TimeoutMs $tm)
            }
            'report'  {
                $r = EA-ExportReport -OutDir $cliLogDir -Format $Format
                Write-CliOut $r
            }
            default   { Write-CliOut ("未知命令: $Command。可用: checkup/diag/group/hops/deep/trend/loss/score/recommend/monitor/bundle/report/netinfo/wifi/gateway/tls/dnschain/throughput/ipv6/appscan") }
        }
    } catch { Write-CliOut ("[错误] " + $_.Exception.Message) }
    exit 0
}
Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
# 视觉样式 + 高分屏清晰渲染：关闭 DPI 虚拟化，避免界面被系统拉伸发虚
try { [System.Windows.Forms.Application]::EnableVisualStyles() } catch { }
try { [System.Windows.Forms.Application]::SetCompatibleTextRenderingDefault($false) } catch { }
try {
    Add-Type -TypeDefinition @'
using System;
using System.Runtime.InteropServices;
public static class EAccDpi {
    [DllImport("user32.dll")] public static extern bool SetProcessDPIAware();
}
'@ -ErrorAction SilentlyContinue
    [void][EAccDpi]::SetProcessDPIAware()
} catch { }

. (Join-Path $PSScriptRoot 'modules\e-acc-core.ps1')
. (Join-Path $PSScriptRoot 'modules\e-acc-update.ps1')
. (Join-Path $PSScriptRoot 'modules\e-acc-appscan.ps1')
. (Join-Path $PSScriptRoot 'modules\e-acc-pro.ps1')
. (Join-Path $PSScriptRoot 'modules\e-acc-netdiag.ps1')

# ===== 单实例：任务栏只保留一个 e-acc 图标 =====
$script:singletonCreated = $false
$script:singletonMutex = New-Object System.Threading.Mutex($true, 'e-acc-single-instance', [ref]$script:singletonCreated)
if (-not $script:singletonCreated) {
    # 已有实例：发命名事件唤醒它（哪怕它收进了托盘），再兜底 AppActivate
    try {
        $ev = [System.Threading.EventWaitHandle]::OpenExisting('e-acc-show-window')
        [void]$ev.Set()
    } catch {
        try { $wsSingleton = New-Object -ComObject WScript.Shell; [void]$wsSingleton.AppActivate('e-acc') } catch { }
    }
    exit 0
}

# ===== 配色 =====
$UI_BG      = [System.Drawing.Color]::FromArgb(245,247,250)
$UI_CARD    = [System.Drawing.Color]::FromArgb(255,255,255)
$UI_PRIMARY = [System.Drawing.Color]::FromArgb(47,111,237)
$UI_PRIM_HV = [System.Drawing.Color]::FromArgb(66,130,246)
$UI_DARK    = [System.Drawing.Color]::FromArgb(31,41,55)
$UI_SUB     = [System.Drawing.Color]::FromArgb(107,114,128)
$UI_BORDER  = [System.Drawing.Color]::FromArgb(226,232,240)
$UI_RED     = [System.Drawing.Color]::FromArgb(239,68,68)
$UI_GREEN   = [System.Drawing.Color]::FromArgb(16,185,129)
$UI_WARN    = [System.Drawing.Color]::FromArgb(245,158,11)
# ===== DPI 自适应：布局坐标与字体统一按缩放系数放大，150% 高分屏不再挤压错位 =====
try {
    $gDpi = [System.Drawing.Graphics]::FromHwnd([IntPtr]::Zero)
    $script:DPI_RAW = [double]$gDpi.DpiX / 96.0
    $gDpi.Dispose()
} catch { $script:DPI_RAW = 1.0 }
if ($script:DPI_RAW -le 0) { $script:DPI_RAW = 1.0 }
try {
    $wa = [System.Windows.Forms.Screen]::PrimaryScreen.WorkingArea
    $fitW = [double]($wa.Width - 40) / 980.0
    $fitH = [double]($wa.Height - 60) / 700.0
    $fitScale = [Math]::Min($fitW, $fitH)
} catch { $fitScale = 2.0 }
$script:UI_SCALE = [Math]::Min($script:DPI_RAW, [Math]::Max(0.85, $fitScale))
$script:UI_SCALE = [Math]::Round($script:UI_SCALE, 2)

function New-UiFont {
    param([double]$Px = 12, [bool]$Bold = $false, [string]$Family = 'Microsoft YaHei UI')
    $style = if ($Bold) { [System.Drawing.FontStyle]::Bold } else { [System.Drawing.FontStyle]::Regular }
    return New-Object System.Drawing.Font($Family, [single]($Px * $script:UI_SCALE), $style, [System.Drawing.GraphicsUnit]::Pixel)
}
$FONT_UI     = New-UiFont 12
$FONT_MONO   = New-Object System.Drawing.Font('Consolas', [single](13.0 * $script:UI_SCALE), [System.Drawing.FontStyle]::Regular, [System.Drawing.GraphicsUnit]::Pixel)
$FONT_TITLE  = New-UiFont 22 $true
$FONT_SUB    = New-UiFont 11
$FONT_SEC    = New-UiFont 15 $true
$FONT_TAB    = New-UiFont 12
$FONT_TAB_ON = New-UiFont 12 $true

function Set-UiRound {
    param($Ctrl, [int]$Radius)
    try {
        $r = New-Object System.Drawing.Rectangle(0, 0, [Math]::Max(1, $Ctrl.Width), [Math]::Max(1, $Ctrl.Height))
        $d = [Math]::Min([Math]::Max(2, $Radius * 2), [Math]::Min($r.Width, $r.Height))
        $path = New-Object System.Drawing.Drawing2D.GraphicsPath
        $path.AddArc($r.X, $r.Y, $d, $d, 180, 90)
        $path.AddArc($r.Right - $d, $r.Y, $d, $d, 270, 90)
        $path.AddArc($r.Right - $d, $r.Bottom - $d, $d, $d, 0, 90)
        $path.AddArc($r.X, $r.Bottom - $d, $d, $d, 90, 90)
        $path.CloseFigure()
        $old = $Ctrl.Region
        $Ctrl.Region = New-Object System.Drawing.Region($path)
        if ($old) { $old.Dispose() }
        $path.Dispose()
    } catch { }
}
function Get-UiBoundsList {
    param($Parent, $List)
    foreach ($c in @($Parent.Controls)) {
        [void]$List.Add([pscustomobject]@{ C = $c; L = [int]$c.Left; T = [int]$c.Top; W = [int]$c.Width; H = [int]$c.Height; Dock = [string]$c.Dock; TabPage = ($c -is [System.Windows.Forms.TabPage]) })
        Get-UiBoundsList $c $List
    }
}
function Apply-UiBoundsList {
    param($List)
    $sf = $script:UI_SCALE
    foreach ($it in $List) {
        $c = $it.C
        if ($it.TabPage) { continue }
        if ($it.Dock -eq 'Top' -or $it.Dock -eq 'Bottom') {
            $c.Height = [int][Math]::Round($it.H * $sf)
        } elseif ($it.Dock -eq 'Left' -or $it.Dock -eq 'Right') {
            $c.Width = [int][Math]::Round($it.W * $sf)
        } elseif ($it.Dock -eq 'Fill') {
            # 铺满由父容器决定
        } else {
            $c.Location = New-Object System.Drawing.Point([int][Math]::Round($it.L * $sf), [int][Math]::Round($it.T * $sf))
            $c.Size = New-Object System.Drawing.Size([int][Math]::Round($it.W * $sf), [int][Math]::Round($it.H * $sf))
        }
        if ($c -is [System.Windows.Forms.Button]) { Set-UiRound $c ([int](8 * $sf)) }
        elseif ($c.Tag -eq 'card') { Set-UiRound $c ([int](14 * $sf)) }
        elseif ($c.Tag -eq 'pill') { Set-UiRound $c ([int](12 * $sf)) }
    }
}

function Save-DiagLine {
    param([string]$Text)
    # 诊断输出自动落盘；失败静默，绝不影响 UI
    try {
        $dir = Join-Path $script:Root 'logs'
        if (-not (Test-Path -LiteralPath $dir)) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
        $log = Join-Path $dir 'diagnostics.log'
        $line = '[{0}] {1}' -f (Get-Date -Format 'yyyy-MM-dd HH:mm:ss'), $Text
        Add-Content -LiteralPath $log -Value $line -Encoding UTF8
    } catch { }
}

function Append-Text {
    param([System.Windows.Forms.RichTextBox]$Box, [string]$Text, $Color = $null)
    if (-not $Box) { return }
    $prev = $Box.SelectionColor
    if ($Color) { $Box.SelectionColor = $Color }
    elseif ($Text.StartsWith('===')) { $Box.SelectionColor = $UI_PRIMARY }
    elseif ($Text.StartsWith('[错误]')) { $Box.SelectionColor = $UI_RED }
    $Box.AppendText($Text + [Environment]::NewLine)
    $Box.SelectionColor = $prev
    $Box.ScrollToCaret()
    # 链路诊断输出持久化：窗口关掉后仍可在 logs/diagnostics.log 查看
    if ($script:outLink -and [object]::ReferenceEquals($Box, $script:outLink)) {
        Save-DiagLine -Text $Text
    }
}
function Show-Error {
    param([System.Windows.Forms.RichTextBox]$Box, $Err)
    Append-Text $Box ("[错误] " + $Err.Exception.Message) $UI_RED
}
function Refresh-TunnelList {
    $script:lstTunnels.Items.Clear()
    foreach ($t in @(EA-GetTunnels)) {
        $flag = if ($t.authorized) { '已授权' } else { '未授权' }
        $script:lstTunnels.Items.Add(("{0} [{1}]" -f $t.name, $flag)) | Out-Null
    }
}
function Get-SelectedTunnelName {
    if ($script:lstTunnels.SelectedItem) {
        return ([string]$script:lstTunnels.SelectedItem -replace '\s*\[(已授权|未授权)\]\s*$', '')
    }
    return $null
}

function Show-UpdateDialog {
    # 返回 $true 表示已下载并应用了更新，需要重启
    Append-Text $script:outLink '正在检查更新...' $UI_WARN
    try {
        $info = EA-CheckForUpdate
    } catch {
        Append-Text $script:outLink ("[更新] 检查失败: " + $_.Exception.Message) $UI_RED
        return $false
    }
    if (-not $info.HasUpdate) {
        Append-Text $script:outLink ("[更新] 已是最新版本 v" + $info.Local) $UI_GREEN
        return $false
    }
    $msg = "发现新版本 v$($info.Latest)（当前 v$($info.Local)）。`n`n更新说明：`n$($info.Notes)`n`n立即下载并更新？更新会备份原程序文件，不会改动你的 config/ 与 logs/。更新后需重启 e-acc。"
    $r = [System.Windows.Forms.MessageBox]::Show($msg, 'e-acc 更新', 'YesNo', 'Question')
    if ($r -ne 'Yes') { return $false }
    try {
        Append-Text $script:outLink '[更新] 下载更新包...' $UI_WARN
        $zip = EA-DownloadUpdate -Url $info.AssetUrl
        $result = EA-ApplyUpdate -ZipPath $zip
        Append-Text $script:outLink ("[更新] " + $result) $UI_GREEN
        $verNew = EA-GetVersionFile
        $verLabel.Text = 'v' + $verNew.version
        return $true
    } catch {
        Show-Error $script:outLink $_
        return $false
    }
}


function Show-SettingsDialog {
    $dlg = New-Object System.Windows.Forms.Form
    $dlg.Text = 'e-acc 设置'
    $dlg.Size = New-Object System.Drawing.Size(430, 240)
    $dlg.StartPosition = 'CenterParent'
    $dlg.FormBorderStyle = 'FixedDialog'
    $dlg.MaximizeBox = $false
    $dlg.MinimizeBox = $false
    $dlg.BackColor = $UI_BG
    $dlg.Font = $FONT_UI

    $st = EA-GetSettings
    $chkAccel = New-Object System.Windows.Forms.CheckBox
    $chkAccel.Text = '打开 e-acc 时自动开启加速'
    $chkAccel.Location = New-Object System.Drawing.Point(24, 22)
    $chkAccel.Size = New-Object System.Drawing.Size(370, 24)
    $chkAccel.Checked = [bool]$st.autoAccelerateOnLaunch
    $chkStartup = New-Object System.Windows.Forms.CheckBox
    $chkStartup.Text = '开机自动启动 e-acc（无终端窗口）'
    $chkStartup.Location = New-Object System.Drawing.Point(24, 58)
    $chkStartup.Size = New-Object System.Drawing.Size(370, 24)
    $chkStartup.Checked = EA-IsRunAtStartup
    $tip = New-Object System.Windows.Forms.Label
    $tip.Text = '自动开启加速只会连接已授权隧道并做本机调优，不代理、不绕网。'
    $tip.Location = New-Object System.Drawing.Point(24, 96)
    $tip.Size = New-Object System.Drawing.Size(370, 34)
    $tip.ForeColor = $UI_SUB
    $btnOk = New-Object System.Windows.Forms.Button
    $btnOk.Text = '保存'
    $btnOk.Location = New-Object System.Drawing.Point(160, 150)
    $btnOk.Size = New-Object System.Drawing.Size(100, 30)
    $btnOk.DialogResult = 'OK'
    $btnCancel = New-Object System.Windows.Forms.Button
    $btnCancel.Text = '取消'
    $btnCancel.Location = New-Object System.Drawing.Point(280, 150)
    $btnCancel.Size = New-Object System.Drawing.Size(100, 30)
    $btnCancel.DialogResult = 'Cancel'
    $dlg.Controls.AddRange(@($chkAccel, $chkStartup, $tip, $btnOk, $btnCancel))
    $dlg.AcceptButton = $btnOk
    $dlg.CancelButton = $btnCancel
    try {
        $dlgList = New-Object System.Collections.ArrayList
        Get-UiBoundsList $dlg $dlgList
        $dlg.Size = New-Object System.Drawing.Size([int][Math]::Round(430 * $script:UI_SCALE), [int][Math]::Round(240 * $script:UI_SCALE))
        Apply-UiBoundsList $dlgList
    } catch { }
    if ($dlg.ShowDialog($form) -ne 'OK') { return }
    try {
        [void](EA-SaveSettings -AutoAccelerateOnLaunch ([bool]$chkAccel.Checked) -RunAtStartup ([bool]$chkStartup.Checked))
        $msg = EA-SetRunAtStartup -Enable ([bool]$chkStartup.Checked)
        Append-Text $script:outLink ('[设置] 已保存；' + $msg) $UI_GREEN
    } catch { Show-Error $script:outLink $_ }
}

function Start-AutoCheck {
    # background runspace: never block the form; failures are silent
    $ver = EA-GetVersionFile
    if (-not $ver.checkOnStart) { return }
    try {
        $sb = {
            param($Repo)
            try {
                [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
                try { [Net.ServicePointManager]::CheckCertificateRevocationList = $false } catch { }
                $h = @{ 'User-Agent'='e-acc-updater'; 'Accept'='application/vnd.github+json' }
                $rel = Invoke-RestMethod -Uri ('https://api.github.com/repos/' + $Repo + '/releases/latest') -Headers $h -TimeoutSec 8
                return ([string]$rel.tag_name -replace '^v','')
            } catch { return '' }
        }
        $rs = [runspacefactory]::CreateRunspace()
        $rs.Open()
        $ps = [powershell]::Create()
        $ps.Runspace = $rs
        [void]$ps.AddScript($sb).AddArgument([string]$ver.repo)
        $handle = $ps.BeginInvoke()
        $script:_acPs = $ps
        $script:_acRs = $rs
        $script:_acHandle = $handle
        $timer = New-Object System.Windows.Forms.Timer
        $timer.Interval = 400
        $script:_acTimer = $timer
        $timer.add_Tick({
            if ($script:_acHandle.IsCompleted) {
                $script:_acTimer.Stop()
                try {
                    $latest = ''
                    $res = $script:_acPs.EndInvoke($script:_acHandle)
                    if ($res -and $res.Count -gt 0) { $latest = [string]$res[0] }
                    if ($latest -and (EA-CompareVersion -A $latest -B ([string](EA-GetVersionFile).version))) {
                        $statusLabel.Text = '  发现新版本 v' + $latest + '  ·  点右上角[检查更新]升级'
                    }
                } catch { }
                $script:_acPs.Dispose()
                $script:_acRs.Dispose()
                $script:_acTimer.Dispose()
            }
        })
        $timer.Start()
    } catch { }
}

# ===== 窗体 =====
$form = New-Object System.Windows.Forms.Form
$form.Text = 'e-acc - 授权网络工具箱'
$form.Size = New-Object System.Drawing.Size(980, 700)
$form.StartPosition = 'CenterScreen'
$form.MinimumSize = New-Object System.Drawing.Size(860, 600)
$form.BackColor = $UI_BG
$form.Font = $FONT_UI
$form.ShowInTaskbar = $true
$iconPath = Join-Path $PSScriptRoot 'e-acc.ico'
if (Test-Path -LiteralPath $iconPath) {
    try { $form.Icon = New-Object System.Drawing.Icon($iconPath) } catch { }
}

# ===== 系统托盘固定图标：关窗口不退出，双击/右键随时唤起 =====
$script:exitRequested = $false
$trayIcon = New-Object System.Windows.Forms.NotifyIcon
if (Test-Path -LiteralPath $iconPath) {
    try { $trayIcon.Icon = New-Object System.Drawing.Icon($iconPath) } catch { }
}
$trayIcon.Text = 'e-acc 授权网络工具箱（双击打开）'
$trayIcon.Visible = $true

$trayMenu = New-Object System.Windows.Forms.ContextMenuStrip
$trayOpen = $trayMenu.Items.Add('打开主界面')
$trayAccel = $trayMenu.Items.Add('一键开启加速')
[void]$trayMenu.Items.Add((New-Object System.Windows.Forms.ToolStripSeparator))
$trayQuit = $trayMenu.Items.Add('退出 e-acc')
$trayIcon.ContextMenuStrip = $trayMenu

function Show-MainWindow {
    $form.Show()
    $form.WindowState = [System.Windows.Forms.FormWindowState]::Normal
    $form.Activate()
}

$trayOpen.Add_Click({ Show-MainWindow })
$trayAccel.Add_Click({ Show-MainWindow; Invoke-AccelToggle })
$trayQuit.Add_Click({
    $script:exitRequested = $true
    $trayIcon.Visible = $false
    $form.Close()
})
$trayIcon.Add_DoubleClick({ Show-MainWindow })

# 点窗口 X：收进托盘而不是退出
$form.Add_FormClosing({
    param($s, $e)
    if (-not $script:exitRequested) {
        $e.Cancel = $true
        $form.Hide()
        try { $trayIcon.ShowBalloonTip(2000, 'e-acc', '已收进托盘，双击图标可重新打开', [System.Windows.Forms.ToolTipIcon]::Info) } catch { }
    }
})

# 命名事件：重复启动快捷方式时唤起已隐藏的托盘窗口
try {
    $script:showEvent = New-Object System.Threading.EventWaitHandle($false, [System.Threading.EventResetMode]::AutoReset, 'e-acc-show-window')
} catch { $script:showEvent = $null }
$script:trayWatch = New-Object System.Windows.Forms.Timer
$script:trayWatch.Interval = 400
$script:trayWatch.Add_Tick({
    if ($script:showEvent -and $script:showEvent.WaitOne(0)) { Show-MainWindow }
})
$script:trayWatch.Start()

# 顶部标题栏
$header = New-Object System.Windows.Forms.Panel
$header.Dock = 'Top'
$header.Height = 76
$header.BackColor = $UI_DARK
$header.add_Paint({
    param($s, $e)
    try {
        $br = New-Object System.Drawing.Rectangle(0, ($s.Height - 3), $s.Width, 3)
        $gb = New-Object System.Drawing.Drawing2D.LinearGradientBrush($br, [System.Drawing.Color]::FromArgb(37, 99, 235), [System.Drawing.Color]::FromArgb(56, 189, 248), 0)
        $e.Graphics.FillRectangle($gb, $br)
        $gb.Dispose()
    } catch { }
})
$form.Controls.Add($header)

$logoBox = New-Object System.Windows.Forms.PictureBox
$logoBox.Location = New-Object System.Drawing.Point(20, 18)
$logoBox.Size = New-Object System.Drawing.Size(40, 40)
$logoBox.BackColor = [System.Drawing.Color]::Transparent
$logoBox.SizeMode = 'Zoom'
try {
    $logoFile = Join-Path $PSScriptRoot 'assets\e-acc-icon-512.png'
    if (Test-Path -LiteralPath $logoFile) {
        $fsL = [System.IO.File]::OpenRead($logoFile)
        try {
            $tmpL = [System.Drawing.Image]::FromStream($fsL)
            try { $logoBox.Image = New-Object System.Drawing.Bitmap($tmpL) } finally { $tmpL.Dispose() }
        } finally { $fsL.Dispose() }
    }
} catch { }
$header.Controls.Add($logoBox)

$title = New-Object System.Windows.Forms.Label
$title.Text = 'e-acc'
$title.Font = $FONT_TITLE
$title.ForeColor = [System.Drawing.Color]::White
$title.BackColor = [System.Drawing.Color]::Transparent
$title.Location = New-Object System.Drawing.Point(70, 12)
$title.Size = New-Object System.Drawing.Size(170, 34)
$header.Controls.Add($title)

$subtitle = New-Object System.Windows.Forms.Label
$subtitle.Text = '授权网络工具箱  ·  本地运行  ·  只读诊断'
$subtitle.Font = $FONT_SUB
$subtitle.ForeColor = [System.Drawing.Color]::FromArgb(148, 163, 184)
$subtitle.BackColor = [System.Drawing.Color]::Transparent
$subtitle.Location = New-Object System.Drawing.Point(70, 47)
$subtitle.Size = New-Object System.Drawing.Size(360, 20)
$header.Controls.Add($subtitle)

$ver = EA-GetVersionFile
$verLabel = New-Object System.Windows.Forms.Label
$verLabel.Text = 'v' + $ver.version
$verLabel.Font = $FONT_SUB
$verLabel.ForeColor = [System.Drawing.Color]::FromArgb(148, 163, 184)
$verLabel.BackColor = [System.Drawing.Color]::Transparent
$verLabel.Location = New-Object System.Drawing.Point(670, 26)
$verLabel.Size = New-Object System.Drawing.Size(52, 22)
$verLabel.Anchor = 'Top,Right'
$verLabel.TextAlign = 'MiddleRight'
$header.Controls.Add($verLabel)

$badge = New-Object System.Windows.Forms.Label
$badge.Text = '只读诊断 · 不代理'
$badge.Font = $FONT_SUB
$badge.ForeColor = [System.Drawing.Color]::FromArgb(167, 243, 208)
$badge.BackColor = [System.Drawing.Color]::FromArgb(22, 101, 52)
$badge.Location = New-Object System.Drawing.Point(820, 20)
$badge.Size = New-Object System.Drawing.Size(132, 28)
$badge.Anchor = 'Top,Right'
$badge.TextAlign = 'MiddleCenter'
$badge.Tag = 'pill'
$header.Controls.Add($badge)

$btnQuickAccel = New-Object System.Windows.Forms.Button
$btnQuickAccel.Text = '一键开启加速'
$btnQuickAccel.Location = New-Object System.Drawing.Point(468, 18)
$btnQuickAccel.Size = New-Object System.Drawing.Size(124, 32)
$btnQuickAccel.Anchor = 'Top,Right'
$btnQuickAccel.FlatStyle = 'Flat'
$btnQuickAccel.BackColor = $UI_PRIMARY
$btnQuickAccel.ForeColor = [System.Drawing.Color]::White
$btnQuickAccel.FlatAppearance.BorderSize = 0
$btnQuickAccel.FlatAppearance.MouseOverBackColor = $UI_PRIM_HV
$btnQuickAccel.FlatAppearance.MouseDownBackColor = [System.Drawing.Color]::FromArgb(29, 78, 216)
$btnQuickAccel.Font = $FONT_UI
$btnQuickAccel.Cursor = 'Hand'
$header.Controls.Add($btnQuickAccel)

$btnSettings = New-Object System.Windows.Forms.Button
$btnSettings.Text = '设置'
$btnSettings.Location = New-Object System.Drawing.Point(600, 18)
$btnSettings.Size = New-Object System.Drawing.Size(64, 32)
$btnSettings.Anchor = 'Top,Right'
$btnSettings.FlatStyle = 'Flat'
$btnSettings.BackColor = [System.Drawing.Color]::FromArgb(55, 65, 81)
$btnSettings.ForeColor = [System.Drawing.Color]::White
$btnSettings.FlatAppearance.BorderSize = 0
$btnSettings.FlatAppearance.MouseOverBackColor = [System.Drawing.Color]::FromArgb(75, 85, 99)
$btnSettings.FlatAppearance.MouseDownBackColor = [System.Drawing.Color]::FromArgb(31, 41, 55)
$btnSettings.Font = $FONT_UI
$btnSettings.Cursor = 'Hand'
$header.Controls.Add($btnSettings)

$btnUpdate = New-Object System.Windows.Forms.Button
$btnUpdate.Text = '检查更新'
$btnUpdate.Location = New-Object System.Drawing.Point(724, 18)
$btnUpdate.Size = New-Object System.Drawing.Size(88, 32)
$btnUpdate.Anchor = 'Top,Right'
$btnUpdate.FlatStyle = 'Flat'
$btnUpdate.Font = $FONT_UI
$btnUpdate.Cursor = 'Hand'
$btnUpdate.BackColor = [System.Drawing.Color]::FromArgb(55, 65, 81)
$btnUpdate.ForeColor = [System.Drawing.Color]::White
$btnUpdate.FlatAppearance.BorderSize = 0
$btnUpdate.FlatAppearance.MouseOverBackColor = [System.Drawing.Color]::FromArgb(75, 85, 105)
$btnUpdate.FlatAppearance.MouseDownBackColor = [System.Drawing.Color]::FromArgb(31, 41, 55)
$header.Controls.Add($btnUpdate)


$tabs = New-Object System.Windows.Forms.TabControl
$tabs.Dock = 'Fill'
$tabs.Font = $FONT_UI
$tabs.Padding = New-Object System.Drawing.Point(16, 8)
$tabs.BackColor = [System.Drawing.Color]::White
$tabs.DrawMode = [System.Windows.Forms.TabDrawMode]::OwnerDrawFixed
$tabs.SizeMode = [System.Windows.Forms.TabSizeMode]::Fixed
$tabs.ItemSize = New-Object System.Drawing.Size(104, 38)
$tabs.Add_DrawItem({
    param($s, $e)
    try {
        $idx = $e.Index
        if ($idx -lt 0 -or $idx -ge $s.TabPages.Count) { return }
        $g = $e.Graphics
        $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
        $sel = ($idx -eq $s.SelectedIndex)
        $bgBrush = New-Object System.Drawing.SolidBrush([System.Drawing.Color]::White)
        $g.FillRectangle($bgBrush, $e.Bounds)
        $bgBrush.Dispose()
        $font = if ($sel) { $FONT_TAB_ON } else { $FONT_TAB }
        $col = if ($sel) { $UI_PRIMARY } else { $UI_SUB }
        $txtRect = New-Object System.Drawing.Rectangle($e.Bounds.X, $e.Bounds.Y, $e.Bounds.Width, ($e.Bounds.Height - [int](4 * $script:UI_SCALE)))
        [System.Windows.Forms.TextRenderer]::DrawText($g, $s.TabPages[$idx].Text, $font, $txtRect, $col, ([System.Windows.Forms.TextFormatFlags]::HorizontalCenter -bor [System.Windows.Forms.TextFormatFlags]::VerticalCenter))
        if ($sel) {
            $barH = [Math]::Max(2, [int](3 * $script:UI_SCALE))
            $barW = [int]($e.Bounds.Width * 0.46)
            $bx = $e.Bounds.X + [int](($e.Bounds.Width - $barW) / 2)
            $by = $e.Bounds.Bottom - $barH - [int](3 * $script:UI_SCALE)
            $bb = New-Object System.Drawing.SolidBrush($UI_PRIMARY)
            $g.FillRectangle($bb, $bx, $by, $barW, $barH)
            $bb.Dispose()
        }
    } catch { }
})
$form.Controls.Add($tabs)

function New-Tab([string]$Text) {
    $p = New-Object System.Windows.Forms.TabPage
    $p.Text = $Text
    $p.BackColor = $UI_BG
    $tabs.Controls.Add($p)
    return $p
}
function New-Button([string]$Text, [int]$X, [int]$Y, [int]$W = 110, [int]$H = 34, [bool]$Primary = $false) {
    $b = New-Object System.Windows.Forms.Button
    $b.Text = $Text
    $b.Location = New-Object System.Drawing.Point($X, $Y)
    $b.Size = New-Object System.Drawing.Size($W, $H)
    $b.FlatStyle = 'Flat'
    $b.Font = $FONT_UI
    $b.Cursor = 'Hand'
    if ($Primary) {
        $b.BackColor = $UI_PRIMARY
        $b.ForeColor = [System.Drawing.Color]::White
        $b.FlatAppearance.BorderSize = 0
        $b.FlatAppearance.MouseOverBackColor = $UI_PRIM_HV
        $b.FlatAppearance.MouseDownBackColor = [System.Drawing.Color]::FromArgb(30,90,210)
    } else {
        $b.BackColor = $UI_CARD
        $b.ForeColor = $UI_DARK
        $b.FlatAppearance.BorderColor = $UI_BORDER
        $b.FlatAppearance.BorderSize = 1
        $b.FlatAppearance.MouseOverBackColor = [System.Drawing.Color]::FromArgb(239,246,255)
        $b.FlatAppearance.MouseDownBackColor = [System.Drawing.Color]::FromArgb(219,234,254)
    }
    return $b
}
function New-OutputBox([object]$Page, [int]$X, [int]$Y, [int]$W, [int]$H) {
    # 输出区用 Fill 的 RichTextBox + 可缩放容器，必须显式开 ScrollBars，否则内容超出后无法往下翻。
    $outHost = New-Object System.Windows.Forms.Panel
    $outHost.Location = New-Object System.Drawing.Point($X, $Y)
    $outHost.Size = New-Object System.Drawing.Size($W, $H)
    $outHost.Anchor = 'Top,Left,Right,Bottom'
    $outHost.BackColor = $UI_CARD
    $outHost.BorderStyle = 'FixedSingle'
    $Page.Controls.Add($outHost)
    $r = New-Object System.Windows.Forms.RichTextBox
    $r.Dock = 'Fill'
    $r.Multiline = $true
    $r.ReadOnly = $true
    $r.ScrollBars = 'Vertical'
    $r.WordWrap = $false
    $r.Font = $FONT_MONO
    $r.BackColor = $UI_CARD
    $r.ForeColor = $UI_DARK
    $r.BorderStyle = 'None'
    $outHost.Controls.Add($r)
    $outHost.add_Layout({
        param($s, $e)
        $footer = 0
        foreach ($c in $s.Parent.Controls) { if ($c.Dock -eq 'Bottom') { $footer += $c.Height } }
        $avail = $s.Parent.ClientSize.Height - $s.Top - $footer - 10
        if ($avail -lt 120) { $avail = 120 }
        if ($s.Height -ne $avail) { $s.Height = $avail }
    })
    # 右键菜单：诊断输出可复制/全选/清空（原来是只读框，无法方便取走结果）
    $ctx = New-Object System.Windows.Forms.ContextMenuStrip
    $miCopy = $ctx.Items.Add('复制选中')
    $miCopy.Add_Click({ if ($r.SelectionLength -gt 0) { $r.Copy() } })
    $miAll = $ctx.Items.Add('全选')
    $miAll.Add_Click({ $r.SelectAll(); $r.Focus() })
    $miClear = $ctx.Items.Add('清空输出')
    $miClear.Add_Click({ $r.Clear() })
    $r.ContextMenuStrip = $ctx
    return $r
}
function New-Card([int]$X, [int]$Y, [int]$W, [int]$H) {
    $c = New-Object System.Windows.Forms.Panel
    $c.Location = New-Object System.Drawing.Point($X, $Y)
    $c.Size = New-Object System.Drawing.Size($W, $H)
    $c.BackColor = $UI_CARD
    $c.Tag = 'card'
    # 自绘圆角浅灰描边：现代卡片观感，避免 FixedSingle 的深色硬边
    $c.add_Paint({
        param($s, $e)
        try {
            $g = $e.Graphics
            $g.SmoothingMode = [System.Drawing.Drawing2D.SmoothingMode]::AntiAlias
            $rad = [int](14 * $script:UI_SCALE)
            $rect = New-Object System.Drawing.Rectangle(0, 0, ($s.Width - 1), ($s.Height - 1))
            $d = [Math]::Min([Math]::Max(2, $rad * 2), [Math]::Min($rect.Width, $rect.Height))
            $path = New-Object System.Drawing.Drawing2D.GraphicsPath
            $path.AddArc($rect.X, $rect.Y, $d, $d, 180, 90)
            $path.AddArc($rect.Right - $d, $rect.Y, $d, $d, 270, 90)
            $path.AddArc($rect.Right - $d, $rect.Bottom - $d, $d, $d, 0, 90)
            $path.AddArc($rect.X, $rect.Bottom - $d, $d, $d, 90, 90)
            $path.CloseFigure()
            $pen = New-Object System.Drawing.Pen($UI_BORDER, 1)
            try { $g.DrawPath($pen, $path) } finally { $pen.Dispose(); $path.Dispose() }
        } catch { }
    })
    return $c
}
function New-Label([string]$Text, [int]$X, [int]$Y, [int]$W = 700) {
    $l = New-Object System.Windows.Forms.Label
    $l.Text = $Text
    $l.Location = New-Object System.Drawing.Point($X, $Y)
    $l.Size = New-Object System.Drawing.Size($W, 22)
    $l.ForeColor = $UI_SUB
    $l.Font = $FONT_UI
    return $l
}
function New-SectionTitle([string]$Text, [int]$X, [int]$Y) {
    $l = New-Object System.Windows.Forms.Label
    $l.Text = $Text
    $l.Location = New-Object System.Drawing.Point($X, $Y)
    $l.Size = New-Object System.Drawing.Size(600, 24)
    $l.ForeColor = $UI_DARK
    $l.Font = $FONT_SEC
    return $l
}

# ===== 每页底部品牌图（幻鹰重构 + 锋刃奇点） =====
$script:brandImgs = @()
try {
    $brandDefs = @(
        [pscustomobject]@{ Name = '幻鹰重构.jpg'; Url = 'https://phantalcon.pages.dev/' },
        [pscustomobject]@{ Name = '锋刃奇点.jpg'; Url = '' }
    )
    foreach ($bd in $brandDefs) {
        $bp = Join-Path $PSScriptRoot ('assets\' + $bd.Name)
        if (Test-Path -LiteralPath $bp) {
            $fs = [System.IO.File]::OpenRead($bp)
            try {
                $tmp = [System.Drawing.Image]::FromStream($fs)
                try {
                    $script:brandImgs += [pscustomobject]@{
                        Name = $bd.Name
                        Url  = $bd.Url
                        Image = (New-Object System.Drawing.Bitmap($tmp))
                    }
                }
                finally { $tmp.Dispose() }
            } finally { $fs.Dispose() }
        }
    }
} catch { $script:brandImgs = @() }

function New-BrandFooter {
    param([object]$Page)
    if ($script:brandImgs.Count -eq 0) { return $null }
    $bar = New-Object System.Windows.Forms.Panel
    $bar.Dock = 'Bottom'
    $bar.Height = 54
    $bar.BackColor = $UI_BG
    foreach ($entry in $script:brandImgs) {
        $img = $entry.Image
        if ($img.Height -le 0) { continue }
        $sfFooter = $script:UI_SCALE
        $h = [int](44 * $sfFooter)
        $w = [int][Math]::Round($img.Width * $h / $img.Height)
        $wMax = [int](250 * $sfFooter)
        if ($w -gt $wMax) { $w = $wMax }
        $pb = New-Object System.Windows.Forms.PictureBox
        $pb.Image = $img
        $pb.SizeMode = 'Zoom'
        $pb.Size = New-Object System.Drawing.Size($w, $h)
        $pb.Location = New-Object System.Drawing.Point(0, [int](5 * $script:UI_SCALE))
        $pb.BackColor = [System.Drawing.Color]::Transparent
        if ($entry.Url) {
            # 与全站口径一致：点「幻鹰重构」跳 PHANTALCON 主站；「锋刃奇点」保持纯图
            $pb.Cursor = 'Hand'
            $brandTip = New-Object System.Windows.Forms.ToolTip
            $brandTip.SetToolTip($pb, '点击访问 PHANTALCON 幻鹰重构主站')
            $clickUrl = [string]$entry.Url
            $pb.Add_Click(({ param($s, $e)
                if ($clickUrl) { try { Start-Process -FilePath $clickUrl } catch { } }
            }).GetNewClosure())
        }
        $bar.Controls.Add($pb)
    }
    $bar.add_Layout({
        param($s, $e)
        $gap = [int](18 * $script:UI_SCALE)
        $total = 0
        foreach ($c in $s.Controls) { $total += $c.Width }
        if ($s.Controls.Count -gt 1) { $total += $gap * ($s.Controls.Count - 1) }
        $x = [int][Math]::Max(8, ($s.ClientSize.Width - $total) / 2)
        foreach ($c in $s.Controls) { $c.Left = $x; $x += $c.Width + $gap }
    })
    $Page.Controls.Add($bar)
    $bar.BringToFront()
    return $bar
}


# ===== Tab 1: 内网连接 =====
$tabTunnel = New-Tab '内网连接'
$tabTunnel.Controls.Add((New-SectionTitle '授权隧道' 20 16))
$tabTunnel.Controls.Add((New-Label '只连接你拥有或已获明确授权的内网（WireGuard）。导入默认未授权。' 20 42 900))

$cardTunnel = New-Card 20 72 920 180
$tabTunnel.Controls.Add($cardTunnel)
$script:lstTunnels = New-Object System.Windows.Forms.ListBox
$script:lstTunnels.Location = New-Object System.Drawing.Point(16, 16)
$script:lstTunnels.Size = New-Object System.Drawing.Size(420, 148)
$script:lstTunnels.Font = $FONT_UI
$script:lstTunnels.BorderStyle = 'FixedSingle'
$cardTunnel.Controls.Add($script:lstTunnels)
$btnImport = New-Button '导入配置' 456 20 120
$btnAuthorize = New-Button '标记授权' 586 20 120
$btnConnect = New-Button '连接' 716 20 90 34 $true
$btnDisconnect = New-Button '断开' 816 20 90
$btnStatus = New-Button '查看状态' 456 66 120
$btnRefreshT = New-Button '刷新列表' 586 66 120
foreach ($b in @($btnImport,$btnAuthorize,$btnConnect,$btnDisconnect,$btnStatus,$btnRefreshT)) { $cardTunnel.Controls.Add($b) }
$script:outTunnel = New-OutputBox $tabTunnel 20 268 920 340
New-BrandFooter $tabTunnel | Out-Null

$btnRefreshT.Add_Click({ Refresh-TunnelList })
$btnImport.Add_Click({
    $dlg = New-Object System.Windows.Forms.OpenFileDialog
    $dlg.Filter = 'WireGuard 配置 (*.conf)|*.conf|所有文件 (*.*)|*.*'
    if ($dlg.ShowDialog() -eq 'OK') {
        try { Append-Text $script:outTunnel (EA-ImportTunnel -SourcePath $dlg.FileName); Refresh-TunnelList }
        catch { Show-Error $script:outTunnel $_ }
    }
})
$btnAuthorize.Add_Click({
    $name = Get-SelectedTunnelName
    if (-not $name) { Append-Text $script:outTunnel '请先选择隧道。' $UI_WARN; return }
    $r = [System.Windows.Forms.MessageBox]::Show(
        "确认你拥有或已获明确授权连接内网[$name]？此操作会写入审计日志。", '授权确认', 'YesNo', 'Question')
    if ($r -eq 'Yes') {
        try { Append-Text $script:outTunnel (EA-SetAuthorized -Name $name -Authorized $true); Refresh-TunnelList }
        catch { Show-Error $script:outTunnel $_ }
    }
})
$btnConnect.Add_Click({
    $name = Get-SelectedTunnelName
    if (-not $name) { Append-Text $script:outTunnel '请先选择隧道。' $UI_WARN; return }
    try { Append-Text $script:outTunnel (EA-StartTunnel -Name $name) }
    catch { Show-Error $script:outTunnel $_ }
})
$btnDisconnect.Add_Click({
    $name = Get-SelectedTunnelName
    if (-not $name) { Append-Text $script:outTunnel '请先选择隧道。' $UI_WARN; return }
    try { Append-Text $script:outTunnel (EA-StopTunnel -Name $name) }
    catch { Show-Error $script:outTunnel $_ }
})
$btnStatus.Add_Click({
    try { Append-Text $script:outTunnel (EA-TunnelStatus) }
    catch { Show-Error $script:outTunnel $_ }
})

# ===== Tab 2: 链路优化 =====
$tabLink = New-Tab '链路优化'
$tabLink.Controls.Add((New-SectionTitle '全站链路诊断（鹰角优先）' 20 16))
$tabLink.Controls.Add((New-Label '只读探测（ICMP/TCP/DNS/MTU），不碰对方服务器。公开站点不需授权。' 20 42 900))

$cardLink = New-Card 20 72 920 196
$tabLink.Controls.Add($cardLink)
$script:cmbTargets = New-Object System.Windows.Forms.ComboBox
$script:cmbTargets.Location = New-Object System.Drawing.Point(16, 18)
$script:cmbTargets.Size = New-Object System.Drawing.Size(360, 32)
$script:cmbTargets.DropDownStyle = 'DropDownList'
$script:cmbTargets.Font = $FONT_UI
$cardLink.Controls.Add($script:cmbTargets)
$btnPing = New-Button '测延迟' 390 16 100 34 $true
$btnPort = New-Button '测端口' 500 16 100
$btnDns = New-Button '优选DNS' 610 16 100
$btnMtu = New-Button '探测MTU' 720 16 100
$btnAdvice = New-Button 'TCP建议' 830 16 78
$btnAll = New-Button '全站诊断（鹰角优先）' 390 60 150 34 $true
$btnApply = New-Button '应用TCP调优' 550 60 130
$btnLog = New-Button '诊断记录' 690 60 110
$btnRestore = New-Button '恢复TCP默认' 810 60 100
$btnAccel = New-Button '开启加速' 390 104 140 34 $true
$btnWall = New-Button '网络限制检测' 540 104 140
$btnTrace = New-Button '路由追踪' 20 148 110
$btnStats = New-Button 'Ping质量' 140 148 110
$btnDnsBm = New-Button 'DNS基准' 260 148 110
$btnConns = New-Button '本机连接' 380 148 110
$btnExport = New-Button '导出报告' 500 148 110 34 $true
$hintMore = New-Label '全部只读 · 不修改系统、不代理流量' 620 156 290
$hintAccel = New-Label '加速仅限授权范围内' 690 110 210
foreach ($b in @($btnPing,$btnPort,$btnDns,$btnMtu,$btnAdvice,$btnAll,$btnApply,$btnLog,$btnRestore,$btnAccel,$btnWall,$btnTrace,$btnStats,$btnDnsBm,$btnConns,$btnExport)) { $cardLink.Controls.Add($b) }
$cardLink.Controls.Add($hintAccel)
$cardLink.Controls.Add($hintMore)
$script:outLink = New-OutputBox $tabLink 20 282 920 334
New-BrandFooter $tabLink | Out-Null

function Get-SelectedTarget {
    if ($script:cmbTargets.SelectedItem) { return [string]$script:cmbTargets.SelectedItem }
    return $null
}
$btnPing.Add_Click({
    $t = Get-SelectedTarget
    if (-not $t) { Append-Text $script:outLink '请先在 network.json 配置目标。' $UI_WARN; return }
    try { Append-Text $script:outLink (EA-TestLatency -Target $t) }
    catch { Show-Error $script:outLink $_ }
})
$btnPort.Add_Click({
    $t = Get-SelectedTarget
    if (-not $t) { Append-Text $script:outLink '请先选择目标。' $UI_WARN; return }
    $obj = @((EA-GetNetworkCfg).targets) | Where-Object { $_.host -eq $t } | Select-Object -First 1
    try { Append-Text $script:outLink (EA-TestPort -Target $t -Port ([int]$obj.port)) }
    catch { Show-Error $script:outLink $_ }
})
$btnAll.Add_Click({
    Append-Text $script:outLink '正在全站诊断（鹰角优先），请稍候...' $UI_WARN
    try { Append-Text $script:outLink (EA-DiagnoseAll -Count 3) }
    catch { Show-Error $script:outLink $_ }
})
$btnLog.Add_Click({
    $log = Join-Path $script:Root 'logs\diagnostics.log'
    if (-not (Test-Path -LiteralPath $log)) {
        Append-Text $script:outLink '暂无诊断记录。先跑一次诊断或全站诊断。' $UI_WARN
        return
    }
    try { Start-Process -FilePath 'notepad.exe' -ArgumentList ('"' + $log + '"') }
    catch { Append-Text $script:outLink ("[错误] 打开记录失败: " + $_.Exception.Message) $UI_RED }
})
$btnDns.Add_Click({ try { Append-Text $script:outLink (EA-PreferredDns) } catch { Show-Error $script:outLink $_ } })
$btnMtu.Add_Click({ try { Append-Text $script:outLink (EA-TestMtu) } catch { Show-Error $script:outLink $_ } })
$btnAdvice.Add_Click({ try { Append-Text $script:outLink (EA-TcpAdvice) } catch { Show-Error $script:outLink $_ } })
$btnApply.Add_Click({
    $r = [System.Windows.Forms.MessageBox]::Show('将修改本机 TCP 全局参数，需要管理员权限并写入审计。继续？', '应用确认', 'YesNo', 'Warning')
    if ($r -eq 'Yes') {
        try { Append-Text $script:outLink (EA-ApplyTcp) }
        catch { Show-Error $script:outLink $_ }
    }
})

$script:accOn = $false
function Update-AccelHint {
    $fallback = '加速=DNS预热+本机调优+授权隧道；检测=只读探测，不绕过限制'
    try {
        $st = EA-GetAccelStatus
        if ($script:accOn -and $st -and $st.enabled) {
            $hintAccel.Text = ("已加速 · 预热 {0} 域名 · {1} ms · {2}" -f $st.dnsWarmed, $st.afterMs, $st.time)
        } elseif ($st -and -not $st.enabled) {
            $hintAccel.Text = ("上次加速已关闭（{0}）" -f $st.time)
        } else {
            $hintAccel.Text = $fallback
        }
    } catch { $hintAccel.Text = $fallback }
    try {
        $st2 = EA-GetAccelStatus
        if ($script:accOn -and $st2 -and $st2.enabled -and $st2.afterMs -ge 0) {
            $statusAccel.Text = ("加速运行中 · 预热 {0} 域名 · {1} ms" -f $st2.dnsWarmed, $st2.afterMs)
        } elseif ($script:accOn -and $st2 -and $st2.enabled) {
            $statusAccel.Text = ("加速运行中 · 预热 {0} 域名" -f $st2.dnsWarmed)
        } else {
            $statusAccel.Text = ''
        }
    } catch { }
}
function Invoke-AccelToggle {
    if ($script:accOn) {
        try { Append-Text $script:outLink (EA-StopAcceleration) $UI_WARN }
        catch { Show-Error $script:outLink $_; return }
        $script:accOn = $false
    } else {
        Append-Text $script:outLink '正在开启加速（本机调优 + 已授权隧道）...' $UI_WARN
        try { Append-Text $script:outLink (EA-StartAcceleration) $UI_GREEN }
        catch { Show-Error $script:outLink $_; return }
        $script:accOn = $true
    }
    $btnAccel.Text = $(if ($script:accOn) { '关闭加速' } else { '开启加速' })
    $btnQuickAccel.Text = $(if ($script:accOn) { '关闭加速' } else { '一键开启加速' })
    try { $trayAccel.Text = $(if ($script:accOn) { '关闭加速' } else { '一键开启加速' }) } catch { }
    Update-AccelHint
}
$btnRestore.Add_Click({
    $r = [System.Windows.Forms.MessageBox]::Show('将把本机 TCP 全局参数恢复为系统默认（autotuning=normal, ECN=enabled），需要管理员权限。继续？', '恢复确认', 'YesNo', 'Warning')
    if ($r -eq 'Yes') {
        try { Append-Text $script:outLink (EA-RestoreTcp) }
        catch { Show-Error $script:outLink $_ }
    }
})
$btnAccel.Add_Click({ Invoke-AccelToggle })
$btnQuickAccel.Add_Click({ Invoke-AccelToggle })


$btnWall.Add_Click({
    Append-Text $script:outLink '正在只读检测网络限制（DNS/TCP 443/网关/代理），请稍候...' $UI_WARN
    try { Append-Text $script:outLink (EA-DetectNetworkWall) }
    catch { Show-Error $script:outLink $_ }
})

$btnTrace.Add_Click({
    $t = Get-SelectedTarget
    if (-not $t) { Append-Text $script:outLink '请先选择目标。' $UI_WARN; return }
    Append-Text $script:outLink ("正在路由追踪 $t，请稍候...") $UI_WARN
    try { Append-Text $script:outLink (EA-TraceRoute -Target $t) }
    catch { Show-Error $script:outLink $_ }
})
$btnStats.Add_Click({
    $t = Get-SelectedTarget
    if (-not $t) { Append-Text $script:outLink '请先选择目标。' $UI_WARN; return }
    Append-Text $script:outLink ("正在做 20 次连续 Ping 统计（约 4 秒）...") $UI_WARN
    try { Append-Text $script:outLink (EA-PingStats -Target $t -Count 20 -IntervalMs 200) }
    catch { Show-Error $script:outLink $_ }
})
$btnDnsBm.Add_Click({
    Append-Text $script:outLink '正在测全部 DNS 候选（只读，不修改系统 DNS）...' $UI_WARN
    try { Append-Text $script:outLink (EA-DnsBenchmark) }
    catch { Show-Error $script:outLink $_ }
})
$btnConns.Add_Click({
    try { Append-Text $script:outLink (EA-ShowConnections) }
    catch { Show-Error $script:outLink $_ }
})
$btnExport.Add_Click({
    $dlg = New-Object System.Windows.Forms.SaveFileDialog
    $dlg.Filter = 'HTML 报告 (*.html)|*.html|文本报告 (*.txt)|*.txt'
    $dlg.FileName = ('e-acc-report-' + (Get-Date -Format 'yyyyMMdd-HHmmss'))
    if ($dlg.ShowDialog() -eq 'OK') {
        $dir = Split-Path -Parent $dlg.FileName
        $fmt = if ($dlg.FileName -match '\.txt$') { 'txt' } else { 'html' }
        try {
            $r = EA-ExportReport -OutDir $dir -Format $fmt
            # ExportReport 用时间戳命名；把它重命名为用户在对话框里指定的文件名
            $gen = ([regex]::Match($r, '报告已导出：(.+)$')).Groups[1].Value
            if ($gen -and (Test-Path -LiteralPath $gen) -and $gen -ne $dlg.FileName) {
                Move-Item -LiteralPath $gen -Destination $dlg.FileName -Force
            }
            Append-Text $script:outLink ('报告已导出：' + $dlg.FileName) $UI_GREEN
        } catch { Show-Error $script:outLink $_ }
    }
})


# ===== Tab 3: 网站加速 =====
$tabSite = New-Tab '网站加速'
$tabSite.Controls.Add((New-SectionTitle '网站性能加速配置' 20 16))
$tabSite.Controls.Add((New-Label '扫描本机已装软件的官方域名做只读诊断 + 生成优化配置。不代理、不绕墙。' 20 42 900))

$cardSite = New-Card 20 72 920 90
$tabSite.Controls.Add($cardSite)
$script:cmbSites = New-Object System.Windows.Forms.ComboBox
$script:cmbSites.Location = New-Object System.Drawing.Point(16, 28)
$script:cmbSites.Size = New-Object System.Drawing.Size(360, 32)
$script:cmbSites.DropDownStyle = 'DropDownList'
$script:cmbSites.Font = $FONT_UI
$cardSite.Controls.Add($script:cmbSites)
$btnScan = New-Button '扫描已装软件' 390 26 140 34 $true
$btnAddTargets = New-Button '加入诊断清单' 540 26 140
$btnGen = New-Button '生成加速配置' 690 26 120
$btnSave = New-Button '保存到文件' 820 26 90
foreach ($b in @($btnScan,$btnAddTargets,$btnGen,$btnSave)) { $cardSite.Controls.Add($b) }
$script:outSite = New-OutputBox $tabSite 20 176 920 430
New-BrandFooter $tabSite | Out-Null
$btnGen.Add_Click({
    $s = $script:cmbSites.SelectedItem
    if (-not $s) { Append-Text $script:outSite '请先选择站点。' $UI_WARN; return }
    try {
        $script:lastSiteReport = EA-SiteReport -SiteName ([string]$s)
        Append-Text $script:outSite $script:lastSiteReport
    } catch { Show-Error $script:outSite $_ }
})
$script:scanBusy = $false
$btnScan.Add_Click({
    if ($script:scanBusy) { return }
    $script:scanBusy = $true
    $btnScan.Enabled = $false
    $btnScan.Text = '扫描中…'
    Append-Text $script:outSite '正在后台扫描已安装软件并并发诊断联网端点（只读，界面不卡）...' $UI_WARN
    try {
        # 后台 runspace 跑扫描：注册表枚举 + 并发探测都不占 UI 线程
        $sbScan = {
            param($ModDir)
            try {
                . (Join-Path $ModDir 'e-acc-core.ps1')
                . (Join-Path $ModDir 'e-acc-appscan.ps1')
                return (EA-DiagnoseInstalledApps)
            } catch { return ('[错误] ' + $_.Exception.Message) }
        }
        $rsScan = [runspacefactory]::CreateRunspace()
        $rsScan.Open()
        $psScan = [powershell]::Create()
        $psScan.Runspace = $rsScan
        [void]$psScan.AddScript($sbScan).AddArgument((Join-Path $PSScriptRoot 'modules'))
        $script:_scanPs = $psScan
        $script:_scanRs = $rsScan
        $script:_scanHandle = $psScan.BeginInvoke()
        $tmScan = New-Object System.Windows.Forms.Timer
        $tmScan.Interval = 200
        $script:_scanTimer = $tmScan
        $tmScan.add_Tick({
            if ($script:_scanHandle -and -not $script:_scanHandle.IsCompleted) { return }
            $script:_scanTimer.Stop()
            try {
                $res = @($script:_scanPs.EndInvoke($script:_scanHandle))
                $txt = (($res | ForEach-Object { [string]$_ }) -join "`n").Trim()
                if (-not $txt) { $txt = '扫描未返回结果，请稍后重试。' }
                $script:lastSiteReport = $txt
                Append-Text $script:outSite $txt
                if ($txt -notmatch '^\[错误\]') { Append-Text $script:outSite '扫描完成（已同步写入 logs\appscan-latest.txt，诊断包会一并收录）。' $UI_GREEN }
            } catch { Show-Error $script:outSite $_ }
            finally {
                try { $script:_scanPs.Dispose() } catch { }
                try { $script:_scanRs.Dispose() } catch { }
                try { $script:_scanTimer.Dispose() } catch { }
                $script:scanBusy = $false
                $btnScan.Enabled = $true
                $btnScan.Text = '扫描已装软件'
            }
        })
        $tmScan.Start()
    } catch {
        $script:scanBusy = $false
        $btnScan.Enabled = $true
        $btnScan.Text = '扫描已装软件'
        Show-Error $script:outSite $_
    }
})
$btnAddTargets.Add_Click({
    try {
        $domains = @(EA-InstalledDomains)
        if ($domains.Count -eq 0) { Append-Text $script:outSite '未识别到可加入的域名。' $UI_WARN; return }
        $r = [System.Windows.Forms.MessageBox]::Show(('将 {0} 个域名加入 config/network.json 的只读诊断清单（public=true）？不影响隧道/代理设置。' -f $domains.Count), '加入诊断清单', 'YesNo', 'Question')
        if ($r -ne 'Yes') { return }
        $r2 = EA-AddDomainsToTargets -Domains $domains
        Append-Text $script:outSite $r2 $UI_GREEN
        # 刷新链路页下拉框
        Refresh-LinkTargets
        Refresh-NetTargets
    } catch { Show-Error $script:outSite $_ }
})
$btnSave.Add_Click({
    if (-not $script:lastSiteReport) { Append-Text $script:outSite '请先点[生成加速配置]。' $UI_WARN; return }
    $dlg = New-Object System.Windows.Forms.SaveFileDialog
    $dlg.Filter = '文本文件 (*.txt)|*.txt|所有文件 (*.*)|*.*'
    $dlg.FileName = 'e-acc-accel.txt'
    if ($dlg.ShowDialog() -eq 'OK') {
        try {
            Set-Content -LiteralPath $dlg.FileName -Value $script:lastSiteReport -Encoding UTF8
            Append-Text $script:outSite ("已保存到: " + $dlg.FileName) $UI_GREEN
        } catch { Show-Error $script:outSite $_ }
    }
})

# ===== Tab 4: 高级诊断（对标 WinMTR / PingPlotter / GRC / NetSetMan） =====
$tabPro = New-Tab '高级诊断'
$tabPro.Controls.Add((New-SectionTitle '深度诊断工具集' 20 16))
$tabPro.Controls.Add((New-Label '逐跳丢包 / 延迟趋势 / 一键体检 / 分组诊断 / 阈值告警，全部只读，不碰对方服务器。' 20 42 900))

$cardPro = New-Card 20 72 920 194
$tabPro.Controls.Add($cardPro)
$script:cmbProTargets = New-Object System.Windows.Forms.ComboBox
$script:cmbProTargets.Location = New-Object System.Drawing.Point(16, 18)
$script:cmbProTargets.Size = New-Object System.Drawing.Size(300, 32)
$script:cmbProTargets.DropDownStyle = 'DropDownList'
$script:cmbProTargets.Font = $FONT_UI
$cardPro.Controls.Add($script:cmbProTargets)
$btnHops = New-Button '逐跳丢包' 330 16 110 34 $true
$btnDeep = New-Button '深度探测' 448 16 110
$btnTrend = New-Button '延迟趋势' 566 16 110
$btnLoss = New-Button '丢包分布' 684 16 110
$btnCheckup = New-Button '一键体检' 802 16 100 34 $true
$btnGroupDiag = New-Button '分组诊断' 330 60 110
$btnAlertSet = New-Button '告警阈值' 448 60 110
$btnAlertTest = New-Button '阈值测试' 566 60 110
$btnAddTgt = New-Button '添加目标' 684 60 110
$btnDelTgt = New-Button '删除目标' 802 60 100
$btnScore = New-Button '链路评分' 330 104 110
$btnRecommend = New-Button '智能选点' 448 104 110 34 $true
$btnCheckCli = New-Button '命令行用法' 566 104 110
$btnBundle = New-Button '诊断包' 330 148 110
$btnMonitor = New-Button '持续监测' 448 148 110 34 $true
$hintPro = New-Label '本地只读评分，不转发流量' 566 156 240
foreach ($b in @($btnHops,$btnDeep,$btnTrend,$btnLoss,$btnCheckup,$btnGroupDiag,$btnAlertSet,$btnAlertTest,$btnAddTgt,$btnDelTgt,$btnScore,$btnRecommend,$btnCheckCli,$btnBundle,$btnMonitor)) { $cardPro.Controls.Add($b) }
$cardPro.Controls.Add($hintPro)
$script:outPro = New-OutputBox $tabPro 20 280 920 336
New-BrandFooter $tabPro | Out-Null

function Get-SelectedProTarget {
    if ($script:cmbProTargets.SelectedItem) { return [string]$script:cmbProTargets.SelectedItem }
    return $null
}
function Refresh-ProTargets {
    $script:cmbProTargets.Items.Clear()
    foreach ($tg in @(EA-DiagTargets)) { $script:cmbProTargets.Items.Add($tg.host) | Out-Null }
    if ($script:cmbProTargets.Items.Count -gt 0) { $script:cmbProTargets.SelectedIndex = 0 }
}
$btnHops.Add_Click({
    $t = Get-SelectedProTarget
    if (-not $t) { Append-Text $script:outPro '请先选择目标。' $UI_WARN; return }
    Append-Text $script:outPro ("正在逐跳探测 $t（每跳多次，稍候）...") $UI_WARN
    try { Append-Text $script:outPro (EA-TraceHops -Target $t) }
    catch { Show-Error $script:outPro $_ }
})
$btnDeep.Add_Click({
    $t = Get-SelectedProTarget
    if (-not $t) { Append-Text $script:outPro '请先选择目标。' $UI_WARN; return }
    Append-Text $script:outPro ("正在深度探测 $t（约 10 秒）...") $UI_WARN
    try { Append-Text $script:outPro (EA-DeepProbe -Target $t) }
    catch { Show-Error $script:outPro $_ }
})
$btnTrend.Add_Click({
    $t = Get-SelectedProTarget
    if (-not $t) { Append-Text $script:outPro '请先选择目标。' $UI_WARN; return }
    Append-Text $script:outPro ("正在采样延迟趋势 $t（约 6 秒）...") $UI_WARN
    try { Append-Text $script:outPro (EA-LatencyTrend -Target $t) }
    catch { Show-Error $script:outPro $_ }
})
$btnLoss.Add_Click({
    $t = Get-SelectedProTarget
    if (-not $t) { Append-Text $script:outPro '请先选择目标。' $UI_WARN; return }
    Append-Text $script:outPro ("正在采样丢包分布 $t（约 5 秒）...") $UI_WARN
    try { Append-Text $script:outPro (EA-LossTimeline -Target $t) }
    catch { Show-Error $script:outPro $_ }
})
$btnCheckup.Add_Click({
    Append-Text $script:outPro '正在一键体检（只读，约 8 秒）...' $UI_WARN
    try { Append-Text $script:outPro (EA-NetworkCheckup) $UI_GREEN }
    catch { Show-Error $script:outPro $_ }
})
$btnGroupDiag.Add_Click({
    $cfg = EA-GetNetworkCfgSafe
    $groups = @($cfg.targets | ForEach-Object { [string]$_.group } | Where-Object { $_ } | Sort-Object -Unique)
    if ($groups.Count -eq 0) { Append-Text $script:outPro '未找到分组。' $UI_WARN; return }
    $g = $groups[0]
    if ($groups.Count -gt 1) {
        $joined = $groups -join ', '
        $pick = [System.Windows.Forms.Interaction]::InputBox('输入分组名（可选）：' + $joined, '分组诊断', $g)
        if ($pick) { $g = $pick }
    }
    Append-Text $script:outPro ("正在批量诊断分组 [$g]...") $UI_WARN
    try { Append-Text $script:outPro (EA-DiagGroup -Group $g) }
    catch { Show-Error $script:outPro $_ }
})
$btnAlertSet.Add_Click({
    $s = EA-GetAlertSettings
    $ans = [System.Windows.Forms.Interaction]::InputBox("输入 延迟阈值ms,丢包阈值%（当前 $($s.alertLatencyMs),$($s.alertLossPct)）", '告警阈值', "$($s.alertLatencyMs),$($s.alertLossPct)")
    if (-not $ans) { return }
    $parts = $ans.Split(',')
    if ($parts.Count -ne 2) { Append-Text $script:outPro '格式应为：延迟ms,丢包%' $UI_WARN; return }
    try {
        $r = EA-SetAlertSettings -AlertLatencyMs ([int]$parts[0]) -AlertLossPct ([double]$parts[1])
        Append-Text $script:outPro $r $UI_GREEN
    } catch { Show-Error $script:outPro $_ }
})
$btnAlertTest.Add_Click({
    $t = Get-SelectedProTarget
    if (-not $t) { Append-Text $script:outPro '请先选择目标。' $UI_WARN; return }
    $p = EA-ProbePing -HostName $t -TimeoutMs 1200
    $lat = if ($p.Ok) { [double]$p.Ms } else { -1 }
    $loss = if ($p.Ok) { 0 } else { 100 }
    try { Append-Text $script:outPro (EA-CheckAlerts -Target $t -LatencyMs $lat -LossPct $loss) }
    catch { Show-Error $script:outPro $_ }
})
$btnAddTgt.Add_Click({
    $ans = [System.Windows.Forms.Interaction]::InputBox('输入 名称,域名,端口,分组（如：我的服务,example.com,443,自定义）', '添加只读诊断目标', '')
    if (-not $ans) { return }
    $parts = $ans.Split(',')
    if ($parts.Count -lt 2) { Append-Text $script:outPro '格式应为：名称,域名,端口,分组' $UI_WARN; return }
    $port = 443; $grp = '自定义'
    if ($parts.Count -ge 3) { $port = [int]$parts[2] }
    if ($parts.Count -ge 4) { $grp = $parts[3].Trim() }
    try {
        $r = EA-AddCustomTarget -Name $parts[0].Trim() -HostName $parts[1].Trim() -Port $port -Group $grp
        Append-Text $script:outPro $r $UI_GREEN
        Refresh-ProTargets
        Refresh-LinkTargets
        Refresh-NetTargets
    } catch { Show-Error $script:outPro $_ }
})
$btnDelTgt.Add_Click({
    $ans = [System.Windows.Forms.Interaction]::InputBox('输入要删除的自定义目标域名（内置目标不可删）', '删除目标', '')
    if (-not $ans) { return }
    try {
        $r = EA-RemoveCustomTarget -HostName $ans.Trim()
        Append-Text $script:outPro $r $UI_GREEN
        Refresh-ProTargets
        Refresh-LinkTargets
        Refresh-NetTargets
    } catch { Show-Error $script:outPro $_ }
})
$btnScore.Add_Click({
    $t = Get-SelectedProTarget
    if (-not $t) { Append-Text $script:outPro '请先选择目标。' $UI_WARN; return }
    Append-Text $script:outPro ("正在对 $t 做多维评分（约 2 秒，只读）...") $UI_WARN
    try { Append-Text $script:outPro (EA-FormatLinkScore (EA-LinkScore -Target $t -Count 10)) }
    catch { Show-Error $script:outPro $_ }
})
$btnRecommend.Add_Click({
    Append-Text $script:outPro '正在对诊断目标做只读采样并排序（约数秒，不转发流量）...' $UI_WARN
    try { Append-Text $script:outPro (EA-RecommendTargets -Count 6 -Samples 6) }
    catch { Show-Error $script:outPro $_ }
})
$btnBundle.Add_Click({
    Append-Text $script:outPro '正在生成脱敏诊断包（不含隧道密钥，不上传）...' $UI_WARN
    try { Append-Text $script:outPro (EA-BuildDiagBundle) $UI_GREEN }
    catch { Show-Error $script:outPro $_ }
})
$btnMonitor.Add_Click({
    $t = Get-SelectedProTarget
    if (-not $t) { Append-Text $script:outPro '请先选择目标。' $UI_WARN; return }
    Append-Text $script:outPro ("正在对 $t 连续监测 10 次（间隔 2 秒，只读留证）...") $UI_WARN
    try { Append-Text $script:outPro (EA-MonitorRound -Target $t -Count 10 -IntervalMs 2000) }
    catch { Show-Error $script:outPro $_ }
})
function Refresh-LinkTargets {
    $script:cmbTargets.Items.Clear()
    foreach ($tg in @(EA-DiagTargets)) { $script:cmbTargets.Items.Add($tg.host) | Out-Null }
    if ($script:cmbTargets.Items.Count -gt 0) { $script:cmbTargets.SelectedIndex = 0 }
}
$btnCheckCli.Add_Click({
    $exe = Join-Path $script:Root 'e-acc.ps1'
    $txt = @(
        '命令行无人值守模式（供定时任务调用，不弹窗、不进托盘）：',
        '',
        '  powershell -ExecutionPolicy Bypass -File "' + $exe + '" -Command checkup',
        '  powershell -ExecutionPolicy Bypass -File "' + $exe + '" -Command diag -Count 3',
        '  powershell -ExecutionPolicy Bypass -File "' + $exe + '" -Command group -Group 鹰角网络',
        '  powershell -ExecutionPolicy Bypass -File "' + $exe + '" -Command hops -Target ak.hypergryph.com',
        '  powershell -ExecutionPolicy Bypass -File "' + $exe + '" -Command deep -Target www.hypergryph.com',
        '  powershell -ExecutionPolicy Bypass -File "' + $exe + '" -Command trend -Target ak.hypergryph.com',
        '  powershell -ExecutionPolicy Bypass -File "' + $exe + '" -Command score -Target ak.hypergryph.com',
        '  powershell -ExecutionPolicy Bypass -File "' + $exe + '" -Command recommend -Count 6',
        '  powershell -ExecutionPolicy Bypass -File "' + $exe + '" -Command monitor -Target ak.hypergryph.com -Count 10',
        '  powershell -ExecutionPolicy Bypass -File "' + $exe + '" -Command bundle',
        '  powershell -ExecutionPolicy Bypass -File "' + $exe + '" -Command tls -Target ak.hypergryph.com',
        '  powershell -ExecutionPolicy Bypass -File "' + $exe + '" -Command dnschain -Target ak.hypergryph.com',
        '  powershell -ExecutionPolicy Bypass -File "' + $exe + '" -Command gateway -Target ak.hypergryph.com',
        '  powershell -ExecutionPolicy Bypass -File "' + $exe + '" -Command netinfo',
        '  powershell -ExecutionPolicy Bypass -File "' + $exe + '" -Command wifi',
        '  powershell -ExecutionPolicy Bypass -File "' + $exe + '" -Command throughput -Count 3',
        '  powershell -ExecutionPolicy Bypass -File "' + $exe + '" -Command ipv6',
        '  powershell -ExecutionPolicy Bypass -File "' + $exe + '" -Command appscan',
        '  powershell -ExecutionPolicy Bypass -File "' + $exe + '" -Command report -Format html',
        '',
        '可用命令: checkup / diag / group / hops / deep / trend / loss / score / recommend / monitor / bundle / report',
        '新增: netinfo / wifi / gateway / tls / dnschain / throughput / ipv6 / appscan',
        '输出同时写入 logs\\cli.log 与 logs\\*.log，方便定时任务留痕。'
    ) -join "`n"
    Append-Text $script:outPro $txt
})


# ===== Tab 5: 网络体检（对标 NetSetMan / Wi-Fi Analyzer / SSL Labs / dig / GlassWire / IPv6 测试） =====
$tabNet = New-Tab '网络体检'
$tabNet.Controls.Add((New-SectionTitle '本机网络与 HTTPS 体检' 20 16))
$tabNet.Controls.Add((New-Label '网卡/无线/网关基线/吞吐/IPv6/HTTPS 握手/DNS 解析链，全部只读，不改系统设置。' 20 42 900))

$cardNet = New-Card 20 72 920 104
$tabNet.Controls.Add($cardNet)
$script:cmbNetTargets = New-Object System.Windows.Forms.ComboBox
$script:cmbNetTargets.Location = New-Object System.Drawing.Point(16, 18)
$script:cmbNetTargets.Size = New-Object System.Drawing.Size(300, 32)
$script:cmbNetTargets.DropDownStyle = 'DropDownList'
$script:cmbNetTargets.Font = $FONT_UI
$cardNet.Controls.Add($script:cmbNetTargets)
$btnNetInfo = New-Button '网络概览' 330 16 110 34 $true
$btnWifi = New-Button '无线信息' 448 16 110
$btnGateway = New-Button '网关体检' 566 16 110
$btnThroughput = New-Button '网卡吞吐' 684 16 110
$btnIpv6 = New-Button 'IPv6检测' 802 16 100
$btnTls = New-Button 'TLS握手' 330 60 110
$btnDnsChain = New-Button 'DNS解析链' 448 60 110
$hintNet = New-Label 'TLS/DNS解析链用上方目标；其余为整机检测' 566 64 340
foreach ($b in @($btnNetInfo,$btnWifi,$btnGateway,$btnThroughput,$btnIpv6,$btnTls,$btnDnsChain)) { $cardNet.Controls.Add($b) }
$cardNet.Controls.Add($hintNet)
$script:outNet = New-OutputBox $tabNet 20 190 920 426
New-BrandFooter $tabNet | Out-Null

function Get-SelectedNetTarget {
    if ($script:cmbNetTargets.SelectedItem) { return [string]$script:cmbNetTargets.SelectedItem }
    return $null
}
function Refresh-NetTargets {
    $script:cmbNetTargets.Items.Clear()
    foreach ($tg in @(EA-DiagTargets)) { $script:cmbNetTargets.Items.Add($tg.host) | Out-Null }
    if ($script:cmbNetTargets.Items.Count -gt 0) { $script:cmbNetTargets.SelectedIndex = 0 }
}
$btnNetInfo.Add_Click({ try { Append-Text $script:outNet (EA-NetOverview) } catch { Show-Error $script:outNet $_ } })
$btnWifi.Add_Click({ try { Append-Text $script:outNet (EA-WifiInfo) } catch { Show-Error $script:outNet $_ } })
$btnGateway.Add_Click({
    $t = Get-SelectedNetTarget
    Append-Text $script:outNet '正在测本机到网关与外网目标（只读，约 4 秒）...' $UI_WARN
    try { Append-Text $script:outNet (EA-GatewayCheck -Target $t) } catch { Show-Error $script:outNet $_ }
})
$btnThroughput.Add_Click({
    Append-Text $script:outNet '正在采样网卡实时吞吐（3 秒，只读）...' $UI_WARN
    try { Append-Text $script:outNet (EA-NetThroughput -Seconds 3) } catch { Show-Error $script:outNet $_ }
})
$btnIpv6.Add_Click({
    Append-Text $script:outNet '正在检测 IPv6（只读，约 2 秒）...' $UI_WARN
    try { Append-Text $script:outNet (EA-Ipv6Check) } catch { Show-Error $script:outNet $_ }
})
$btnTls.Add_Click({
    $t = Get-SelectedNetTarget
    if (-not $t) { Append-Text $script:outNet '请先选择目标。' $UI_WARN; return }
    try { Append-Text $script:outNet (EA-TlsProbe -Target $t) } catch { Show-Error $script:outNet $_ }
})
$btnDnsChain.Add_Click({
    $t = Get-SelectedNetTarget
    if (-not $t) { Append-Text $script:outNet '请先选择目标。' $UI_WARN; return }
    Append-Text $script:outNet '正在对照系统 DNS 与公共 DNS（只读）...' $UI_WARN
    try { Append-Text $script:outNet (EA-DnsChain -Target $t) } catch { Show-Error $script:outNet $_ }
})


# 平台警告条：开发者仅验证 Win64，ARM64 / macOS 版显式提示未测试
$platformWarn = EA-PlatformWarning
if ($platformWarn) {
    $warnBar = New-Object System.Windows.Forms.Panel
    $warnBar.Dock = 'Top'
    $warnBar.Height = 30
    $warnBar.BackColor = [System.Drawing.Color]::FromArgb(254, 243, 199)
    $warnLbl = New-Object System.Windows.Forms.Label
    $warnLbl.Dock = 'Fill'
    $warnLbl.Text = '  ' + $platformWarn
    $warnLbl.ForeColor = [System.Drawing.Color]::FromArgb(146, 64, 14)
    $warnLbl.Font = $FONT_UI
    $warnLbl.TextAlign = 'MiddleLeft'
    $warnBar.Controls.Add($warnLbl)
    $form.Controls.Add($warnBar)
}

# 底部状态栏
$status = New-Object System.Windows.Forms.Panel
$status.Dock = 'Bottom'
$status.Height = 30
$status.BackColor = [System.Drawing.Color]::FromArgb(239,242,247)
$form.Controls.Add($status)
$statusLabel = New-Object System.Windows.Forms.Label
$statusLabel.Text = '  e-acc  ·  只连接授权目标  ·  不代理外部流量  ·  操作写入 logs/audit.log'
$statusLabel.Font = $FONT_UI
$statusLabel.ForeColor = $UI_SUB
$statusLabel.Dock = 'Fill'
$statusLabel.TextAlign = 'MiddleLeft'
$status.Controls.Add($statusLabel)
$statusAccel = New-Object System.Windows.Forms.Label
$statusAccel.Text = ''
$statusAccel.Font = $FONT_UI
$statusAccel.ForeColor = $UI_PRIMARY
$statusAccel.Dock = 'Right'
$statusAccel.Width = 260
$statusAccel.TextAlign = 'MiddleRight'
$status.Controls.Add($statusAccel)
$tabs.BringToFront()

# ===== 应用 DPI 缩放：先记录 96-DPI 基准边界，放大窗体，再统一套用缩放后的边界 =====
try {
    $sfUi = $script:UI_SCALE
    $uiBounds = New-Object System.Collections.ArrayList
    Get-UiBoundsList $form $uiBounds
    $form.Size = New-Object System.Drawing.Size([int][Math]::Round(980 * $sfUi), [int][Math]::Round(700 * $sfUi))
    $form.MinimumSize = New-Object System.Drawing.Size([int][Math]::Round(860 * $sfUi), [int][Math]::Round(600 * $sfUi))
    Apply-UiBoundsList $uiBounds
    $tabs.ItemSize = New-Object System.Drawing.Size([int][Math]::Round(104 * $sfUi), [int][Math]::Round(38 * $sfUi))
} catch { }

Refresh-TunnelList
Refresh-LinkTargets
Refresh-ProTargets
Refresh-NetTargets
if ($script:cmbTargets.Items.Count -gt 0) { $script:cmbTargets.SelectedIndex = 0 }
foreach ($s in @(EA-GetSites)) { $script:cmbSites.Items.Add($s.name) | Out-Null }
if ($script:cmbSites.Items.Count -gt 0) { $script:cmbSites.SelectedIndex = 0 }

$btnUpdate.Add_Click({ [void](Show-UpdateDialog) })
$btnSettings.Add_Click({ Show-SettingsDialog })
$form.Add_Shown({
    $form.Activate()
    $tabs.SelectedIndex = 1
    Start-AutoCheck
    try {
        $st = EA-GetSettings
        if ($st.autoAccelerateOnLaunch) {
            $script:autoAccelTimer = New-Object System.Windows.Forms.Timer
            $script:autoAccelTimer.Interval = 700
            $script:autoAccelTimer.add_Tick({
                $script:autoAccelTimer.Stop()
                if (-not $script:accOn) { Invoke-AccelToggle }
                $script:autoAccelTimer.Dispose()
            })
            $script:autoAccelTimer.Start()
        }
    } catch { }
})

[System.Windows.Forms.Application]::Run($form)
