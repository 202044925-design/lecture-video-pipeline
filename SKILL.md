---
name: lecture-video-pipeline
description: 校内录播课批量处理流水线（shtml 门户：openResource 入口 + HLS 播放）：抓 m3u8 地址、按讲并行下载成片、faster-whisper 转逐字稿、合并考点文档、生成进度页。当用户要"下载某门课的录播视频""把录播转成文字稿/考点""批量抓视频地址""看下载转写进度"或提到 m3u8、ts 分片、ffmpeg 拉流、whisper 转写、考点合并时使用。只在 Windows + PowerShell 7 + ffmpeg + Python(faster-whisper) 环境执行。
---

# 录播课流水线

当前版本 v2.6。版本号以 `开始使用.bat` 标题行为准，两者应一致。

## 两种用法

- **人用**：双击 `开始使用.bat`。首次先跑 `安装依赖.bat` 和 `首次配置.bat`。
- **AI 用**：直接调 `scripts\*.ps1`，参数见 `references/命令速查.md`。

路径解析顺序：同目录 `config.json` → 环境变量（`LP_VIDEO_ROOT` 等）→ 默认（用户目录下的 `录播课程` / `学习`）。换机器不需要改脚本。

## 换到别的平台先探路

目标站点不是当初适配的那套门户时，先让用户在该站录播页的控制台跑 `scripts/探路.js`（菜单 9 会自动复制到剪贴板）。它只读页面已有信息和浏览器已发出的请求，输出：课次能否批量对上号、播放器类型、实际出现过的 `m3u8/mpd/mp4/flv` 请求、以及一句结论。

- 结论「可用 · HLS」→ 下载环不用动（ffmpeg 直接吃 m3u8），只按 `references/换平台适配.md` 改 `抓地址.js` 的三处：课次枚举、播放页 URL、清单过滤串。
- 结论「可用 · DASH」→ ffmpeg 输入换成 `.mpd`。
- 结论「可用 · 直链」→ 不需要清单，mp4 地址直接进清单跑下载。
- 结论「尚无证据」/「待确认」→ 让用户点开一讲播 5 秒后重跑。
- 只有 blob、或超星/智慧树这类登录态签名流 → 不属于本工具范围，直接说明做不了，不要硬改。

判定依据与请求头改法见 `references/换平台适配.md`。


把一门课从"只有网页"变成"视频 + 逐字稿 + 考点文档"。五步各一个脚本，可单跑也可串跑。

## 目录约定

四个根，全部可用环境变量覆盖，脚本里没有硬编码绝对路径（`scripts/paths.ps1` 是唯一入口）：

| 变量 | 默认 | 内容 |
|---|---|---|
| `LP_VIDEO_ROOT` | `<视频根>` | 一门课一个文件夹，文件 `01_2026-09-08.ts` |
| `LP_STUDY_ROOT` | `<学习根>` | `<课程>\考点\*.md`、`<课程>\_中间文件\{字幕,逐字稿,考点分批,进度.html}` |
| `LP_MANIFEST_DIR` | `<技能根>\清单` | `<课程>_YYYY-MM-DD.csv`，两列 `url,name` |
| `LP_MODEL` / `LP_PYTHON` / `LP_FFMPEG` | 自动探测 | whisper 模型目录、解释器、ffmpeg |

## 0. 先自检

```powershell
pwsh -NoProfile -File scripts/自检.ps1 -NoPause
```

四项 OK 再往下走（清单目录缺失不算错，没清单也能按视频文件名推讲次）。看某门课的实时进度：`scripts/progress.ps1 -Course <课程名> -Once`。任何一步报错，先查 `references/已知坑.md`，别急着改脚本。

## 1. 抓地址（唯一需要浏览器的步骤）

人工路径：浏览器打开 `<门户>/ve` → 进课程 → **先点「录播视频(N)」标签**（不点这页是"暂无数据"）→ 列表出现后把 `scripts/抓地址.js` 整段粘到控制台 → 自动下载 CSV。

自动化路径：读 `scripts/抓地址_页面内.js` 的片段 A / B / C 分片执行（单次执行有超时上限），A 取课次、B 进 iframe 取流、C 汇总。

三条硬规则：

1. m3u8 只出现在**播放页 iframe 自己的 performance** 里，读顶层页面永远是 0 条。
2. 同一天可能出现两条 rpId（补录），必须按日期去重，否则讲次整体错位。
3. 服务器对不存在的路径也返 200，拿到的内容必须验 `#EXTM3U` 开头，否则是空壳。

## 2. 下载

```powershell
# 先认一遍：课程名、讲次数、输出路径对不对
pwsh -NoProfile -File scripts/一键.ps1 -Csv 清单\<课程>_2026-12-04.csv -DryRun

# 真跑（下载 + 转写）
pwsh -NoProfile -File scripts/一键.ps1 -Csv 清单\<课程>_2026-12-04.csv -NoGrab

# 只下载
pwsh -NoProfile -File scripts/跑.ps1 -Step Down -Csv 清单\<课程>.csv -Parallel 4
```

- `-Parallel` 默认 4（1–8）：单流被 CDN 限在约 2.2 MB/s，4 路约 8 MB/s，5 路反而回落到 7。
- 已完整的讲次自动跳过：先认 `_下载完成.json` 里的字节数，没记录就用播放列表时长对账（≥97%），大小阈值仅兜底。
- 视频默认保留，脚本不删原件。
- 长任务用后台作业跑，并把 stdout 落到日志文件，否则终端断开就丢进度。

## 3. 转写

```powershell
pwsh -NoProfile -File scripts/转写.ps1 -Course <课程名> -Prompt "本课的专有名词, 人名, 缩写"
```

- 覆盖率（转写时长 ÷ 媒体时长）≥ 0.9 才算合格；0.9–0.95 只标「偏短」，不重转。
- `status: no-audio` 表示整讲没人声。先换 `_学生_` / `_课件_` 机位测音量，三路都低于 −70 dB 才能断定"录制丢了"，此时不重转、在交付里写明。

- `-Targets 5,6` 补跑指定讲次；逗号是 PowerShell 数组写法，写成 `5 6` 会被当成两个参数。

## 4. 写考点（工具只备「话术」，内容由 AI 写）

```powershell
# 扫逐字稿，按 6 讲一批拼好指令：进剪贴板，同时存 _中间文件\给AI的指令_<日期>.txt
pwsh -NoProfile -File scripts/生成考点指令.ps1 -Course <课程名> -PerBatch 6

# 只出某一段
pwsh -NoProfile -File scripts/生成考点指令.ps1 -Course <课程名> -From 7 -To 12
```

脚本只读逐字稿、只生成文本，**不写任何考点内容**。指令里已经带好：课程名、本批讲次与文件名、每条要求（章节序、`【第 N 讲 · mm:ss】` 位置、重点高亮、例题留步骤、听不清写"待核对"）、产出路径 `_中间文件\考点分批\NN-NN.md`。把指令交给能读文件的 AI，写完再合并。

逐字稿位置兼容两种历史形态：`_中间文件\逐字稿`（新）和课程根下 `逐字稿`（早期课程）。

## 5. 合并考点

```powershell
pwsh -NoProfile -File scripts/合并考点.ps1 -Course <课程名>
```

读 `_中间文件\考点分批\*.md`，按 `_header.md` → `01…NN` → `99-*附录` 排序拼接，自动生成目录，然后校验：讲次标注、`$` 每行成对、与清单对账（无音轨讲次不算缺）。发现疑点打黄字并 `exit 2`，`-AllowMissing` 降级为只警告。

## 6. 进度页

```powershell
pwsh -NoProfile -File scripts/progress.ps1 -Course <课程名>          # 每 15 秒刷新
pwsh -NoProfile -File scripts/progress.ps1 -Course <课程名> -Once    # 只算一次
```

只读文件系统。视频认 `.ts` 和 `.mp4`；没有清单时按 `01_2026-09-08.mp4` 文件名反推讲次。内容哈希没变就不重写页面。末尾会按目录现状给一句「下一步：选哪个菜单」（没逐字稿 → 5；有稿无考点 → 6；有分批稿 → 7；已有正式考点 → 报路径）。

## 交付口径

一门课做完交四样：视频目录、逐字稿目录、考点 md、进度页。**缺讲必须写明原因**（无音轨 / 抓不到 / 下载失败），不许静默略过；报"完成"前先跑一次 `progress.ps1 -Once` 和 `合并考点` 看退出码。

## 改脚本前必读

`.ps1` 一律 **UTF-8 带 BOM**，`.bat` 一律 **GBK + CRLF**。脚本要兼容 Windows PowerShell 5.1（`bat` 里 `where pwsh` 失败会退回 `powershell`），而 5.1 读不带 BOM 的 UTF-8 会按系统 ANSI 解码，中文全乱、`_(教师|学生)_` 这类正则静默失配。改完用 `powershell.exe -File scripts\progress.ps1 -Course <课程名> -Once` 验一遍中文输出。

## 更多

- 全部参数与典型命令：`references/命令速查.md`
- 换机器、装依赖：`references/环境依赖.md`
- 踩过的坑（排查先看这个）：`references/已知坑.md`
