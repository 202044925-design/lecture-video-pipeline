param(
    [string]$Url,
    [switch]$List
)

# v2.11 适配器解析：把「用户给的课程页 URL」映射到一个 adapter，并交代它的边界。
# 只做解析与说明，不抓流、不猜站点。

$ErrorActionPreference = 'Stop'
. (Join-Path $PSScriptRoot 'paths.ps1')
$root = Split-Path $PSScriptRoot -Parent
$adapterRoot = Join-Path $root 'adapters'

function Get-LpAdapters {
    if (-not (Test-Path -LiteralPath $adapterRoot)) { return @() }
    $out = @()
    foreach ($d in @(Get-ChildItem -LiteralPath $adapterRoot -Directory)) {
        $j = Join-Path $d.FullName 'adapter.json'
        if (-not (Test-Path -LiteralPath $j)) { continue }
        try { $o = Get-Content -LiteralPath $j -Raw -Encoding UTF8 | ConvertFrom-Json } catch { continue }
        $out += [pscustomobject]@{
            Id       = $o.id
            Name     = $o.name
            Host     = $o.match.host
            Prefix   = $o.match.pathPrefix
            Dir      = $d.FullName
            Meta     = $o
        }
    }
    return @($out | Sort-Object { if ($_.Host -eq '*') { 1 } else { 0 } }, Id)
}

function Resolve-LpAdapter([string]$U) {
    if (-not $U) { throw '缺少课程页 URL（-Url）。本工具不自动搜索站点。' }
    $uri = $null
    if (-not [System.Uri]::TryCreate($U, [System.UriKind]::Absolute, [ref]$uri)) { throw "URL 不合法：$U" }
    $all = Get-LpAdapters
    if (-not $all.Count) { throw "adapters 目录里没有可用适配器：$adapterRoot" }
    $hit = $all | Where-Object {
        $_.Host -ne '*' -and $_.Host -eq $uri.Host -and ($uri.AbsolutePath.StartsWith($_.Prefix))
    } | Select-Object -First 1
    $isGeneric = $false
    if (-not $hit) { $hit = $all | Where-Object { $_.Host -eq '*' } | Select-Object -First 1; $isGeneric = $true }

    $q = @{}
    foreach ($kv in ($uri.Query.TrimStart('?').Split('&'))) {
        if (-not $kv) { continue }
        $p = $kv.Split('=', 2)
        $q[[System.Uri]::UnescapeDataString($p[0])] = if ($p.Count -gt 1) { [System.Uri]::UnescapeDataString($p[1]) } else { '' }
    }
    $missing = @()
    if ($hit.Meta.courseUrlRequired) {
        $missing = @($hit.Meta.courseUrlRequired | Where-Object { -not $q.ContainsKey($_) })
    }
    $enumJs = Join-Path $hit.Dir $hit.Meta.lectureEnum
    $crawlJs = Join-Path $hit.Dir $hit.Meta.playCrawl
    [pscustomobject]@{
        Adapter   = $hit.Id
        Name      = $hit.Name
        Generic   = $isGeneric
        Host      = $uri.Host
        Missing   = ($missing -join ',')
        Ready     = ($missing.Count -eq 0 -and (Test-Path $enumJs) -and (Test-Path $crawlJs))
        EnumJs    = $enumJs
        CrawlJs   = $crawlJs
        StreamTag = ($hit.Meta.streamFilter -join ' | ')
        Limits    = @($hit.Meta.limits)
    }
}

if ($List -or -not $Url) {
    Get-LpAdapters | ForEach-Object {
        Write-Host ("[{0}] {1}" -f $_.Id, $_.Name) -ForegroundColor Cyan
        Write-Host ("    匹配: host={0} prefix={1}" -f $_.Host, $_.Prefix)
        Write-Host ("    目录: {0}" -f $_.Dir)
    }
    if (-not $Url) {
        Write-Host ''
        Write-Host '用法: 适配器.ps1 -Url "<课程页URL>"   # 解析适配器并校验必要参数'
    }
    exit 0
}

$r = Resolve-LpAdapter $Url
Write-Host ("适配器  : {0}（{1}）" -f $r.Adapter, $r.Name) -ForegroundColor Cyan
Write-Host ("主机    : {0}" -f $r.Host)
if ($r.Missing) { Write-Host ("缺参数  : {0} —— 这不是该站点的课程页，别硬跑" -f $r.Missing) -ForegroundColor Red }
Write-Host ("可用    : {0}" -f $r.Ready)
Write-Host ("流特征  : {0}" -f $r.StreamTag)
Write-Host ("课次枚举: {0}" -f $r.EnumJs)
Write-Host ("抓流脚本: {0}" -f $r.CrawlJs)
if ($r.Generic) { Write-Host '这是通用兜底：只认明文 m3u8/mpd/mp4，课次要人工给。' -ForegroundColor Yellow }
Write-Host '已知边界：' -ForegroundColor Yellow
$r.Limits | ForEach-Object { Write-Host ('  - ' + $_) -ForegroundColor Yellow }
if (-not $r.Ready) { exit 2 }
exit 0