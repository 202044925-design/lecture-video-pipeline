---
name: lecture-video-pipeline
description: Use when 用户要处理校内录播课，包括下载视频、转成逐字稿、整理老师上课讲的知识点与考试信息、查询老师说了要考或不考什么、推测可能考的内容，或查看下载与转写进度；也适用于 m3u8、ffmpeg、whisper、考点合并相关问题。
---

# 录播课流水线

当前版本 v2.18.13。版本号以 `VERSION` 为准；`开始使用.bat` 与本文档必须保持一致。

## 开始前先收集最少信息

向用户收集两项：**学校录播网站入口 URL + 本地课程名**。复用用户已登录的系统 Chrome；若未登录，只请用户在 Chrome 中登录，不索要账号或密码。只有课程名重复、学期不明或讲次数需要核对时，才补问学期或预期讲数。

先在该网站内定位与课程名完全匹配的课程，再检查录播列表、讲数、登录状态和视频/学习输出路径。将识别结果简要报给用户；课程匹配不唯一、列表不完整或输出目录不对时，先澄清再下载。不要自动搜索用户没有提供的网站，也不要猜 URL 规律。

本地课程名在 `scripts\一键.ps1` 中用 `-Course` 显式传入，不从媒体 URL 推断。`scripts\适配器.ps1 -Url "<课程页>"` 用来选择站点适配器，不代表该站点已验证可用。

## 两种用法

- **人用**：双击 `开始使用.bat`。首次先跑 `安装依赖.bat` 和 `首次配置.bat`。
- **AI 用**：直接调 `scripts\*.ps1`，参数见 `references/命令速查.md`。

路径解析顺序：`LP_CONFIG_FILE` 指定的本轮配置文件（未指定时用同目录 `config.json`）→ 环境变量 → 默认 `D:\学习`。视频保存在学习根的同名学科 `初始资料\视频\`；`LP_VIDEO_ROOT` 仅用于识别旧版视频目录。换机器不需要改脚本。

## 换到别的平台先探路

**目标是同一套用户流程适配相近的学校录播门户**：登录 Chrome、给网站入口和课程名，工具定位课程并自动取得讲次清单，然后下载、转写和整理。技术上每种网站仍需一个适配器，负责课程列表、播放页和流地址；通用下载/转写环只接收统一清单。

当前 `cup` 已实测；`generic` 只是明文媒体链接的兜底抓取方式，仍要求逐讲提供播放页，**不等于其他网站可直接自动批量获取**。新学校首次使用时，先用已登录 Chrome 探查页面和网络请求；若结构相近，补一个站点适配器并在该站真实验证，之后同平台课程复用。探查失败、需要动态签名/DRM，或列表无法稳定识别时，明确报告卡点，不要说成已支持。接口说明与新增站点步骤见 `adapters\README.md`。

目标站点不是已验证的适配器时，用用户已登录的 Chrome 探查课程页和一讲播放页，读取页面已有信息与浏览器已经发出的请求，判断课次列表、播放器类型及 `m3u8/mpd/mp4/flv` 请求。不要要求用户复制控制台脚本作为常规流程；需要用户操作时只限登录、播放一讲或解决页面验证码，并说明原因。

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
| `LP_VIDEO_ROOT` | 旧视频根 | 只用于发现旧版视频并迁入新位置 |
| `LP_STUDY_ROOT` | `<学习根>` | `<课程>\AI生成资料\<课程>_课堂重点.md`、`<课程>\过程文件\录播处理\{字幕,逐字稿,考点分批,进度.html}` |
| `LP_MANIFEST_DIR` | `<技能根>\清单` | 浏览器下载清单的旧版/临时导入入口；正式清单保存到 `<课程>\初始资料\抓流清单\` |
| `LP_MODEL` / `LP_PYTHON` / `LP_FFMPEG` | 自动探测 | whisper 模型目录、解释器、ffmpeg |

课程目录外层是 `PPT\`、`题目\`、`AI生成资料\`。原视频和抓流 CSV 分别放 `初始资料\视频\`、`初始资料\抓流清单\`；字幕、逐字稿、分讲稿和进度放 `过程文件\录播处理\`。正式课堂重点为 `AI生成资料\<课程>_课堂重点.md`；第二工具的正式 PDF 在 `AI生成资料\考试包\`。用户另行整理的口述重点如存在，可放 `AI生成资料\口述重点\`；第一工具不创建空目录。清理脚本先列出目标并二次确认，只清过程文件。

## 0. 先自检

```powershell
pwsh -NoProfile -File scripts/自检.ps1 -NoPause
```

四项 OK 再往下走（清单目录缺失不算错，没清单也能按视频文件名推讲次）。看某门课的实时进度：`scripts/progress.ps1 -Course <课程名> -Once`。任何一步报错，先查 `references/已知坑.md`，别急着改脚本。

## 1. 抓地址（唯一需要浏览器的步骤）

人工路径：在浏览器打开 `<门户>/ve` → 进课程 → **先点「录播视频(N)」标签**（不点这页是"暂无数据"）→ 列表出现后按 `scripts/抓地址.js` 的说明操作；若 Chrome 多文件下载弹窗反复阻断，改用下述本地回传，不要循环点击授权或改用剪贴板。

自动化路径：复用用户已登录的**系统 Google Chrome** 当前课程标签，不要换内置浏览器或新开登录页。先在 D 盘 ASCII 临时目录启动 `scripts/接收抓流.ps1`：随机生成 32 位十六进制 token，端口默认 8766，`ExpectedParts = [math]::Ceiling(讲数 / 3)`，`AllowedOrigin` 传当前页面的 `location.origin`，`-TimeoutSeconds` 可配（默认 900，范围 10–86400）。接收器只绑定 `127.0.0.1`，只接受该 origin、该 token、编号范围内的 POST JSON 批次，限制每批 1 MB；每收一批就落盘并更新 `_接收状态.json`（含 sha256），超时不丢数据。

启动示例（将课程讲数和 origin 换成当前页实际值）：

```powershell
$tool = (Get-Location).Path  # 先进入本工具根目录
$run = 'D:\temp\lecture_grab_20261210_140000'
New-Item -ItemType Directory -Path $run -Force | Out-Null
$token = [guid]::NewGuid().ToString('N')
$parts = [int][math]::Ceiling(21 / 3)
$recv = Start-Process -FilePath 'pwsh.exe' -WorkingDirectory $tool -WindowStyle Hidden -PassThru `
  -ArgumentList @('-NoProfile','-File','scripts\接收抓流.ps1','-OutDir',$run,'-Token',$token,'-ExpectedParts',[string]$parts,'-AllowedOrigin','http://oc.cup.edu.cn:88','-Port','8766') `
  -RedirectStandardOutput (Join-Path $run 'recv.out') -RedirectStandardError (Join-Path $run 'recv.err')
```

确认 `recv.out` 出现 `READY` 后再运行片段 B。接收器退出码含义：**0** 全部批次收齐；**3** 超时或缺批（已收批次与 `_接收状态.json` 全部保留，用同一 `-OutDir`/`-Token` 重跑即断点续传，输出 `RESUME … missing=…`，只补缺批）；**2** 致命错误（如目录属于另一个 token、ExpectedParts 不一致），此时换目录或换回原 token，不覆盖已有数据。重复批次会被拒（409）：内容相同提示 duplicate，内容不同另存 `batch_NN_conflict_<时间>.json` 留证，原文件不改；跨批次出现同一 URL 也直接拒收。只看进度用 `-StatusOnly`。

然后运行适配器页面脚本。CUP：先运行 `adapters/cup/课次枚举.js` 读取课次数，按 `ceil(讲数 / 3)` 启动接收器；再把 `adapters/cup/播放页抓流.js` 中的端口与 token 填好，在同一个课程页控制台**只执行一次**。脚本会自动枚举完整列表、逐讲抓流、每 3 讲组成一批并顺序回传；网络失败会按同一批次内容重试，接收器已收下但回执丢失时会识别相同内容的 409，不重复写入。通用适配器仍需提供每讲播放页地址，但会用相同的批次与重试机制。执行返回后必须检查接收器退出码为 0、批次文件数正确，再用 `scripts\合并抓流.ps1 -Dir <grab目录>` 合成 `merged.json`（按日期排序、去重、报空 URL），运行 `建清单.ps1` 生成 CSV。CSV 讲数必须与页面一致，并逐条验证流响应首行为 `#EXTM3U`；确认成功后再进入下载步骤。

Windows PowerShell 5.1 的 ConvertFrom-Json 可能把 JSON 数组作为单个数组对象输出；接收、恢复、去重、批次合并和 CSV 清单生成必须先判断解析结果是否为数组，再逐条处理，避免三条记录被误当成一条。

为系统 Chrome 自动注入 CUP 脚本，可使用 `powershell.exe -NoProfile -ExecutionPolicy Bypass -File scripts\注入CUP抓流.ps1 -ScriptPath <已填端口与token的JS文件> -ExpectedOrigin <课程页origin> -Execute`。注入器核对当前地址栏 origin 与已打开的 DevTools Console；缺少 Console、页面源不匹配或匹配到多个标签时停止。执行时先整体替换 Console 当前输入，再发送 Enter，避免旧输入残留拼接。 若输入元素没有可点击点，先用 ScrollItemPattern 滚入可视区并重试，再尝试 AutomationElement.SetFocus；只有确认焦点属于 Console 输入框后才继续。此脚本只操作已打开的系统 Chrome，不开新浏览器、不登录。

三条硬规则：

1. m3u8 只出现在**播放页 iframe 自己的 performance** 里，读顶层页面永远是 0 条。
2. 同一天可能出现两条 rpId（补录），必须按日期去重，否则讲次整体错位。
3. 服务器对不存在的路径也返 200，拿到的内容必须验 `#EXTM3U` 开头，否则是空壳。

## 2. 下载

```powershell
# 先认一遍：课程名、讲次数、输出路径对不对
pwsh -NoProfile -File scripts/一键.ps1 -Csv "<学习根>\<课程>\初始资料\抓流清单\<课程>_2026-12-04.csv" -Course "<本地课程名>" -DryRun -NoPause

# 真跑（下载 + 转写）
pwsh -NoProfile -File scripts/一键.ps1 -Csv "<学习根>\<课程>\初始资料\抓流清单\<课程>_2026-12-04.csv" -Course "<本地课程名>" -NoGrab -NoPause

# 只下载
pwsh -NoProfile -File scripts/跑.ps1 -Step Down -Csv "<学习根>\<课程>\初始资料\抓流清单\<课程>.csv" -Parallel 4 -Yes -NoPause
```

非交互下载必须同时传 `-Yes -NoPause`；只传 `-NoPause` 会立即报错，不等待输入。转写会先检查字幕：全部目标都已有合格 JSON（含 `no-audio`）时跳过模型加载；确需转写时，模型缓存默认放在 `<学习根>\_模型\huggingface`，可用环境变量 `LP_HF_HOME` 覆盖。

- `-Parallel` 默认 4（1–8）：单流被 CDN 限在约 2.2 MB/s，4 路约 8 MB/s，5 路反而回落到 7。
- **判片唯一口径**：媒体时长 ≥ 播放列表时长 × 0.97 才算成片（`Get-LpVideoReport`，下载 / 转写 / 进度三处共用）。达不到的是残片：不算成片、不额外算一讲、不进转写输入，**改名保留不删除**（`NN_日期_残片_HHmmss.ext`）。`_下载完成.json` 仅作辅助记录，缺失不再导致整门重下。
- 视频默认保留，脚本不删原件。
- 长任务用后台作业跑，并把 stdout 落到日志文件，否则终端断开就丢进度。

## 3. 转写

```powershell
pwsh -NoProfile -Command ". .\scripts\paths.ps1; & .\scripts\转写.ps1 -InDir (Get-LpVideoDir '<课程名>') -Course '<课程名>' -Yes -NoPause -Prompt '本课的专有名词、人名、缩写'"
```

非交互运行必须显式传入 `-InDir`（视频目录的绝对路径），同时使用 `-Yes -NoPause`；先检查该目录存在且包含本课程视频。`-NoPause` 缺少 `-InDir` 时脚本应立即报错，不允许等待键盘输入。

- 字幕来源两种形态都认：标准 `过程文件\录播处理\字幕` 与历史 `<课程>\字幕`。标准目录有有效 JSON 就用它；没有就回落读历史 JSON，并复制进标准目录（只增不删），逐字稿统一导出到 `过程文件\录播处理\逐字稿`。命中缓存时打印 `no pending transcripts; model not loaded.`，不加载模型、不联网。
- 覆盖率（转写时长 ÷ 媒体时长）≥ 0.9 才算合格；0.9–0.95 只标「偏短」，不重转。
- `status: no-audio` 表示整讲没人声。先换 `_学生_` / `_课件_` 机位测音量，三路都低于 −70 dB 才能断定"录制丢了"，此时不重转、在交付里写明。

- `-Targets 5,6` 补跑指定讲次；逗号是 PowerShell 数组写法，写成 `5 6` 会被当成两个参数。

## 4. 逐讲整理课堂信息（AI 执行）

```powershell
# AI 启动本 skill 后自行读取逐字稿，默认一讲一批；脚本也可生成逐讲指令供核对
pwsh -NoProfile -File scripts/生成考点指令.ps1 -Course <课程名> -PerBatch 1 -NoClip -NoPause

# 只出某一段
pwsh -NoProfile -File scripts/生成考点指令.ps1 -Course <课程名> -From 7 -To 12
```

每个单讲任务先运行 `scripts\生成考点指令.ps1 -Course <课程名> -From N -To N -NoClip -NoPause`，使用脚本输出的逐字稿实际路径；不得自行拼接或猜 TXT 文件名（文件名可能含 `_逐字稿` 后缀）。脚本只生成指令，不写考点。**执行本 skill 的 AI 继续完成分析**：每次提交的分析任务只处理 1 份逐字稿；完整读取后立即写入并核验 `过程文件\录播处理\考点分批\NN-NN.md` 非空，再报告本讲结果后提交下一讲。任务中断或卡住时保留已完成文件，只续跑缺少的讲次，不覆盖已有分批稿。不得把多讲或全课逐字稿一次性塞入单个长任务。不要让用户逐批复制指令，也不要反复把全课逐字稿送入模型。

每讲收录老师讲的知识点、例题与步骤、易错点、复习建议，以及要考、不考、题型、分值等考试信息。每条写“内容｜类别｜逐字稿原话｜【第 N 讲 · mm:ss】”。考试结论必须区分 **【老师明确说明】**、有课堂依据的 **【可能考·推测】** 和 **【待核对】**；分类标签只允许这三种，来源定位只允许 **【第 N 讲 · mm:ss】**，禁止其他中文方括号标签。课件出现过不等于可能考。原话按逐字稿原样引用，术语纠正放在引文外，不能悄悄改引文。

只有遇到“这个要考”等指代不明，或转写的术语、数字可疑，才查看该时间点附近的视频片段；没有办法查看或看完仍不清楚，就标待核对，不猜。视频默认在 `<学习根>\<课程名>\初始资料\视频\`，按文件名前缀的讲次号找对应 `.ts` 或 `.mp4`；无需从头看每个视频。每讲保存前核对引文和时间戳。

全部分批稿写完后，**只读分批稿**生成 `过程文件\录播处理\考点分批\_header.md`：用 `# <课程名> · 考点与课堂信息` 作标题、`# 一、全课考试信息总览` 作索引标题，列出“老师明确说明”和“可能考·推测”的简短索引，每项带原话出处，待核对项单列；末尾写 `# 二、逐讲记录`。随后按第 5 节合并，不为汇总重读全课逐字稿。

逐字稿位置兼容两种历史形态：`过程文件\录播处理\逐字稿`（新）和课程根下 `逐字稿`（早期课程）。

### 完整重跑与续跑

用户要求重新完整运行时，为本次运行指定独立的学习目录与清单目录；本机已有 `config.json` 时用 `LP_CONFIG_FILE` 指向本轮单独配置。转写完成后，先运行 `scripts/生成考点指令.ps1 -Course <课程名> -PerBatch 1 -NewRun -NoClip -NoPause`，记录本轮起点和逐字稿哈希。随后逐讲重新读取逐字稿并生成 `NN-NN.md`、`_header.md`。合并脚本会拒绝缺讲、早于本轮起点的稿件或已变化的逐字稿。禁止复制旧轮的分讲稿或正式稿来填满进度。只有同一次运行中断后，才按已落盘的本轮文件续跑缺讲；续跑生成单讲指令时不加 `-NewRun`。无法调用 AI 逐讲分析时，如实报告语义阶段未完成，不能把缓存合并当作完整运行。

## 5. 合并考点

```powershell
pwsh -NoProfile -File scripts/合并考点.ps1 -Course <课程名>
```

读 `过程文件\录播处理\考点分批\*.md`，按 `_header.md` → `01…NN` → `99-*附录` 排序拼接，自动生成目录，然后校验：讲次标注、`$` 每行成对、与清单对账（无音轨讲次不算缺）。分类标签越出白名单时在写入前中止，并报告分批稿文件名与行号；讲次缺漏等结构问题打黄字并 `exit 2`，`-AllowMissing` 降级为只警告。若存在缺讲或待核对项，交付时明示，不把合并成功说成内容已核实。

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
