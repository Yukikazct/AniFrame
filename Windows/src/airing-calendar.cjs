'use strict';

// API timestamps are seconds. All times passed to the renderer are milliseconds.
function parseWeek(data, cover, now = Date.now(), timeZone = undefined) {
  const fmt = new Intl.DateTimeFormat('en-GB', {
    timeZone, year: 'numeric', month: '2-digit', day: '2-digit',
    hourCycle: 'h23', hour: '2-digit', minute: '2-digit'
  });
  function local(ms) {
    const { year, month, day, hour, minute } = Object.fromEntries(fmt.formatToParts(ms).map(p => [p.type, p.value]));
    return { id: year + '-' + month + '-' + day, time: hour + ':' + minute };
  }
  const groups = new Map(), seen = new Set(), today = local(now).id;
  function bucket(id) {
    if (!groups.has(id)) groups.set(id, []);
    return groups.get(id);
  }
  for (const day of Array.isArray(data) ? data : []) {
    const start = day?.date_ts;
    if (!Number.isSafeInteger(start) || start <= 0 || start >= 64092211200 || !Array.isArray(day.episodes)) continue;
    // API days start in Shanghai. Seed even empty days via local noon, then
    // move individual events across day boundaries using the actual instant.
    const fallback = local((start + 43200) * 1000).id;
    bucket(fallback);
    for (const row of day.episodes) {
      const sid = row?.season_id;
      if (!Number.isSafeInteger(sid) || sid <= 0 || typeof row.title !== 'string' || !row.title.trim()) continue;
      const ep = row.episode_id;
      const note = typeof row.pub_index === 'string' ? row.pub_index.trim().replace(/^即将更新\s*/, '') : '';
      const id = sid + ':' + (Number.isSafeInteger(ep) && ep > 0 ? ep : start + ':' + note);
      if (seen.has(id)) continue;
      seen.add(id);
      const stamp = row.pub_ts;
      const validTime = typeof row.pub_time !== 'string' || /^(?:[01]?\d|2[0-3]):[0-5]?\d(?::[0-5]?\d)?$/.test(row.pub_time);
      const date = validTime && Number.isSafeInteger(stamp) && stamp >= start && stamp < start + 86400 ? stamp * 1000 : null;
      const slot = date ? local(date) : {id: fallback, time: ''};
      const card = { sid, title: row.title.trim(), cover: cover(row.cover), wide: cover(row.ep_cover), subtitle: slot.time, note };
      bucket(slot.id).push({ id, card, date, time: slot.time, note, published: row.published === 1, delayed: row.delay === 1 });
    }
  }
  if (!groups.size) throw new Error('未能读取每周放送，请稍后重试');
  return [...groups.keys()].sort().map(id => ({
    id, date: id.slice(5), weekday: new Date(id).getUTCDay() || 7, today: id === today,
    items: groups.get(id).sort((a,b) => (a.date ?? Infinity) - (b.date ?? Infinity))
  }));
}
module.exports = { parseWeek };
