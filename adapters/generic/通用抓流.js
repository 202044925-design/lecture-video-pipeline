// 通用适配器 · 单次执行：IDS 填入用户提供的各讲播放页 URL。
// 前置：浏览器已打开这些页面可访问的同一站点；接收器 ExpectedParts = ceil(IDS 数 / 3)。
// 只支持页面 performance 可见的明文 HLS / DASH / MP4；不会绕过登录、签名或 DRM。
(async () => {
  const IDS = [
    { label: '第01讲', url: '' }
  ];
  const RECEIVER = 'http://127.0.0.1:8766';
  const TOKEN = '填32位随机十六进制token';
  const BATCH_SIZE = 3;
  const PAT = /\.m3u8|\.mpd|\.mp4/i;

  if (!IDS.length || IDS.some(x => !x.url)) {
    return { ok: false, error: '请先填入所有可访问的播放页 URL，并确认日期/讲次顺序。' };
  }

  const ifr = document.createElement('iframe');
  ifr.style.cssText = 'position:fixed;left:-9999px;width:1200px;height:900px';
  document.body.appendChild(ifr);
  const delay = ms => new Promise(resolve => setTimeout(resolve, ms));
  const read = () => {
    try {
      return ifr.contentWindow.performance.getEntriesByType('resource')
        .map(e => e.name).filter(u => PAT.test(u))[0] || '';
    } catch (_) { return ''; }
  };
  const rows = [];

  try {
    for (const item of IDS) {
      ifr.src = item.url;
      await new Promise(resolve => {
        let done = false;
        const finish = () => { if (!done) { done = true; resolve(); } };
        ifr.onload = finish;
        setTimeout(finish, 8000);
      });
      await delay(4000);
      let hit = read();
      for (let retry = 0; retry < 2 && !hit; retry++) {
        await delay(2000);
        hit = read();
      }
      rows.push({ date: item.label, url: hit || '' });
    }
  } finally {
    ifr.remove();
  }

  const postBatch = async (part, batch) => {
    const body = JSON.stringify(batch);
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
          return { part, rows: batch.length, duplicateAcknowledged: response.status === 409 };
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

  const receipts = [];
  for (let i = 0; i < rows.length; i += BATCH_SIZE) {
    receipts.push(await postBatch(Math.floor(i / BATCH_SIZE) + 1, rows.slice(i, i + BATCH_SIZE)));
  }
  const result = {
    ok: true,
    lessons: IDS.length,
    rows: rows.length,
    batches: receipts.length,
    empty: rows.filter(x => !x.url).length,
    receipts
  };
  console.info('Generic grab complete', result);
  return result;
})();