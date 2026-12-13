# 站点适配器（adapter）· 接口与边界

> v2.11 起，**站点专属**的东西只放在 `adapters\<id>\`；`scripts\` 只做通用流程：流清单 → 下载 → 转写 → 分析。
> 输入永远是两样：**用户给的课程页 URL** + **本地课程名**。不自动搜索网站，不猜站点。

## 一个 adapter 目录里有什么

```
adapters\<id>\
  adapter.json      # 元数据：匹配规则、播放页模板、流过滤串、已知边界
  课次枚举.js        # 页面内执行：从课程页拿到 [{rpId|url, date|label}]
  播放页抓流.js      # 页面内执行：逐讲塞进隐藏 iframe，读 iframe 自己的 performance，按 3 讲成批 POST 回本地接收器
```

`adapter.json` 字段：

| 字段 | 必填 | 说明 |
| --- | --- | --- |
| `id` / `name` | 是 | 适配器标识与人话名称 |
| `match.host` | 是 | 站点主机名；`*` 表示兜底通用适配器 |
| `match.pathPrefix` | 否 | 路径前缀，用于区分同一主机的不同系统 |
| `courseUrlRequired` | 否 | 课程页必须带齐的查询参数，缺了就先报错而不是硬跑 |
| `lectureEnum` / `playCrawl` | 是 | 两个页面内 JS 的文件名 |
| `playPage` | 否 | 播放页模板（路径 + 固定参数），不同站点结构不同 |
| `streamFilter` | 是 | 认可的流特征串（CUP 是 `playlist.m3u8` + `_教师_`） |
| `limits` | 是 | 这个适配器**做不了**什么，必须原样传给用户 |

## 通用流程（与 adapter 无关，不要改）

1. 接收器：`scripts\接收抓流.ps1`，只绑 `127.0.0.1`，校验 Origin / token / 批次号 / JSON。
2. 清单：`scripts\建清单.ps1` → `url,name` 两列 CSV。
3. 判片：`paths.ps1` 的 `Get-LpVideoReport`，媒体时长 ≥ 播放列表时长 × 0.97 才算成片（残片不删）。
4. 下载：`Get-LectureVideo.ps1`（ffmpeg 吃 m3u8 / mpd / mp4 直链）。
5. 转写：`转写.ps1`（兼容 `_中间文件\字幕` 与 `<课程>\字幕`，缓存命中不加载模型）。
6. 合并与进度：`合并考点.ps1`、`progress.ps1`。

## 现有适配器

| id | 站点 | 状态 | 结论 |
| --- | --- | --- | --- |
| `cup` | 中国石油大学（北京）录播门户 `oc.cup.edu.cn:88/ve` | 实测可用 | 课次靠 `openResource(rpId)` 列表；播放页 iframe 的 `performance` 里有 `playlist.m3u8`，含 `_教师_`；直链是 224 字节空壳，必须验 `#EXTM3U`；课程页缺省参数从 `openResource()` 补取，教师流缺失时停止 |
| `generic` | 任意站点 | **未实测**（仅静态自检） | 只在**页面能观察到** `m3u8 / mpd / mp4` 请求时可用；课次与播放页地址需人工确认。批量上传可单次执行；v2.13 仍没有第二个真实站点跑过，不得对外说“跨站已验证” |

## generic 的能力边界（写清楚，别夸大）

能做：用户在某个录播页里能看到明确 HLS（`.m3u8`）/ DASH（`.mpd`）/ MP4 直链；这些地址在页面 `performance` 或 Network 里可见，且不需要额外鉴权头。

不能做：`blob:` 播放（MSE 拼接）、地址带一次性签名或动态 token、需要登录态之外的 Cookie/Referer 校验、DRM（Widevine 等）、纯 JS 解密分片。

判定方法：让用户把播放页地址给我，跑 `scripts\适配器.ps1 -Url <播放页>` 得到 `generic`，再按 `adapters\generic\通用抓流.js` 抓一次；抓到 0 条就是“这个站点不在 generic 覆盖内”，照实说，不要换机位名或猜路径硬试。

## 明确不做

- 不绕登录、不代填账号密码、不破解签名 URL、不碰 DRM。
- 不自动搜索或猜站点（不扫学校列表、不猜 URL 规律）。
- 不承诺“任意网站都能用”：只覆盖能观察到明文 HLS/DASH/MP4 的站点；blob:、加密 MSE、需动态 token 的站点直接说明做不了。
- 不猜时间戳后缀、不穷举机位名（CUP 只有 教师/学生/课件 三路）。

## 新增一个站点

1. 让用户在该站录播页控制台跑 `scripts\探路.js`，看它能不能报出 `可用 · HLS/DASH/直链`。
2. 复制 `adapters\cup\` 为 `adapters\<新id>\`，改 `adapter.json` 的 `match`、`playPage`、`streamFilter`。
3. 改 `课次枚举.js`：把“怎么列出讲次”换成该站的写法（DOM 选择器或接口返回）。
4. 改 `播放页抓流.js`：只改播放页 URL 的拼法；iframe + `performance` 的读法一般不用动。
5. 在 `scripts\适配器.ps1 -List` 里应能看到新 id；用它跑一遍 `-Url <课程页>` 应返回该 id 与所需参数。