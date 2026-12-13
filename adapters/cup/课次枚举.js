// CUP 适配器 · 片段 A：取课次列表
// 在课程页执行；前置：必须先点一下「录播视频(N)」标签，等列表真的出现再执行。
// 返回 {count, dropped, list:[{rpId, date}]}，按日期升序、同日期去重（同一天多段只留最后一条）。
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