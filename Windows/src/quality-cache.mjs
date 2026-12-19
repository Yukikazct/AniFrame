import {byQuality, indexSources, isLocal} from './player-core.mjs';

const storageKey = 'measuredSeasonQuality.v1';
const lifetime = 12 * 3600 * 1000;
const trialDelay = 60 * 1000;
const cacheable = s => !isLocal(s) && s.category !== '公开视频';
const extra = /特别篇|特别编|番外|特典|预告|先导|花絮|总集|合集|合辑|全季|OVA|OAD|PV|SP|[-–—~～至到]\s*第?\s*\d/i;
const regular = ep => !ep.locked && ep.number > 0 && !extra.test(ep.name);

// Background only. A sampled episode must never become the playback target.
export function samples(sources, preferred) {
  const ep = sources[preferred?.si]?.episodes[preferred?.ei];
  if (!ep || sources.length < 2) return [];
  const {match} = indexSources(sources);
  const seen = new Set();
  return sources.flatMap((s, si) => {
    if (!cacheable(s) || seen.has(s.id)) return [];
    seen.add(s.id);
    let ei = match(si, ep);
    if (ei < 0 || !regular(s.episodes[ei])) ei = s.episodes.findIndex(regular);
    return ei < 0 ? [] : [{si, ei}];
  });
}

export function route(sources, {si, ei}, group) {
  const s = sources[si], ep = s.episodes[ei];
  if (!cacheable(s)) return null;
  const label = (ep.name || '').split(' · ')[0];
  const edition = /国语|普通话/.test(label) ? '国语' : /粤语/.test(label) ? '粤语' :
    /日语|原声|中字/.test(label) ? '原声' : ep.number == null ? label.replace(/\s/g, '').toLowerCase() : '';
  const title = s.key || (s.title || '').normalize('NFKC').toLowerCase().replace(/[^\p{L}\p{N}]/gu,'');
  const key = JSON.stringify([group, s.id, title, s.year || '', edition]);
  return key.includes('://') ? null : key;
}

function valid(v, now) {
  const age = now - v?.date;
  return age >= 0 && age < (v.success ? lifetime : trialDelay);
}

function measurement(check, date) {
  const {width, height, bitrate, elapsed} = check || {};
  const positive = n => Number.isFinite(n) && n > 0;
  if (!positive(width) || !positive(height)) return {date, success:false};
  return {date, success:true, width, height, bitrate:positive(bitrate) ? bitrate : 0,
    elapsed:positive(elapsed) ? elapsed : 0};
}

export class QualityCache {
  constructor(storage) {
    this.entries = new Map();
    try {
      this.storage = storage ?? globalThis.localStorage;
      const rows = JSON.parse(this.storage?.getItem(storageKey) || '[]');
      const now = Date.now();
      for (const [key, check] of rows.slice(-256)) {
        if (typeof key !== 'string' || key.includes('://') || !check?.success) continue;
        const value = measurement(check, check.date);
        if (value.success && valid(value, now)) this.entries.set(key, value);
      }
    } catch { /* Malformed or unavailable storage does not block playback. */ }
  }

  store(results, now = Date.now()) {
    for (const [key, check] of results) {
      if (key) this.entries.set(key, measurement(check, now));
    }
    const recent = [...this.entries].filter(([,v]) => valid(v, now))
      .sort((a,b) => a[1].date - b[1].date).slice(-256);
    this.entries = new Map(recent);
    try {
      this.storage?.setItem(storageKey, JSON.stringify(recent.filter(([,v]) => v.success)));
    } catch { /* Continue with the in-memory cache if disk storage is full. */ }
  }

  ranked(sources, candidates, group, now = Date.now()) {
    const seen = new Set(), rows = [];
    for (const {si, ei} of candidates) {
      const s = sources[si], ep = s?.episodes[ei];
      if (!ep || ep.locked || seen.has(s.id)) continue;
      seen.add(s.id);
      const item = {si, ei};
      const key = route(sources, item, group);
      const result = this.entries.get(key);
      if (valid(result, now)) {
        const {date, ...check} = result;
        Object.assign(item, check);
      }
      rows.push(item);
    }
    // An untested route is a better fallback than a recently failed one.
    const order = item => item.success ? 0 : item.success === false ? 2 : 1;
    return rows.sort((a,b) => order(a) - order(b) || (a.success ? byQuality(a,b) : 0));
  }
}
