# 接收抓流.ps1 · 本地接收页面内 JS POST 回的批次 JSON（v2.12：可配置超时 + 断点续传）
# 用法：
#   pwsh -File 接收抓流.ps1 -OutDir <目录> -Token <32位hex> -ExpectedParts 7 -Port 8766 -TimeoutSeconds 900
#   pwsh -File 接收抓流.ps1 -OutDir <同上> -Token <同上> -ExpectedParts 7 -StatusOnly     # 只看已收/缺哪批
# 行为：
#   ① 每收到一批就落盘 batch_NN.json 并更新 _接收状态.json（含每批 sha256）；
#   ② 启动时先读状态目录，已收且校验和相符的批次直接算已收，只等缺批 → 同一目录重跑即断点续传；
#   ③ 重复批次不覆盖：同内容回 409 duplicate，不同内容存 batch_NN_conflict_<时间>.json 留证再回 409；
#   ④ 跨批次 URL 重复直接拒收（防止同一讲被两批写两次）；
#   ⑤ 超时退出码 3，已收数据与状态全部保留，重跑即续；致命错误退出码 2。
param(
    [Parameter(Mandatory = $true)][string]$OutDir,
    [Parameter(Mandatory = $true)][ValidatePattern('^[0-9a-fA-F]{32}$')][string]$Token,
    [Parameter(Mandatory = $true)][ValidateRange(1, 99)][int]$ExpectedParts,
    [string]$AllowedOrigin = 'http://oc.cup.edu.cn:88',
    [ValidateRange(1024, 65535)][int]$Port = 8766,
    [ValidateRange(1024, 10485760)][int]$MaxBytes = 1048576,
    [ValidateRange(10, 86400)][int]$TimeoutSeconds = 900,
    [switch]$StatusOnly
)

$ErrorActionPreference = 'Stop'
$originUri = [Uri]$AllowedOrigin
if ($originUri.Scheme -notin @('http', 'https') -or $originUri.AbsolutePath -ne '/' -or $originUri.Query -or $originUri.Fragment) {
    throw 'AllowedOrigin 必须是完整的 http(s) 源站 origin，不得包含路径、查询或片段。'
}
$allowedOrigin = $originUri.GetLeftPart([UriPartial]::Authority)
$outPath = [IO.Path]::GetFullPath($OutDir)
$utf8 = New-Object System.Text.UTF8Encoding($false)
$statePath = Join-Path $outPath '_接收状态.json'
$createdAt = (Get-Date).ToString('s')
$received = New-Object System.Collections.Specialized.OrderedDictionary

function Get-Sha256([string]$p) {
    (Get-FileHash -LiteralPath $p -Algorithm SHA256).Hash.ToLower()
}

function Save-State {
    $batches = New-Object System.Collections.Specialized.OrderedDictionary
    foreach ($k in @($received.Keys | Sort-Object)) { $batches["$k"] = $received[$k] }
    $obj = [ordered]@{
        token         = $Token
        expectedParts = $ExpectedParts
        allowedOrigin = $allowedOrigin
        outDir        = $outPath
        createdAt     = $createdAt
        updatedAt     = (Get-Date).ToString('s')
        received      = $received.Count
        rows          = (@($received.Values | ForEach-Object { [int]$_.rows }) | Measure-Object -Sum).Sum
        batches       = $batches
    }
    $json = $obj | ConvertTo-Json -Depth 6
    $tmp = "$statePath.tmp"
    [IO.File]::WriteAllText($tmp, $json, $utf8)
    if (Test-Path -LiteralPath $statePath) { Remove-Item -LiteralPath $statePath -Force }
    [IO.File]::Move($tmp, $statePath)
}

function Get-Missing {
    @(1..$ExpectedParts | Where-Object { -not $received.Contains("$_") })
}

try {
    New-Item -ItemType Directory -Path $outPath -Force | Out-Null

    # ---- 续传：读状态 + 校验和 + 回收目录里状态未登记的批次 ----
    if (Test-Path -LiteralPath $statePath) {
        $st = Get-Content -LiteralPath $statePath -Raw -Encoding UTF8 | ConvertFrom-Json
        if ([string]$st.token -ne $Token) {
            throw "状态目录属于另一个 token（$($st.token)），换目录或换回原 token；不覆盖已有数据。"
        }
        if ([int]$st.expectedParts -ne $ExpectedParts) {
            throw "状态记录 ExpectedParts=$($st.expectedParts)，与本次 $ExpectedParts 不一致；请用原值续跑。"
        }
        if ($st.createdAt) { $createdAt = [string]$st.createdAt }
        $batchNames = @()
        if ($null -ne $st.batches) {
            $batchNames = @($st.batches.PSObject.Properties | ForEach-Object { $_.Name } | Where-Object { -not [string]::IsNullOrWhiteSpace($_) })
        }
        foreach ($p in $batchNames) {
            $e = $st.batches.$p
            $f = Join-Path $outPath ([string]$e.file)
            if (-not (Test-Path -LiteralPath $f)) {
                Write-Warning "状态里的 batch $p 文件缺失（$($e.file)），按未收处理"
                continue
            }
            $sha = Get-Sha256 $f
            if ($sha -ne [string]$e.sha256) {
                Write-Warning "batch $p 校验和不符（状态 $($e.sha256) / 实际 $sha），文件保留但不计入已收"
                continue
            }
            $received["$p"] = [ordered]@{ file = $e.file; sha256 = $sha; bytes = (Get-Item -LiteralPath $f).Length; rows = [int]$e.rows; at = [string]$e.at }
        }
    }

    foreach ($f in @(Get-ChildItem -LiteralPath $outPath -Filter 'batch_*.json' -File | Sort-Object Name)) {
        if ($f.Name -notmatch '^batch_(\d{1,2})\.json$') { continue }   # conflict/临时文件不进统计
        $p = [int]$Matches[1]
        if ($received.Contains("$p")) { continue }
        try {
            $parsed = ConvertFrom-Json -InputObject ([IO.File]::ReadAllText($f.FullName, $utf8)) -ErrorAction Stop
            if ($parsed -is [System.Array]) { $items = $parsed } else { $items = @($parsed) }
        }
        catch {
            Write-Warning "回收 $($f.Name) 失败（JSON 不合法），文件保留不计入"
            continue
        }
        $received["$p"] = [ordered]@{ file = $f.Name; sha256 = (Get-Sha256 $f.FullName); bytes = $f.Length; rows = $items.Count; at = $f.LastWriteTime.ToString('s') }
        Write-Output "RECOVERED $($f.Name) rows=$($items.Count)"
    }

    if ($received.Count -gt 0) { Save-State }
    $missing = Get-Missing

    if ($StatusOnly) {
        Write-Output "STATUS out=$outPath received=$($received.Count)/$ExpectedParts rows=$((@($received.Values | ForEach-Object { [int]$_.rows }) | Measure-Object -Sum).Sum)"
        Write-Output "RECEIVED $(@($received.Keys | Sort-Object) -join ',')"
        Write-Output "MISSING $(if ($missing.Count) { $missing -join ',' } else { '无' })"
        exit 0
    }

    $listener = New-Object System.Net.HttpListener
    $listener.Prefixes.Add("http://127.0.0.1:$Port/")
    $started = Get-Date

    function Send-Response($response, [int]$status, [string]$message) {
        $bytes = [Text.Encoding]::UTF8.GetBytes($message)
        $response.StatusCode = $status
        $response.ContentType = 'text/plain; charset=utf-8'
        $response.Headers['Access-Control-Allow-Origin'] = $allowedOrigin
        $response.ContentLength64 = $bytes.Length
        $response.OutputStream.Write($bytes, 0, $bytes.Length)
        $response.Close()
    }

    try {
        $listener.Start()
        if ($received.Count -gt 0) {
            Write-Output "RESUME out=$outPath received=$($received.Count)/$ExpectedParts have=$(@($received.Keys | Sort-Object) -join ',') missing=$($missing -join ',') timeout=${TimeoutSeconds}s"
        }
        else {
            Write-Output "READY http://127.0.0.1:$Port/; expecting $ExpectedParts JSON batches; timeout=${TimeoutSeconds}s"
        }
        $pendingContext = $listener.GetContextAsync()

        while ($received.Count -lt $ExpectedParts) {
            if (((Get-Date) - $started).TotalSeconds -ge $TimeoutSeconds) {
                Save-State
                Write-Output "PARTIAL received=$($received.Count)/$ExpectedParts rows=$((@($received.Values | ForEach-Object { [int]$_.rows }) | Measure-Object -Sum).Sum) missing=$((Get-Missing) -join ',') out=$outPath"
                Write-Warning "超时 ${TimeoutSeconds}s，已收批次与状态保留；用同一 -OutDir/-Token 重跑即续。"
                exit 3
            }

            if (-not $pendingContext.Wait(500)) { continue }
            $context = $pendingContext.GetAwaiter().GetResult()
            $pendingContext = $listener.GetContextAsync()
            $request = $context.Request
            $response = $context.Response

            try {
                if ($request.HttpMethod -ne 'POST') { Send-Response $response 405 'POST required'; continue }
                if ($request.Headers['Origin'] -ne $allowedOrigin) { Send-Response $response 403 'origin rejected'; continue }
                if ($request.ContentType -notmatch '^text/plain(?:\s*;|$)') { Send-Response $response 415 'text/plain required'; continue }

                $segments = $request.Url.AbsolutePath.Trim('/').Split('/')
                if ($segments.Count -ne 2 -or $segments[0] -cne $Token) { Send-Response $response 404 'route rejected'; continue }
                if ($segments[1] -notmatch '^\d{1,2}$') { Send-Response $response 400 'batch number required'; continue }
                $part = [int]$segments[1]
                if ($part -lt 1 -or $part -gt $ExpectedParts) { Send-Response $response 400 'batch out of range'; continue }
                if ($request.ContentLength64 -gt $MaxBytes) { Send-Response $response 413 'payload too large'; continue }

                $memory = New-Object System.IO.MemoryStream
                $buffer = New-Object byte[] 8192
                try {
                    while (($read = $request.InputStream.Read($buffer, 0, $buffer.Length)) -gt 0) {
                        if (($memory.Length + $read) -gt $MaxBytes) { throw 'payload too large' }
                        $memory.Write($buffer, 0, $read)
                    }
                    $json = $utf8.GetString($memory.ToArray())
                }
                finally { $memory.Dispose() }

                if (-not $json.TrimStart().StartsWith('[')) { Send-Response $response 400 'JSON array required'; continue }
                $parsed = ConvertFrom-Json -InputObject $json -ErrorAction Stop
                if ($parsed -is [System.Array]) { $items = $parsed } else { $items = @($parsed) }
                if ($items.Count -lt 1 -or $items.Count -gt 10) { Send-Response $response 400 'batch must contain 1-10 rows'; continue }
                foreach ($item in $items) {
                    if ([string]$item.date -notmatch '^\d{4}-\d{2}-\d{2}$' -or $null -eq $item.url) {
                        throw 'each row must contain date and url'
                    }
                    if ($item.url -isnot [string]) { throw 'url must be a string' }
                }

                $name = 'batch_{0:D2}.json' -f $part
                $sha256 = [Security.Cryptography.SHA256]::Create()
                try { $bodySha = ([BitConverter]::ToString($sha256.ComputeHash($utf8.GetBytes($json))) -replace '-', '').ToLower() }
                finally { $sha256.Dispose() }

                if ($received.Contains("$part")) {
                    if ($received["$part"].sha256 -eq $bodySha) {
                        Send-Response $response 409 "duplicate batch $part (identical sha256)"
                    }
                    else {
                        $keep = Join-Path $outPath ('batch_{0:D2}_conflict_{1}.json' -f $part, (Get-Date).ToString('HHmmss'))
                        [IO.File]::WriteAllText($keep, $json, $utf8)
                        Send-Response $response 409 "duplicate batch $part with different content; kept as $(Split-Path $keep -Leaf)"
                    }
                    Write-Output "rejected duplicate part=$part sha=$bodySha"
                    continue
                }

                # 跨批次 URL 去重：同一讲不允许出现在两批里
                $seen = @{}
                foreach ($k in @($received.Keys)) {
                    $pf = Join-Path $outPath ([string]$received[$k].file)
                    if (-not (Test-Path -LiteralPath $pf)) { continue }
                    $parsedRows = ConvertFrom-Json -InputObject ([IO.File]::ReadAllText($pf, $utf8))
                    $rowsToCheck = if ($parsedRows -is [System.Array]) { $parsedRows } else { @($parsedRows) }
                    foreach ($row in $rowsToCheck) {
                        if ($row.url) { $seen[[string]$row.url] = $k }
                    }
                }
                $dupUrl = @($items | Where-Object { $_.url -and $seen.ContainsKey([string]$_.url) } | Select-Object -First 1)
                if ($dupUrl.Count -gt 0) {
                    Send-Response $response 409 "url already received in batch $($seen[[string]$dupUrl[0].url])"
                    Write-Output "rejected duplicate url part=$part"
                    continue
                }

                $target = Join-Path $outPath $name
                $temp = "$target.tmp"
                [IO.File]::WriteAllText($temp, $json, $utf8)
                [IO.File]::Move($temp, $target)
                $received["$part"] = [ordered]@{ file = $name; sha256 = $bodySha; bytes = (Get-Item -LiteralPath $target).Length; rows = $items.Count; at = (Get-Date).ToString('s') }
                Save-State
                Send-Response $response 200 'OK'
                Write-Output "received $name rows=$($items.Count) sha=$($bodySha.Substring(0,12)) total=$($received.Count)/$ExpectedParts"
            }
            catch {
                try { Send-Response $response 400 ('invalid request: ' + $_.Exception.Message) } catch { }
                Write-Warning $_.Exception.Message
            }
        }

        Save-State
        Write-Output "COMPLETE batches=$($received.Count) rows=$((@($received.Values | ForEach-Object { [int]$_.rows }) | Measure-Object -Sum).Sum) out=$outPath"
        exit 0
    }
    finally {
        if ($listener.IsListening) { $listener.Stop() }
        $listener.Close()
    }
}
catch {
    [Console]::Error.WriteLine("ERROR " + $_.Exception.Message)
    exit 2
}