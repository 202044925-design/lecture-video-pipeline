// 探路.js · 判断这套工具能不能用在你那个录播平台
// 用法：打开录播站点，进入某门课的「视频列表页」或「任意一讲的播放页」，
//       按 F12 → Console，整段粘贴，回车。
// 只读本页已有信息和浏览器自己发出的请求，不提交数据、不访问外部地址。
// v1.0
(async () => {
  const rows = [];
  const lines = [];
  const add = (k, v, ok) => rows.push({ 检测项: k, 结果: v, 判定: ok });
  const P = (s) => lines.push(s);
  const short = (u, n) => { u = String(u || ''); return u.length > (n || 100) ? u.slice(0, n || 100) + '…' : u; };
  const uniq = (a) => a.filter((u, i) => a.indexOf(u) === i);

  console.log('%c探路 · 录播平台适用性自检', 'color:#0af;font-weight:bold;font-size:14px');

  // ── 1. 这是哪一页 ─────────────────────────────
  const host = location.host;
  P('探路报告 · ' + new Date().toLocaleString());
  P('站点：' + host);
  P('标题：' + (document.title || '(无标题)'));

  // ── 2. 课次能不能对上号（列表页要用这个批量抓）──
  const objs = [].slice.call(document.querySelectorAll('a[onclick*="openResource"]'));
  const opts = [].slice.call(document.querySelectorAll('option[value]'));
  const ids32 = opts.filter((o) => /^[0-9A-F]{32}$/i.test(o.value));
  const hrefIds = [].slice.call(document.querySelectorAll('a[href*="rpId="]'));
  const dataIds = [].slice.call(document.querySelectorAll('[data-id],[data-rpid],[data-resourceid]'));
  const enumN = Math.max(objs.length, ids32.length, hrefIds.length, dataIds.length);
  add('课次链接',
    'openResource=' + objs.length + ' · 32位ID下拉=' + ids32.length + ' · rpId链接=' + hrefIds.length + ' · data-id=' + dataIds.length,
    enumN > 0 ? '✅ 能批量抓' : '❌ 对不上号');

  // ── 3. 播放器是什么 ──────────────────────────
  const vids = [].slice.call(document.querySelectorAll('video'));
  const srcs = vids.map((v) => v.currentSrc || v.src || '').filter(Boolean);
  const blobN = srcs.filter((s) => s.indexOf('blob:') === 0).length;
  const libs = ['Hls', 'dashjs', 'DPlayer', 'Aliplayer', 'Player', 'jwplayer', 'videojs', 'flvjs', 'ckplayer']
    .filter((k) => typeof window[k] !== 'undefined');
  add('video 标签', vids.length + ' 个' + (blobN ? '（' + blobN + ' 个走 blob: 分片）' : ''), vids.length ? '—' : '—');
  add('播放器库', libs.length ? libs.join(' / ') : '未识别（自研或已压缩）', '—');

  // ── 4. 浏览器实际发出过什么（最关键）─────────
  const res = performance.getEntriesByType('resource').map((e) => e.name);
  const pick = (re) => res.filter((u) => re.test(u));
  const m3u8 = uniq(pick(/\.m3u8(\?|#|$)/i));
  const mpd = uniq(pick(/\.mpd(\?|#|$)/i));
  const mp4 = uniq(pick(/\.mp4(\?|#|$)/i));
  const flv = uniq(pick(/\.flv(\?|#|$)/i));
  const ts = pick(/\.ts(\?|#|$)/i);
  const m4s = pick(/\.m4s(\?|#|$)/i);
  const hostsOf = (arr) => {
    const s = {};
    arr.forEach((u) => { try { s[new URL(u).host] = 1; } catch (e) {} });
    return Object.keys(s);
  };

  add('m3u8 请求', m3u8.length + ' 条', m3u8.length ? '✅ HLS 可下' : '—');
  add('mpd 请求', mpd.length + ' 条', mpd.length ? '✅ DASH 可下' : '—');
  add('mp4 直链', mp4.length + ' 条', mp4.length ? '✅ 直接可下' : '—');
  add('flv 请求', flv.length + ' 条', flv.length ? '⚠️ 要另处理' : '—');
  add('ts / m4s 分片', ts.length + ' / ' + m4s.length + ' 条', (ts.length || m4s.length) ? '✅ 分片可见' : '—');
  add('媒体主机', hostsOf([].concat(m3u8, mpd, mp4)).join(' , ') || '无', '—');

  // 清单地址里带了哪些参数（只列键名，不显示值）
  const qk = {};
  [].concat(m3u8, mpd, mp4).forEach((u) => {
    try { new URL(u).searchParams.forEach((v, k) => { qk[k] = 1; }); } catch (e) {}
  });
  const qkeys = Object.keys(qk);
  add('地址参数', qkeys.length ? qkeys.join(', ') : '无（裸地址）', qkeys.length ? '⚠️ 可能短时有效' : '✅');

  // ── 5. 结论 ─────────────────────────────────
  let verdict = '';
  let todo = '';
  if (m3u8.length) {
    verdict = '可用 · HLS';
    todo = '下载这半段不用改（ffmpeg 直接吃 m3u8）。要改的只有抓地址：把 抓地址.js 里「课次怎么枚举」「播放页地址怎么拼」「怎么认出这条 m3u8」三处换成这个站的写法。';
  } else if (mpd.length) {
    verdict = '可用 · DASH';
    todo = '把下载输入从 .m3u8 换成 .mpd 即可（ffmpeg 同样支持），其余不变。';
  } else if (mp4.length) {
    verdict = '可用 · 直链';
    todo = '更省事：不需要 m3u8，把 mp4 地址填进清单直接下载。';
  } else if (blobN) {
    verdict = '待确认 · 播放器在分片播放，但没抓到清单';
    todo = '点一下播放、等 5 秒，再运行一次本脚本；或者到「视频列表页」运行，看「课次链接」那行。';
  } else {
    verdict = '尚无证据';
    todo = '先点开任意一讲播放 5 秒再运行本脚本；或在视频列表页运行，看「课次链接」那行。';
  }
  if (qkeys.length) {
    todo += ' 地址带参数（' + qkeys.slice(0, 6).join(', ') + '），若有 token/sign 之类，尽快下，别攒。';
  }

  // ── 6. 输出 ─────────────────────────────────
  if (m3u8.length) console.log('m3u8 样本：' + short(m3u8[0], 140));
  else if (mpd.length) console.log('mpd 样本：' + short(mpd[0], 140));
  else if (mp4.length) console.log('mp4 样本：' + short(mp4[0], 140));

  console.table(rows);
  P('');
  P('结论：' + verdict);
  P('下一步：' + todo);
  P('');
  P('再做一步人工验证（10 秒）：把上面那条地址粘到「无痕窗口」打开——');
  P('  能播放或能下载 → 链接免鉴权，ffmpeg 拉得动；');
  P('  提示登录或 403 → 需要带 cookie / Referer，下载脚本要加请求头（改 1 行）。');
  lines.forEach((s) => console.log(s));

  const text = lines.join('\n') + '\n\n' + rows.map((r) => r.检测项 + '：' + r.结果 + ' ' + r.判定).join('\n');
  try {
    copy(text);
    console.log('%c报告已复制到剪贴板，可直接发人。', 'color:#0a0');
  } catch (e) {
    window.__探路报告 = text;
    console.log('copy() 不可用，报告在 window.__探路报告，可右键复制。');
  }
  return verdict;
})();
