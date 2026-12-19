// Shared with offline regression tests. Keep episode identity independent of list order.
export function clock(t) {
  const n = Number.isFinite(t) && t >= 0 ? Math.floor(t) : 0;
  const two = n => String(n).padStart(2, '0');
  return (n >= 3600 ? Math.floor(n / 3600) + ':' : '') +
    two(Math.floor(n / 60) % 60) + ':' + two(n % 60);
}

export const isLocal = source => /^(file|link):/.test(source.id);

function special(ep) {
  const name = ep.name.split(' · ')[0];
  if (/国语|普通话/.test(name)) return '国语';
  if (name.includes('粤语')) return '粤语';
  if (/日语|原声|中字/.test(name)) return '原声';
  return name.replace(/\s/g, '').toLowerCase();
}

export function indexSources(sources) {
  const indexes = sources.map(source => {
    const ids = new Map(), labels = new Map();
    const exact = isLocal(source) || source.category === '公开视频';
    source.episodes.forEach((ep, i) => {
      ids.set(ep.id, i);
      const key = ep.number ?? special(ep);
      if (!labels.has(key)) labels.set(key, []);
      labels.get(key).push(i);
    });
    return {ids, labels, exact};
  });

  // Never let "1.5" or a language variant silently turn into episode one.
  function match(si, ep) {
    const {ids, labels, exact} = indexes[si];
    const episodes = sources[si].episodes;
    const id = ids.get(ep.id);
    if (exact) return id ?? -1;
    if (id != null && episodes[id].number === ep.number &&
        (ep.number != null || episodes[id].name === ep.name)) return id;
    const hits = labels.get(ep.number ?? special(ep)) ?? [];
    if (hits.length === 1) return hits[0];
    const same = hits.filter(i => episodes[i].name === ep.name);
    return same.length === 1 ? same[0] : -1;
  }

  function candidates(ep) {
    return sources.flatMap((source, si) => {
      const ei = match(si, ep);
      return ei < 0 || source.episodes[ei].locked ? [] : [{si, ei}];
    });
  }

  function next(si, ei, auto) {
    const episodes = sources[si].episodes;
    const ep = episodes[ei], other = episodes[ei + 1];
    if (!ep || !other) return -1;
    if (!indexes[si].exact) {
      if (ep.number != null && other.number != null && other.number !== ep.number + 1) return -1;
      if (ep.number == null && other.number == null && ['国语','粤语','原声'].includes(special(ep))) return -1;
    }
    if (other.locked && (!auto || !candidates(other).length)) return -1;
    return ei + 1;
  }
  return {match, candidates, next};
}

export function byQuality(a, b) {
  return b.width * b.height - a.width * a.height || b.bitrate - a.bitrate || a.elapsed - b.elapsed;
}

// Only trust explicit non-conflicting ad labels on a stable, complete VOD timeline.
// hls.js merges duplicate IDs, so check its parsed ranges against the raw tag count.
export function adIntervals(details) {
  const {live, m3u8, dateRanges, fragments, totalduration: duration} = details;
  if (live || !m3u8 || !dateRanges || !fragments?.length || !(duration > 0) || !Number.isFinite(duration)) return [];
  const marks = Object.values(dateRanges);
  if (!marks.length || marks.length > 300 || marks.length !== (m3u8.match(/^#EXT-X-DATERANGE:/gm) || []).length) return [];
  const origin = fragments[0].programDateTime;
  if (!Number.isFinite(origin) || fragments.some(f => !Number.isFinite(f.programDateTime) ||
      !Number.isFinite(f.start) || Math.abs(f.programDateTime - f.start * 1000 - origin) >= 25)) return [];
  const ranges = marks.map(m => ({
    id: m.id, cls: m.class, start: (m.startDate?.getTime() - origin) / 1000,
    end: (m.endDate?.getTime() - origin) / 1000
  }));
  if (ranges.some(m => !m.id || !Number.isFinite(m.start) || !Number.isFinite(m.end) || m.start >= m.end)) return [];
  return ranges.filter(m => /^(advertisement|ad|广告)$/i.test(m.cls) &&
    m.start >= 0 && m.end <= duration && m.end - m.start >= .25 && m.end - m.start <= 180 &&
    m.end - m.start < duration / 2 &&
    !ranges.some(o => o !== m && (o.id === m.id || (o.start < m.end && o.end > m.start)))
  ).sort((a,b) => a.start - b.start);
}
