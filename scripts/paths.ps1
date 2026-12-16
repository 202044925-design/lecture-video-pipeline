# paths.ps1 · 路径解析：config.json > 环境变量 > 默认（用户目录）
# 别人拿到这个包，只要双击「首次配置.bat」选两个文件夹，什么都不用改。

$LP_TOOL_ROOT = Split-Path $PSScriptRoot -Parent

function Get-LpCfg([string]$key) {
    $cfg = if ($env:LP_CONFIG_FILE) { $env:LP_CONFIG_FILE } else { Join-Path $LP_TOOL_ROOT 'config.json' }
    if (-not (Test-Path -LiteralPath $cfg)) { return $null }
    try { $o = Get-Content -LiteralPath $cfg -Raw -Encoding UTF8 | ConvertFrom-Json } catch { return $null }
    $v = $o.$key
    if ($v) { return [string]$v }
    return $null
}

function Get-LpPick([string]$cfgKey, [string]$envName, [string]$default) {
    $v = Get-LpCfg $cfgKey
    if ($v) { return $v }
    $v = [Environment]::GetEnvironmentVariable($envName)
    if ($v) { return $v }
    return $default
}

$home0 = $env:USERPROFILE
# 默认优先放 D 盘，减少占用系统盘；没有 D 盘时退回用户目录。
$dataRoot = if (Test-Path -LiteralPath 'D:\') { 'D:\' } else { $home0 }
$defVideo = Join-Path $dataRoot '录播课程'
$defStudy = Join-Path $dataRoot '学习'
$LP_VIDEO_ROOT   = Get-LpPick 'videoRoot'   'LP_VIDEO_ROOT'   $defVideo
$LP_STUDY_ROOT   = Get-LpPick 'studyRoot'   'LP_STUDY_ROOT'   $defStudy
$LP_MANIFEST_DIR = Get-LpPick 'manifestDir' 'LP_MANIFEST_DIR' (Join-Path $LP_TOOL_ROOT '清单')
function Get-LpCourseDir([string]$Course) {
    $direct = Join-Path $LP_STUDY_ROOT $Course
    $finished = Join-Path (Join-Path $LP_STUDY_ROOT '考完学科') $Course
    if (Test-Path -LiteralPath $direct -PathType Container) { return $direct }
    if (Test-Path -LiteralPath $finished -PathType Container) { return $finished }
    return $direct
}
function Get-LpVideoDir([string]$Course) {
    return (Join-Path (Join-Path (Get-LpCourseDir $Course) '初始资料') '视频')
}
function Get-LpProcessDir([string]$Course) {
    return (Join-Path (Join-Path (Get-LpCourseDir $Course) '过程文件') '录播处理')
}
function Get-LpFinalDir([string]$Course) {
    return (Join-Path (Get-LpCourseDir $Course) 'AI生成资料')
}
function Get-LpManifestDir([string]$Course) {
    return (Join-Path (Join-Path (Get-LpCourseDir $Course) '初始资料') '抓流清单')
}
function Initialize-LpCourseStructure([string]$Course) {
    $courseDir = Get-LpCourseDir $Course
    $dirs = @(
        (Join-Path $courseDir 'PPT'),
        (Join-Path $courseDir '题目\练习'), (Join-Path $courseDir '题目\作业'),
        (Join-Path $courseDir '题目\考试'), (Join-Path $courseDir '题目\综合'),
        (Join-Path $courseDir 'AI生成资料'), (Get-LpVideoDir $Course),
        (Get-LpManifestDir $Course), (Get-LpProcessDir $Course)
    )
    foreach ($dir in $dirs) { New-Item -ItemType Directory -Path $dir -Force | Out-Null }
    return $courseDir
}
function Get-LpManifestSearchDirs {
    $dirs = @($LP_MANIFEST_DIR)
    foreach ($parent in @($LP_STUDY_ROOT, (Join-Path $LP_STUDY_ROOT '考完学科'))) {
        if (-not (Test-Path -LiteralPath $parent -PathType Container)) { continue }
        foreach ($courseDir in @(Get-ChildItem -LiteralPath $parent -Directory -ErrorAction SilentlyContinue)) {
            if ($courseDir.Name -in @('_模型', '考完学科')) { continue }
            $d = Join-Path (Join-Path $courseDir.FullName '初始资料') '抓流清单'
            if (Test-Path -LiteralPath $d -PathType Container) { $dirs += $d }
        }
    }
    return @($dirs | Select-Object -Unique)
}
function Get-LpLegacyVideoDir([string]$Course) {
    $oldCourseDir = Join-Path (Join-Path (Get-LpCourseDir $Course) '原始数据') '视频'
    if (Test-Path -LiteralPath $oldCourseDir -PathType Container) { return $oldCourseDir }
    $oldDirect = Join-Path (Get-LpCourseDir $Course) '视频'
    if (Test-Path -LiteralPath $oldDirect -PathType Container) { return $oldDirect }
    return (Join-Path $LP_VIDEO_ROOT $Course)
}
if (-not $env:LP_HF_HOME) { $env:LP_HF_HOME = Join-Path $LP_STUDY_ROOT '_模型\huggingface' }

# 模型：先用配置/环境变量；都没有就找工具内的 models\ 目录；再没有就用名字 medium，首次运行自动下载
$LP_MODEL = Get-LpPick 'model' 'LP_MODEL' ''
if (-not $LP_MODEL) {
    $cands = @(
        (Join-Path $LP_TOOL_ROOT 'models\medium'),
        (Join-Path $LP_TOOL_ROOT 'models\small')
    )
    foreach ($c in $cands) { if (Test-Path -LiteralPath $c) { $LP_MODEL = $c; break } }
    if (-not $LP_MODEL) { $LP_MODEL = 'medium' }
}

function Get-LpPython {
    $v = [Environment]::GetEnvironmentVariable('LP_PYTHON')
    if ($v -and (Test-Path -LiteralPath $v)) { return $v }
    $cands = @(
        (Join-Path $env:LOCALAPPDATA 'Programs\Python\Python313\python.exe'),
        (Join-Path $env:LOCALAPPDATA 'Programs\Python\Python312\python.exe'),
        (Join-Path $env:LOCALAPPDATA 'Programs\Python\Python311\python.exe'),
        (Join-Path $env:SystemDrive 'Python313\python.exe')
    )
    foreach ($c in $cands) { if (Test-Path -LiteralPath $c) { return $c } }
    foreach ($n in 'python', 'py') {
        $cmd = Get-Command $n -ErrorAction SilentlyContinue
        if ($cmd) { return $cmd.Source }
    }
    throw '没找到 Python。装一个 3.10+（勾选 Add to PATH），或设环境变量 LP_PYTHON 指向 python.exe'
}

function Get-LpFfmpeg {
    $v = [Environment]::GetEnvironmentVariable('LP_FFMPEG')
    if ($v -and (Test-Path -LiteralPath $v)) { return $v }
    $cands = @()
    try {
        $pyDir = Split-Path (Get-LpPython) -Parent
        $bin = Join-Path $pyDir 'Lib\site-packages\imageio_ffmpeg\binaries'
        if (Test-Path -LiteralPath $bin) {
            $cands += @(Get-ChildItem -LiteralPath $bin -Filter 'ffmpeg*.exe' -File | Sort-Object Name -Desc | ForEach-Object { $_.FullName })
        }
    } catch { }
    foreach ($c in $cands) { if ($c -and (Test-Path -LiteralPath $c)) { return $c } }
    $cmd = Get-Command ffmpeg -ErrorAction SilentlyContinue
    if ($cmd) { return $cmd.Source }
    throw '没找到 ffmpeg。跑一次「安装依赖.bat」会顺带装好（imageio-ffmpeg 自带）'
}

# ---- 「一讲算不算下完」的唯一口径 ----
# 断点中断会留下几百 MB 的残片，固定 300MB 阈值会把 758MB / 1469MB 的半截文件当完成（已知坑 11）。
# 规则：拿同目录最大文件当基准，基准 ≥800MB 时按它的 90% 判定；否则退回 300MB。
# 三个脚本（下载、后台跑、进度页）都必须调这两个函数，不许各写一套。
function Get-LpPlateau([string]$dir) {
    $max = [int64]0
    if (-not (Test-Path -LiteralPath $dir)) { return $max }
    foreach ($f in @(Get-ChildItem -LiteralPath $dir -File -ErrorAction SilentlyContinue |
            Where-Object { $_.Extension -in '.ts', '.mp4' })) {
        if ($f.Length -gt $max) { $max = $f.Length }
    }
    $max
}

function Get-LpMinOk([string]$dir, [int64]$floor = 300MB, [int]$expect = 0) {
    if (-not (Test-Path -LiteralPath $dir)) { return $floor }
    $sizes = @(Get-ChildItem -LiteralPath $dir -File -ErrorAction SilentlyContinue |
            Where-Object { $_.Extension -in '.ts', '.mp4' } | ForEach-Object { $_.Length })
    if (-not $sizes.Count) { return $floor }
    $max = ($sizes | Measure-Object -Maximum).Maximum

    # 正常一讲 1.3–1.5GB，基准够大就按它的 90%
    if ($max -ge 900MB) { return [int64]($max * 0.9) }

    # 整批都很小：只有文件数已经达到清单讲次，才信「这门课本来就小」
    if ($expect -gt 0 -and $sizes.Count -ge $expect) { return [int64]($max * 0.9) }

    # 否则就是「只有一两个残片」——一个 500MB 的半截文件也过 300MB 的旧门槛，
    # 这里直接把门槛顶到 1GB，逼它重下，而不是当成已完成跳过。
    return [int64]1GB
}

# ---- 时长对账：判断"下完了没有"的硬证据 ----
# 大小阈值只能猜，讲与讲本身时长不同（1 小时和 2 小时都正常），单靠 90% 会把短讲误判成残片。
# 真正可靠的判据是：文件时长 ≥ 播放列表总时长 × 0.97。
function Get-LpPlaylistSeconds([string]$url, [int]$depth = 0) {
    if (-not $url) { return 0 }
    $curl = Join-Path $env:SystemRoot 'system32\curl.exe'
    if (-not (Test-Path -LiteralPath $curl)) { $curl = 'curl.exe' }
    try { $txt = (& $curl -sS --connect-timeout 8 --max-time 25 $url 2>$null) -join "`n" } catch { return 0 }
    if ($txt -notmatch '#EXTM3U') { return 0 }
    $sum = 0.0
    foreach ($m in [regex]::Matches($txt, '#EXTINF:\s*([\d.]+)')) { $sum += [double]$m.Groups[1].Value }
    if ($sum -gt 0) { return [int]$sum }
    # 门户给的是 master playlist（几百字节、只有 EXT-X-STREAM-INF，没有 EXTINF）。
    # 时长在子播放列表里，跟第一条 STREAM-INF 下去算；最多跟两层，防止自引用死循环。
    if ($depth -lt 2) {
        $lines = $txt -split "`r?`n"
        for ($i = 0; $i -lt $lines.Count; $i++) {
            if ($lines[$i] -notmatch '^\s*#EXT-X-STREAM-INF') { continue }
            for ($j = $i + 1; $j -lt $lines.Count; $j++) {
                $u = $lines[$j].Trim()
                if (-not $u -or $u.StartsWith('#')) { continue }
                $base = if ($url -match '^(?<b>.*/)') { $Matches.b } else { $url }
                $child = if ($u -match '^https?://') { $u } else { $base + $u }
                return (Get-LpPlaylistSeconds $child ($depth + 1))
            }
        }
    }
    return 0
}

function Get-LpMediaSeconds([string]$path, [string]$ffmpeg) {
    if (-not (Test-Path -LiteralPath $path)) { return 0 }
    try {
        $o = (& $ffmpeg -hide_banner -i $path 2>&1 | Out-String)
        $m = [regex]::Match($o, 'Duration:\s*(\d+):(\d+):(\d+)')
        if ($m.Success) {
            return [int]([int]$m.Groups[1].Value * 3600 + [int]$m.Groups[2].Value * 60 + [int]$m.Groups[3].Value)
        }
    } catch { }
    return 0
}

# ---- 完成记录：下载器写，进度页和后台任务读，避免三处各算一套 ----
function Get-LpDoneFile([string]$dir) { Join-Path $dir '_下载完成.json' }

function Read-LpDone([string]$dir) {
    $f = Get-LpDoneFile $dir
    $map = @{}
    if (-not (Test-Path -LiteralPath $f)) { return $map }
    try {
        $o = Get-Content -LiteralPath $f -Raw -Encoding UTF8 | ConvertFrom-Json
        foreach ($p in $o.PSObject.Properties) { $map[$p.Name] = $p.Value }
    } catch { }
    return $map
}

function Set-LpDone([string]$dir, [string]$name, [int64]$bytes, [int]$sec = -1) {
    $f = Get-LpDoneFile $dir
    $map = Read-LpDone $dir
    $rec = [ordered]@{ bytes = $bytes }
    if ($sec -ge 0) { $rec.sec = $sec }   # 不知道真实时长就不写，别拿 0 冒充
    $rec.at = (Get-Date -Format 'yyyy-MM-dd HH:mm:ss')
    $map[$name] = [pscustomobject]$rec
    $obj = [ordered]@{}
    foreach ($k in ($map.Keys | Sort-Object)) { $obj[$k] = $map[$k] }
    # 先写临时文件再整体替换：中途被打断也不会留下半截 JSON
    $tmp = "$f.tmp"
    $obj | ConvertTo-Json -Depth 4 | Set-Content -LiteralPath $tmp -Encoding UTF8
    Move-Item -LiteralPath $tmp -Destination $f -Force
}

# ---- 逐字稿 JSON 的统一读数：段数 / 覆盖率 / 是否无音轨 ----
# 空教室那讲的 JSON 可能根本没有 subtitles 字段，直接写 subtitles[-1] 会抛
# 「Cannot index into a null array」，把整个校验/表格段带崩。所有脚本一律从
# 这里取，不许各自再算一遍覆盖率。
# 口径：≥0.9 合格；0.9–0.95 只算偏短；no-audio 单独归类，不算坏。
function Get-LpAsrStat([object]$o) {
    $segs = 0
    if ($null -ne $o.subtitles) { $segs = @($o.subtitles).Count }
    $dur = 0.0
    if ($null -ne $o.duration) { $dur = [double]$o.duration }
    $cov = 0.0
    if ($segs -gt 0 -and $dur -gt 0) { $cov = [double]$o.subtitles[-1].end_time / $dur }
    [pscustomobject]@{
        Segs    = $segs
        Cov     = $cov
        Dur     = $dur
        NoAudio = ($o.status -eq 'no-audio')
    }
}

# ===== v2.11 新增：清单 → 播放列表时长 → 「这一讲算不算成片」的唯一判据 =====
# 全流程只有一条口径：媒体时长 ≥ 播放列表时长 × 0.97 才算成片（Complete）。
# 不足 97% 一律 incomplete —— 不算成片、不额外算一讲、不作为转写输入；文件保留，不删。
# 下载（Get-LectureVideo）、转写（转写.ps1）、进度（progress.ps1）三处都调 Get-LpVideoReport，
# 不许任何一处再自己写一套阈值。

function Get-LpManifestCsv([string]$Course) {
    $courseDir = Get-LpManifestDir $Course
    if (Test-Path -LiteralPath $courseDir -PathType Container) {
        $hit = Get-ChildItem -LiteralPath $courseDir -Filter '*.csv' -File -ErrorAction SilentlyContinue |
            Sort-Object LastWriteTime -Descending | Select-Object -First 1
        if ($hit) { return $hit.FullName }
    }
    foreach ($dir in @(Get-LpManifestSearchDirs)) {
        $hit = Get-ChildItem -LiteralPath $dir -Filter "*$Course*.csv" -File -ErrorAction SilentlyContinue |
            Sort-Object LastWriteTime -Descending | Select-Object -First 1
        if ($hit) { return $hit.FullName }
    }
    return $null
}

# 清单 CSV（url,name）→ 哈希表：name → playlist 地址
function Get-LpManifestMap([string]$Course) {
    $map = @{}
    $csv = Get-LpManifestCsv $Course
    if (-not $csv) { return $map }
    try {
        foreach ($r in @(Import-Csv -LiteralPath $csv)) {
            if ($r.name) { $map[[string]$r.name] = [string]$r.url }
        }
    } catch { }
    return $map
}

# 时长缓存放在过程文件下，不往用户的视频目录里塞文件
function Get-LpDurCacheFile([string]$Course) {
    Join-Path (Get-LpProcessDir $Course) '时长缓存.json'
}

function Read-LpDurCache([string]$Course) {
    $o = @{ playlist = @{}; media = @{} }
    $f = Get-LpDurCacheFile $Course
    if (Test-Path -LiteralPath $f) {
        try {
            $j = Get-Content -LiteralPath $f -Raw -Encoding UTF8 | ConvertFrom-Json
            if ($j.playlist) { foreach ($p in $j.playlist.PSObject.Properties) { $o.playlist[$p.Name] = [int]$p.Value } }
            if ($j.media) { foreach ($p in $j.media.PSObject.Properties) { $o.media[$p.Name] = [int]$p.Value } }
        } catch { }
    }
    return $o
}

function Save-LpDurCache([string]$Course, $Cache) {
    $f = Get-LpDurCacheFile $Course
    New-Item -ItemType Directory -Path (Split-Path $f) -Force | Out-Null
    $tmp = "$f.tmp"
    (@{ playlist = $Cache.playlist; media = $Cache.media } | ConvertTo-Json -Depth 4) |
        Set-Content -LiteralPath $tmp -Encoding UTF8
    Move-Item -LiteralPath $tmp -Destination $f -Force
}

function Get-LpLectureKey([string]$BaseName) {
    if ($BaseName -match '^(\d{1,2})_') { return ('{0:D2}' -f [int]$Matches[1]) }
    return ''
}

function Get-LpCachedPlaylistSeconds([string]$Course, [string]$Name, [string]$Url, $Cache) {
    if ($Cache.playlist.ContainsKey($Name) -and $Cache.playlist[$Name] -gt 0) { return [int]$Cache.playlist[$Name] }
    if (-not $Url) { return 0 }
    $s = Get-LpPlaylistSeconds $Url
    if ($s -gt 0) { $Cache.playlist[$Name] = [int]$s; Save-LpDurCache $Course $Cache }
    return [int]$s
}

function Get-LpCachedMediaSeconds([string]$Course, $File, [string]$Ffmpeg, $Cache) {
    $key = "$($File.Name)|$($File.Length)"
    if ($Cache.media.ContainsKey($key) -and $Cache.media[$key] -gt 0) { return [int]$Cache.media[$key] }
    if (-not $Ffmpeg) { return 0 }
    $s = Get-LpMediaSeconds $File.FullName $Ffmpeg
    if ($s -gt 0) { $Cache.media[$key] = [int]$s; Save-LpDurCache $Course $Cache }
    return [int]$s
}

# 每讲一行：按讲次归组（同讲可能有 .mp4 与 .ts 残片），取最大文件做代表
function Get-LpVideoReport {
    param([string]$Course, [string]$Dir, [switch]$NoProbe)
    $urls  = Get-LpManifestMap $Course
    $cache = Read-LpDurCache $Course
    $done  = Read-LpDone $Dir
    $ff = $null
    if (-not $NoProbe) { try { $ff = Get-LpFfmpeg } catch { } }

    $groups = @{}
    foreach ($f in @(Get-ChildItem -LiteralPath $Dir -File -ErrorAction SilentlyContinue |
            Where-Object { $_.Extension -in '.ts', '.mp4' })) {
        $k = Get-LpLectureKey $f.BaseName
        if (-not $k) { continue }   # 不符合 NN_日期 命名的一律不进统计（日志、备份等）
        if (-not $groups.ContainsKey($k)) { $groups[$k] = @() }
        $groups[$k] += $f
    }

    $out = @()
    foreach ($k in ($groups.Keys | Sort-Object)) {
        $list = @($groups[$k] | Sort-Object Length -Descending)
        $best = $list[0]
        $sec = 0
        if (-not $NoProbe) {
            $sec = Get-LpCachedMediaSeconds $Course $best $ff $cache
            if ($sec -le 0 -and $done.ContainsKey($best.BaseName)) {
                $record = $done[$best.BaseName]
                if ([int64]$record.bytes -eq [int64]$best.Length -and [int]$record.sec -gt 0) {
                    $sec = [int]$record.sec
                }
            }
        }
        $exp = 0
        if ($urls.ContainsKey($best.BaseName)) {
            $exp = Get-LpCachedPlaylistSeconds $Course $best.BaseName $urls[$best.BaseName] $cache
        }
        $ratio = 0.0
        if ($exp -gt 0 -and $sec -gt 0) { $ratio = [math]::Round($sec / $exp, 3) }
        $complete = ($exp -gt 0 -and $sec -gt 0 -and $sec -ge ($exp * 0.97))
        $reason =
            if ($NoProbe) { '未探测时长' }
            elseif ($exp -le 0) { '没有播放列表时长，无法判定' }
            elseif ($sec -le 0) { '读不到媒体时长' }
            elseif ($complete) { 'ok' }
            else { ('时长只有应有值的 {0:P0}（{1}/{2} 秒）' -f $ratio, $sec, $exp) }
        $out += [pscustomobject]@{
            Key      = $k
            Name     = $best.BaseName
            File     = $best.Name
            Path     = $best.FullName
            Bytes    = $best.Length
            Sec      = $sec
            ExpSec   = $exp
            Ratio    = $ratio
            Complete = $complete
            Reason   = $reason
            Dups     = @($list | Select-Object -Skip 1 | ForEach-Object { $_.Name })
        }
    }
    return $out
}
