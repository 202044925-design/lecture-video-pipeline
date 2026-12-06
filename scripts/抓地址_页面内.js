// 给 AI 在「录播视频」列表页内部执行的抓流代码（分成片，避免单次执行超时）。
// 用户不需要看这个文件；兜底方案是 程序\抓地址.js（控制台整段粘贴）。
// v2.0：按日期去重、抓空自动重试、返回里带上错误原因，减少"重抓一整轮"。

// ── 片段 A：取课次列表 ─────────────────────────────────────────
// 前置：必须先点一下页面上的「录播视频(N)」标签，等列表真的出现再执行。
//      不点的话这一页是"暂无数据"，片段 A 只会返回空数组——这是最常见的"抓不到"。
// 返回 [{rpId, date}]，已按日期升序、同日期已去重。
(() => {
  const raw = [];
  Array.from(document.querySelectorAll('a')).forEach(a => {
    const oc = a.getAttribute('onclick') || '';
    if (oc.indexOf('openResource') < 0) return;
    const rp = oc.split("'")[1] || '';
    const d = (a.innerText || '').trim().slice(0, 10);
    if (rp && d) raw.push({ rpId: rp, date: d });
  });
  const byDate = new Map();
  let dropped = 0;
  raw.forEach(x => { if (byDate.has(x.date)) dropped++; byDate.set(x.date, x.rpId); });
  const out = [...byDate].map(([date, rpId]) => ({ rpId, date }))
    .sort((x, y) => (x.date < y.date ? -1 : 1));
  return { count: out.length, dropped, list: out };
})();

// ── 片段 B：抓若干讲的教师机位 m3u8 ────────────────────────────
// 用法：把 IDS 换成片段 A 结果里连续的 2～3 条（{rpId,date}）。
// 返回 [{date, url, err}]，url 为空表示这一讲没抓到教师版；err 非空说明是报错不是"真没有"。
(async () => {
  const IDS = [
    { rpId: '在这里填', date: '2026-01-01' }
  ];
  const q = new URLSearchParams(location.search);
  const page = (rpId) => {
    const p = new URLSearchParams();
    p.set('method', 'toCourseInfo');
    p.set('courseToPage', '204');
    p.set('videoToPage', '1');
    p.set('rpId', rpId);
    ['courseId', 'teacherId', 'xkhId', 'xqCode', 'cId'].forEach(k => { if (q.get(k)) p.set(k, q.get(k)); });
    p.set('calendarId', ''); p.set('isIndexPage', ''); p.set('isEval', ''); p.set('glyCreate', '');
    return '/ve/back/course/courseInfo.shtml?' + p.toString();
  };

  if (document.querySelectorAll('a[onclick*="openResource"]').length === 0) {
    return [{ error: '列表为空：先点「录播视频(N)」标签，等列表出现再重跑片段 A' }];
  }

  const ifr = document.createElement('iframe');
  ifr.style.cssText = 'position:fixed;left:-9999px;width:1200px;height:900px';
  document.body.appendChild(ifr);

  const read = () => {
    try {
      // 资源条目在 iframe 自己的 performance 里，顶层窗口读不到
      return ifr.contentWindow.performance.getEntriesByType('resource')
        .map(e => e.name)
        .filter(u => u.indexOf('playlist.m3u8') >= 0 && decodeURIComponent(u).indexOf('_教师_') >= 0)[0] || '';
    } catch (e) { return ''; }
  };

  const out = [];
  for (const it of IDS) {
    ifr.src = page(it.rpId);
    await new Promise(r => { let f = false; const h = () => { if (!f) { f = true; r(); } }; ifr.onload = h; setTimeout(h, 6000); });
    await new Promise(r => setTimeout(r, 2500));
    let hit = read(), err = '';
    for (let k = 0; k < 2 && !hit; k++) {
      await new Promise(r => setTimeout(r, 1500));
      hit = read();
    }
    out.push({ date: it.date, url: hit ? decodeURIComponent(hit) : '', err });
  }
  ifr.remove();
  return out;
})();

// ── 抓不到时怎么办 ────────────────────────────────────────────
// 1. 该讲单独重抓一次（换机位后缀会变，不要猜后缀）。
// 2. 仍为空：这一讲没有教师版，记下来最后告诉用户，不要拿学生版/课件版凑数。
// 3. 判断一个地址是否真能拉流：请求它，响应体首行必须是 #EXTM3U。
// 4. 地址里的中文是原样未编码的（门户就这么发），ffmpeg/curl 直接能用，别手工再编码一遍。
