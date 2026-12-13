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
    return Invoke-RestMethod -Uri $Uri -Headers $h -TimeoutSec 25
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
            'e-acc.ps1', 'README.md', 'version.json', '启动e-acc.bat',
            'modules\e-acc-core.ps1', 'modules\e-acc-update.ps1', 'tests\test_modules.ps1'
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
        return ("已更新 {0} 个程序文件。`n备份目录：{1}`n你的 config/ 与 logs/ 未改动。`n请重启 e-acc 使更新生效。" -f $n, $bak)
    } finally {
        Remove-Item -LiteralPath $tmp -Recurse -Force -ErrorAction SilentlyContinue
    }
}
