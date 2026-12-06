// 校内录播批量取流地址 —— 在「学习资料 → 录播视频」列表页的浏览器控制台里整段粘贴运行。
// 适用：以 openResource(<rpId>) 挂课次、播放器拉 HLS 的校内门户；别的站点见 探路.js
// 作用：自动把所有课次的教师机位 m3u8 地址抓出来，导出 CSV，不需要逐讲 F12。
// v2.0：同一日期只留一条（补录会重复挂同一讲，不去重会多出假课次）；抓空自动重试两次；
//       导出文件名自动带课程名。逻辑没加新功能，只是把"会出错的地方"补齐。

(async () => {
  const PAGE = (rpId) => {
    const q = new URLSearchParams(location.search);
    const keep = ['courseId', 'teacherId', 'xkhId', 'xqCode', 'cId'];
    const p = new URLSearchParams();
    p.set('method', 'toCourseInfo');
    p.set('courseToPage', '204');
    p.set('videoToPage', '1');
    p.set('rpId', rpId);
    keep.forEach(k => { if (q.get(k)) p.set(k, q.get(k)); });
    p.set('calendarId', ''); p.set('isIndexPage', ''); p.set('isEval', ''); p.set('glyCreate', '');
    return '/ve/back/course/courseInfo.shtml?' + p.toString();
  };

  // 一、收集课次：列表页的 openResource() 或播放页下拉框
  const raw = new Map();
  document.querySelectorAll('a[onclick*="openResource"]').forEach(a => {
    const m = (a.getAttribute('onclick') || '').match(/openResource\('([^']+)'/);
    const d = ((a.innerText || '').match(/\d{4}-\d{2}-\d{2}/) || [])[0];
    if (m && d) raw.set(m[1], d);
  });
  document.querySelectorAll('select option[value]').forEach(o => {
    const d = ((o.textContent || '').match(/\d{4}-\d{2}-\d{2}/) || [])[0];
    if (d && /^[0-9A-F]{32}$/i.test(o.value)) raw.set(o.value, d);
  });
  if (!raw.size) { console.warn('没找到课次：请先点一下「录播视频(N)」标签，等列表真的出现再运行'); return; }

  // 同一天挂了两条 rpId（补录/重传）时只保留最后一条，否则讲次编号会整体错位
  const byDate = new Map();
  let dropped = 0;
  for (const [id, date] of raw) { if (byDate.has(date)) dropped++; byDate.set(date, id); }
  if (dropped) console.warn(`同一天出现 ${dropped} 条重复课次，已按日期合并（保留最后一条）`);

  const list = [...byDate].map(([date, id]) => ({ id, date })).sort((a, b) => a.date.localeCompare(b.date));
  console.log(`共 ${list.length} 讲，开始抓取（每讲 3～9 秒）…`);

  // 二、逐个用隐藏 iframe 打开播放页，读它自己发出的 m3u8 请求
  //     注意读的是 ifr.contentWindow.performance —— 顶层窗口看不到 iframe 里的资源
  const ifr = document.createElement('iframe');
  ifr.style.cssText = 'position:fixed;left:-9999px;width:1200px;height:900px';
  document.body.appendChild(ifr);

  const read = () => {
    try {
      return ifr.contentWindow.performance.getEntriesByType('resource')
        .map(e => e.name)
        .filter(u => u.includes('playlist.m3u8') && decodeURIComponent(u).includes('_教师_'))[0] || '';
    } catch (e) { return ''; }
  };

  const out = [];
  for (const it of list) {
    ifr.src = PAGE(it.id);
    await new Promise(r => { let f = false; const h = () => { if (!f) { f = true; r(); } }; ifr.onload = h; setTimeout(h, 6000); });
    await new Promise(r => setTimeout(r, 2500));
    let hit = read();
    for (let k = 0; k < 2 && !hit; k++) {          // 网络慢时播放器还没起播，再给两次机会
      await new Promise(r => setTimeout(r, 1500));
      hit = read();
    }
    out.push({ date: it.date, url: hit ? decodeURIComponent(hit) : '' });
    console.log(`${it.date}  ${hit ? 'OK' : '缺教师版'}`);
  }
  ifr.remove();

  // 三、编号 + 导出
  const rows = out.map((o, i) => ({ name: String(i + 1).padStart(2, '0') + '_' + o.date, url: o.url }));
  const miss = rows.filter(r => !r.url).map(r => r.name);
  // CSV 字段一律加引号并把内部引号翻倍：URL 里出现逗号时不会错列

  const q = (s) => `"${String(s).replace(/"/g, '""')}"`;
  const csv = 'url,name\n' + rows.map(r => `${q(r.url)},${q(r.name)}`).join('\n');
  console.table(rows.map(r => ({ 编号: r.name, 地址: r.url ? '已获取' : '缺失' })));
  console.log(`完成：${rows.length - miss.length}/${rows.length} 讲有地址`);
  if (miss.length) console.warn('缺地址（这几讲重跑一次，仍然空就是没有教师版，不要拿学生版凑数）：', miss.join(', '));

  const course = ((document.title || '').split(/[-—_|]/)[0] || '清单').trim();
  const fname = `${course}_${new Date().toISOString().slice(0, 10)}.csv`;

  // 先试下载；http 页面下 Chrome 会拦 blob 下载，所以无论如何再复制一份到剪贴板
  try {
    const a = document.createElement('a');
    a.href = URL.createObjectURL(new Blob(['\ufeff' + csv], { type: 'text/csv' }));
    a.download = fname;
    a.click();
    console.log(`CSV 已触发下载：${fname}（若被拦截，用下面的剪贴板备份）`);
  } catch (e) {
    console.warn('下载被拦：', e);
  }
  window.__csv = csv;
  try {
    copy(csv);
    console.log(`CSV 同时已复制到剪贴板：存成 清单\\${fname} 即可。`);
  } catch (e) {
    console.warn('copy() 不可用，CSV 在 window.__csv，可右键复制。');
  }
})();
