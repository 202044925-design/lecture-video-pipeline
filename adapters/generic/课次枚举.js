// 通用适配器 · 课次枚举：从当前页/课程页找出可点开的播放页候选
// 做不到的事：不认识站点命名，只能给候选，必须人工确认哪个是「第几讲」。
(() => {
  const seen = new Set();
  const out = [];
  Array.from(document.querySelectorAll('a[href]')).forEach(a => {
    const href = a.href || '';
    if (!/^https?:/.test(href) || seen.has(href)) return;
    const txt = (a.innerText || '').trim().replace(/\s+/g, ' ').slice(0, 40);
    // 只留看起来像“某一讲”的链接：链接文案里有日期或“第 N 讲/讲次”字样
    if (!/\d{4}-\d{2}-\d{2}|第\s*\d+\s*讲|讲次|第\s*\d+\s*次/.test(txt)) return;
    seen.add(href);
    out.push({ label: txt, url: href });
  });
  return {
    count: out.length,
    list: out,
    note: out.length ? '这些是候选播放页，务必人工确认讲次顺序后再抓流' : '本页没找到可识别的讲次链接；请直接给出各讲播放页地址'
  };
})();