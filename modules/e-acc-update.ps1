#requires -Version 5.1
# e-acc 自动更新模块（点源加载）：检查 GitHub Releases、下载更新包、覆盖程序文件。
# 安全红线：只覆盖程序白名单文件；config/ 与 logs/ 永不覆盖；覆盖前先备份原文件。

function EA-GetVersionFile {
    $vpath = Join-Path (Split-Path -Parent $PSScriptRoot) 'version.json'
    if (-not (Test-Path -LiteralPath $vpath)) {
        return [pscustomobject]@{ version='0.0.0'; repo='MC-Creator-Jerry/e-acc'; releaseAsset='e-acc.zip'; checkOnStart=$false }
    }
    return (Get-Content -LiteralPath $vpath -Raw -Encoding UTF8 | ConvertFrom-Json)
}

function EA-CompareVersion {
    param([string]$A, [string]$B)
    try { return ([version]($A -replace '^v','') -gt [version]($B -replace '^v','')) }
    catch { return $false }
}

function EA-PrepTls {
    try { [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12 } catch { }
    try { [Net.ServicePointManager]::CheckCertificateRevocationList = $false } catch { }
}

function EA-InvokeApi {
    param([string]$Uri)
    EA-PrepTls
    $h = @{ 'User-Agent'='e-acc-updater'; 'Accept'='application/vnd.github+json' }
    return Invoke-RestMethod -Uri $Uri -Headers $h -TimeoutSec 8
}

function EA-CheckForUpdate {
    $vf = EA-GetVersionFile
    $rel = EA-InvokeApi -Uri ('https://api.github.com/repos/' + $vf.repo + '/releases/latest')
    $latest = [string]$rel.tag_name
    $has = EA-CompareVersion -A $latest -B ([string]$vf.version)
    $asset = @($rel.assets) | Where-Object { $_.name -eq $vf.releaseAsset } | Select-Object -First 1
    return [pscustomobject]@{
        Local     = [string]$vf.version
        Latest    = $latest
        HasUpdate = $has
        Url       = [string]$rel.html_url
        AssetUrl  = $(if ($asset) { [string]$asset.browser_download_url } else { '' })
        Notes     = [string]$rel.body
        Repo      = [string]$vf.repo
    }
}

function EA-DownloadUpdate {
    param([string]$Url)
    if (-not $Url) { throw '最新版本没有附带可下载的更新包（e-acc.zip）' }
    EA-PrepTls
    $zip = Join-Path ([IO.Path]::GetTempPath()) 'e-acc-update.zip'
    if (Test-Path -LiteralPath $zip) { Remove-Item -LiteralPath $zip -Force }
    $h = @{ 'User-Agent'='e-acc-updater' }
    Invoke-WebRequest -Uri $Url -Headers $h -OutFile $zip -UseBasicParsing -TimeoutSec 120
    if (-not (Test-Path -LiteralPath $zip)) { throw '更新包下载失败' }
    return $zip
}

function EA-EnsureShortcut {
    # 每次更新后重建 awa 目录的启动快捷方式（真 .lnk，不用 bat）。
    # COM 在用户本机可用；若被安全软件拦截则明确报错，不静默降级。
    $root = Split-Path -Parent $PSScriptRoot
    $vf = EA-GetVersionFile
    $dir = if ($vf.launcherDir) { [string]$vf.launcherDir } else { 'E:\desktop_fast\awa' }
    $name = if ($vf.launcherName) { [string]$vf.launcherName } else { 'e-acc' }
    $script = Join-Path $root 'e-acc.ps1'
    $launcher = Join-Path $root 'e-acc.vbs'
    $wscript = Join-Path $env:SystemRoot 'System32\wscript.exe'
    if (-not (Test-Path -LiteralPath $wscript)) { $wscript = 'wscript.exe' }
    $ico = Join-Path $root 'e-acc.ico'
    if (-not (Test-Path -LiteralPath $launcher)) { throw '启动器缺失：e-acc.vbs' }
    if (-not (Test-Path -LiteralPath $script)) { throw '主程序缺失：e-acc.ps1' }
    if (-not (Test-Path -LiteralPath $dir)) {
        return ('跳过：快捷方式目录不存在 ' + $dir)
    }
    $lnk = Join-Path $dir ($name + '.lnk')
    try {
        $ws = New-Object -ComObject WScript.Shell
        $sc = $ws.CreateShortcut($lnk)
        $sc.TargetPath = $wscript
        $sc.Arguments = '"' + $launcher + '"'
        $sc.WorkingDirectory = $root
        $sc.Description = 'e-acc 授权网络工具箱（无终端）'
        if (Test-Path -LiteralPath $ico) { $sc.IconLocation = $ico + ',0' } else { $sc.IconLocation = $wscript + ',0' }
        $sc.Save()
        return ('快捷方式已重建：' + $lnk)
    } catch {
        return ('快捷方式重建失败（请手动创建 .lnk 指向 ' + $script + '）：' + $_.Exception.Message)
    }
}

function EA-ApplyUpdate {
    param([string]$ZipPath)
    $root = Split-Path -Parent $PSScriptRoot
    $tmp = Join-Path ([IO.Path]::GetTempPath()) ('e-acc-upd-' + [guid]::NewGuid().ToString('N'))
    New-Item -ItemType Directory -Path $tmp -Force | Out-Null
    try {
        Add-Type -AssemblyName System.IO.Compression.FileSystem
        [IO.Compression.ZipFile]::ExtractToDirectory($ZipPath, $tmp)
        $srcRoot = $tmp
        if (-not (Test-Path -LiteralPath (Join-Path $srcRoot 'e-acc.ps1'))) {
            $sub = Get-ChildItem -LiteralPath $tmp -Directory | Where-Object { Test-Path -LiteralPath (Join-Path $_.FullName 'e-acc.ps1') } | Select-Object -First 1
            if ($sub) { $srcRoot = $sub.FullName }
        }
        if (-not (Test-Path -LiteralPath (Join-Path $srcRoot 'e-acc.ps1'))) { throw '更新包结构错误：找不到 e-acc.ps1' }
        $files = @(
            'e-acc.ps1', 'README.md', 'version.json',
            'modules\e-acc-core.ps1', 'modules\e-acc-update.ps1', 'modules\e-acc-appscan.ps1', 'modules\e-acc-pro.ps1', 'modules\e-acc-netdiag.ps1', 'tests\test_modules.ps1',
            'assets/幻鹰重构.jpg', 'assets/锋刃奇点.jpg', 'e-acc.vbs', 'e-acc.ico',
            'assets/e-acc-icon.svg', 'assets/e-acc-wordmark.svg',
            'assets/e-acc-icon-512.png', 'assets/e-acc-wordmark.png', 'e-acc.ico', 'assets/e-acc.ico', 'assets/favicon-64.png'
        )
        $bak = Join-Path $root ('logs\backup-' + (Get-Date -Format 'yyyyMMdd-HHmmss'))
        New-Item -ItemType Directory -Path $bak -Force | Out-Null
        $n = 0
        foreach ($f in $files) {
            $s = Join-Path $srcRoot $f
            if (-not (Test-Path -LiteralPath $s)) { continue }
            $d = Join-Path $root $f
            $ddir = Split-Path -Parent $d
            if (-not (Test-Path -LiteralPath $ddir)) { New-Item -ItemType Directory -Path $ddir -Force | Out-Null }
            if (Test-Path -LiteralPath $d) {
                $b = Join-Path $bak $f
                $bdir = Split-Path -Parent $b
                if (-not (Test-Path -LiteralPath $bdir)) { New-Item -ItemType Directory -Path $bdir -Force | Out-Null }
                Copy-Item -LiteralPath $d -Destination $b -Force
            }
            Copy-Item -LiteralPath $s -Destination $d -Force
            $n++
        }
        if (Get-Command EA-WriteAudit -ErrorAction SilentlyContinue) {
            EA-WriteAudit -Action 'UPDATE' -Detail ("applied $n files; backup=$bak")
        }
        $shortcutResult = ''
        try { $shortcutResult = EA-EnsureShortcut } catch { $shortcutResult = ('快捷方式重建异常：' + $_.Exception.Message) }
        return ("已更新 {0} 个程序文件。`n备份目录：{1}`n你的 config/ 与 logs/ 未改动。`n{2}`n请重启 e-acc 使更新生效。" -f $n, $bak, $shortcutResult)
    } finally {
        Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
    }
}
