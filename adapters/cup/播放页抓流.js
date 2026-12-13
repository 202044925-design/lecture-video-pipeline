// CUP 适配器 · 单次执行：自动枚举当前课程的录播，并按 3 讲一批回传。
// 前置：已登录系统 Chrome 打开 CUP 课程页，并先点「录播视频(N)」让列表加载。
// 接收器 ExpectedParts = ceil(课次数 / 3)。执行一次即可抓取并回传全部批次。
(async () => {
  const RECEIVER = 'http://127.0.0.1:8766';
  const TOKEN = '填32位随机十六进制token';
  const BATCH_SIZE = 3;

  const raw = [];
  Array.from(document.querySelectorAll('a[onclick*="openResource"]')).forEach(a => {
    const oc = a.getAttribute('onclick') || '';
    const match = oc.match(/openResource\s*\(\s*['"]([^'"]+)['"]/);
    const rpId = match ? match[1] : (oc.split("'")[1] || '');
    const date = (a.innerText || '').trim().slice(0, 10);
    if (rpId && /^\d{4}-\d{2}-\d{2}$/.test(date)) raw.push({ rpId, date });
  });

  // 同一天有多个补录条目时保留页面最后一个；按日期排序保持讲次稳定。
  const byDate = new Map();
  raw.forEach(x => byDate.set(x.date, x.rpId));
  const IDS = [...byDate].map(([date, rpId]) => ({ rpId, date }))
    .sort((a, b) => a.date.localeCompare(b.date));
  if (!IDS.length) {
    return { ok: false, error: '未发现录播课次；先点「录播视频(N)」标签，确认列表出现后再执行。' };
  }

  const q = new URLSearchParams(location.search);
  const openResourceSource = typeof openResource === 'function' ? openResource.toString() : '';
  const fromOpenResource = key => {
    const match = openResourceSource.match(new RegExp("\\b" + key + "\\s*=\\s*[\"']([^\"']*)[\"']"));
    return match ? match[1] : '';
  };
  const page = rpId => {
    const p = new URLSearchParams();
    p.set('method', 'toCourseInfo');
    p.set('courseToPage', q.get('courseToPage') || fromOpenResource('courseToPage') || '204');
    p.set('videoToPage', '1');
    p.set('rpId', rpId);
    ['courseId', 'teacherId', 'xkhId', 'xqCode', 'cId'].forEach(k => {
      const value = q.get(k) || fromOpenResource(k);
      if (value) p.set(k, value);
    });
    p.set('calendarId', '');
    p.set('isIndexPage', '');
    p.set('isEval', '');
    p.set('glyCreate', '');
    return location.origin + '/ve/back/course/courseInfo.shtml?' + p.toString();
  };

  const delay = ms => new Promise(resolve => setTimeout(resolve, ms));
  const postBatch = async (part, rows) => {
    const body = JSON.stringify(rows);
    let lastError;
    for (let attempt = 1; attempt <= 4; attempt++) {
      try {
        const response = await fetch(RECEIVER + '/' + TOKEN + '/' + part, {
          method: 'POST',
          mode: 'cors',
          headers: { 'Content-Type': 'text/plain' },
          body
        });
        const message = await response.text();
        if (response.ok || (response.status === 409 && /identical/i.test(message))) {
          return { part, rows: rows.length, duplicateAcknowledged: response.status === 409 };
        }
        if (response.status < 500 && response.status !== 429) {
          throw new Error('接收器拒绝 batch_' + part + ': HTTP ' + response.status + ' ' + message);
        }
        lastError = new Error('接收器暂时不可用: HTTP ' + response.status);
      } catch (error) {
        lastError = error;
      }
      if (attempt < 4) await delay(Math.min(1000 * (2 ** (attempt - 1)), 8000));
    }
    throw new Error('batch_' + part + ' 回传失败；已成功批次会保留，可用同目录和 token 续传。原因: ' + lastError);
  };

  const ifr = document.createElement('iframe');
  ifr.style.cssText = 'position:fixed;left:-9999px;width:1200px;height:900px';
  document.body.appendChild(ifr);
  const read = () => {
    try {
      return ifr.contentWindow.performance.getEntriesByType('resource')
        .map(e => e.name)
        .filter(u => u.indexOf('playlist.m3u8') >= 0 && decodeURIComponent(u).indexOf('_教师_') >= 0)[0] || '';
    } catch (_) { return ''; }
  };

  const rows = [];
  const receipts = [];
  let uploaded = 0;
  try {
    for (const item of IDS) {
      ifr.src = page(item.rpId);
      await new Promise(resolve => {
        let done = false;
        const finish = () => { if (!done) { done = true; resolve(); } };
        ifr.onload = finish;
        setTimeout(finish, 6000);
      });
      await delay(2500);
      const pageText = ifr.contentDocument?.body?.innerText || '';
      if (/会话结束|没有这个权限|请退出系统重新登录/.test(pageText)) {
        throw new Error('CUP 登录状态已失效或课程页无权限；请在系统 Chrome 重新登录后重跑。');
      }
      let hit = read();
      for (let retry = 0; retry < 2 && !hit; retry++) {
        await delay(1500);
        hit = read();
      }
      if (!hit) {
        throw new Error('第 ' + item.date + ' 讲未发现教师机位 m3u8；停止本轮，避免生成空地址清单。');
      }
      rows.push({ date: item.date, url: decodeURIComponent(hit) });

      // 尽早落盘，后续讲次或浏览器出错时最多重做当前 1～3 讲。
      if (rows.length - uploaded >= BATCH_SIZE || rows.length === IDS.length) {
        const part = receipts.length + 1;
        receipts.push(await postBatch(part, rows.slice(uploaded, rows.length)));
        uploaded = rows.length;
        console.info('CUP batch saved', { part, uploaded, total: IDS.length });
      }
    }
  } finally {
    ifr.remove();
  }

  const result = {
    ok: true,
    lessons: IDS.length,
    rows: rows.length,
    batches: receipts.length,
    empty: rows.filter(x => !x.url).length,
    receipts
  };
  console.info('CUP grab complete', result);
  return result;
})();
