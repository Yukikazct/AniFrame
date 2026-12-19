'use strict';
const { parseWeek } = require('./airing-calendar.cjs');

// Public metadata and guest playback only. Network code lives in the main
// process, so the renderer never needs to evaluate a provider's page.
const BILI = '哔哩哔哩';
const REFERER = 'https://www.bilibili.com/';
const sites = [
  { id: 'bili', name: BILI, url: 'https://api.bilibili.com/' },
  { id: 'ff', name: '非凡', url: 'https://api.ffzyapi.com/api.php/provide/vod/' },
  { id: 'modu', name: '魔都', url: 'https://caiji.moduapi.cc/api.php/provide/vod/' },
  { id: 'zy360', name: '360 资源', url: 'https://360zy.com/api.php/provide/vod/' }
];
const MB = 1024 * 1024;
let fetchURL = globalThis.fetch;
function setFetch(fn) { fetchURL = fn || globalThis.fetch; }
const asText = v => typeof v === 'string' || typeof v === 'number' ? String(v) : '';
const positive = v => Number.isSafeInteger(+v) && +v > 0 ? +v : null;
const scoreOf = v => Number(v) > 0 && Number(v) <= 10 ? +v : null;
const list = value => Array.isArray(value) ? value : [];
const codePattern = /^(?:ss\d+|ep\d+|BV[a-z0-9]{10})$/i;

function publicURL(input, base) {
  if (!input || input.length > 8192 || /[\\\u0000-\u001f]/.test(input)) return null;
  try {
    const url = new URL(input, base);
    const labels = url.hostname.split('.');
    const tld = labels.at(-1);
    if (url.protocol !== 'https:' || url.username || url.password || url.port === '0' ||
        url.hostname.length > 253 || labels.length < 2 || !/^[a-z]/.test(tld) ||
        /^(?:local|localhost|internal|lan|home|arpa|test|invalid|onion)$/.test(tld) ||
        labels.some(label => !/^[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?$/.test(label))) return null;
    return url;
  } catch { return null; }
}

function validAPI(input) {
  return typeof input === 'string' && input.length <= 4096 && /^https:\/\//i.test(input) &&
    !/[\s#]/.test(input) && !!publicURL(input);
}

// Check redirects before following. Bound both declared and actual decoded size.
async function request(input, { limit = 4 * MB, timeout = 10000, bili = true, deadline } = {}) {
  let url = publicURL(input);
  const timer = AbortSignal.timeout(timeout);
  const signal = deadline ? AbortSignal.any([timer, deadline]) : timer;
  const headers = { 'User-Agent': 'AniFrame/1.1.0 (Windows)' };
  if (bili) headers.Referer = REFERER;
  else headers.Accept = 'application/json';
  const tooLarge = '返回数据过大，请用更完整的番名搜索';
  for (let depth = 0; depth < 5; depth++) {
    if (!url) throw new Error('仅支持公网 HTTPS 地址');
    let response;
    try {
      signal.throwIfAborted();
      response = await fetchURL(url.href, { headers, signal, credentials: 'omit', redirect: 'manual' });
    } catch {
      throw new Error(signal.aborted ? '片源响应超时，请稍后再试' : '暂时无法连接该片源');
    }
    if (!response.ok || !response.body || Number(response.headers.get('content-length')) > limit) {
      await response.body?.cancel();
      if ([301, 302, 303, 307, 308].includes(response.status)) {
        url = publicURL(response.headers.get('location'), url);
        continue;
      }
      if (!response.ok) throw new Error('片源请求失败（HTTP ' + response.status + '）');
      throw new Error(response.body ? tooLarge : '片源未返回数据');
    }
    const reader = response.body.getReader();
    const decoder = new TextDecoder();
    let text = '', size = 0;
    try {
      while (true) {
        const { value, done } = await reader.read();
        if (done) break;
        if ((size += value.byteLength) > limit) throw new Error(tooLarge);
        text += decoder.decode(value, { stream: true });
      }
      return { url, text: text + decoder.decode() };
    } catch (error) {
      if (signal.aborted) throw new Error('片源响应超时，请稍后再试');
      throw error;
    } finally {
      await reader.cancel().catch(() => {});
    }
  }
  throw new Error('片源重定向次数过多');
}

function parseJSON(text, message) {
  try { return JSON.parse(text); } catch { throw new Error(message); }
}
async function api(path, params, deadline) {
  const url = new URL(path, sites[0].url);
  url.search = new URLSearchParams(params);
  const { text } = await request(url, { limit: 12 * MB, deadline });
  const body = parseJSON(text, '哔哩哔哩返回内容无法识别');
  if (body?.code !== 0 || !(body.result ?? body.data)) {
    const message = asText(body?.message).slice(0, 90);
    throw new Error(message && !/^(?:ok|success|0)$/i.test(message) ? message : '哔哩哔哩暂无可用资源，请前往原站查看');
  }
  return body.result ?? body.data;
}

function cover(input) {
  return publicURL(asText(input).replace(/^http:\/\//i, 'https://').replace(/^\/\//, 'https://'))?.href || '';
}

const { normalize, webQuery, titleKey, numeral } = require('./titles.mjs');

function episodeNumber(name) {
  const match = /^(?:第|ep|p|e)?\s*(\d{1,5})(?=$|[\s话話集期回·:：_]|[.-](?!\d))/i.exec(name);
  return match ? Number(match[1]) : null;
}

const entities = { nbsp: ' ', quot: '"', apos: "'", lt: '<', gt: '>', middot: '·', hellip: '…', mdash: '—', amp: '&' };
function plain(raw, max = 160) {
  const value = asText(raw).slice(0, max * 6)
    .replace(/&([a-z]{2,8}|#(?:x[\da-f]{1,6}|\d{1,7}));/gi, (match, key) => {
      if (key[0] !== '#') return Object.hasOwn(entities, key) ? entities[key] : match;
      const n = Number(key.slice(1).replace(/^x/i, '0x'));
      return n >= 32 && n <= 0x10ffff && !(n >= 0xd800 && n <= 0xdfff) ? String.fromCodePoint(n) : '';
    })
    .replace(/<(script|style)\b[^>]*>[\s\S]*?<\/\1\s*>/gi, ' ')
    .replace(/<[^>]*>/g, ' ').replace(/\s+/g, ' ').trim().slice(0, max);
  return /^(?:内详|暂无|暂无简介|暂无剧情介绍)$/.test(value) ? '' : value;
}

function feedEpisodes(route, id, base) {
  const seen = new Set(), episodes = [];
  for (const [i, entry] of route.split('#', 5000).entries()) {
    const sep = entry.indexOf('$');
    const raw = entry.slice(sep + 1).trim().replaceAll('&amp;', '&');
    const url = publicURL(raw, base);
    if (!url || !/\.(?:mp4|m3u8|m4v|mov)$/i.test(url.pathname) || seen.has(url.href)) continue;
    seen.add(url.href);
    const name = (sep > 0 && plain(entry.slice(0, sep), 64)) || '第' + (i + 1) + '集';
    episodes.push({ id: id + ':' + i, name, url: url.href, number: episodeNumber(name), locked: false });
  }
  if (episodes.every(ep => /^第?\s*\d+\s*[集话話]?$/.test(ep.name))) episodes.sort((a, b) => a.number - b.number);
  return episodes;
}

async function feedPage(keyword, site, deadline) {
  if (!validAPI(site.url)) throw new Error('请填写有效的公网 HTTPS 片源接口');
  const endpoint = new URL(site.url);
  for (const key of [...endpoint.searchParams.keys()]) if (/^(ac|wd|pg|ids)$/i.test(key)) endpoint.searchParams.delete(key);
  endpoint.searchParams.set('ac', 'detail');
  endpoint.searchParams.set('wd', keyword);
  const { text, url } = await request(endpoint, { bili: false, timeout: 8500, deadline });
  const invalid = '片源未返回有效的 MacCMS JSON 数据';
  const rows = parseJSON(text, invalid)?.list;
  if (!Array.isArray(rows)) throw new Error(invalid);
  const term = normalize(keyword), sources = [], seen = new Set();
  for (const row of rows.slice(0, 80)) {
    const title = plain(row?.vod_name);
    if (!title) continue;
    const category = plain(row.type_name, 48);
    const genre = category + ' ' + plain(row.vod_class, 100);
    if (/成人|伦理|情色|里番|写真|解说|真人版/.test(genre) ||
        (genre.trim() && !/动漫|动画|番剧|国创|日漫|国漫|美漫|剧场版|動畫|動漫|番劇|anime|animation/i.test(genre))) continue;
    if (![title, plain(row.vod_sub, 300), plain(row.vod_en, 300)].some(s => normalize(s).includes(term))) continue;
    const image = publicURL(asText(row.vod_pic), url)?.href || '';
    const year = plain(row.vod_year, 12), note = plain(row.vod_remarks, 80);
    const summary = plain(row.vod_content, 1000) || plain(row.vod_blurb, 1000);
    const prefix = 'web:' + site.id + ':' + (plain(row.vod_id, 64) || title + year);
    const routes = new Set(), groups = [];
    for (const [i, route] of asText(row.vod_play_url).split('$$$', 12).entries()) {
      const id = prefix + ':' + i;
      const episodes = feedEpisodes(route, id, url);
      if (!episodes.length) continue;
      const key = episodes.map(ep => ep.url).join('\n');
      if (routes.has(key)) continue;
      routes.add(key);
      if (seen.has(id)) continue;
      seen.add(id);
      groups.push({ id, episodes });
    }
    for (const [i, group] of groups.entries()) {
      const remarks = groups.length > 1 ? ['线路 ' + (i + 1), note].filter(Boolean).join(' · ') : note;
      sources.push({ ...group, key: titleKey(title), provider: site.name, title, image, year, category,
        remarks, summary, sid: null, tags: [] });
    }
  }
  return sources.sort((a, b) => (normalize(b.title) === term) - (normalize(a.title) === term));
}

async function feedSearch(query, site, sid) {
  const deadline = AbortSignal.timeout(13000);
  const keyword = webQuery(query).slice(0, 100);
  if (!normalize(keyword)) return [];
  const match = /^(.{2,}?)(?:第([一二三四五六七八九十0-9]{1,3})季|(?<![a-z])s(\d{1,2}))$/i.exec(keyword);
  if (match) {
    const base = match[1].trim(), num = numeral(match[2] || match[3]);
    const related = await feedPage(base, site, deadline);
    const wanted = related.filter(s => s.key.includes(titleKey(base) + '第' + num + '季') ||
      (num === '一' && s.key === titleKey(base)));
    if (wanted.length) return wanted;
  }
  let found = await feedPage(keyword, site, deadline);
  const compact = keyword.replace(/\s+/g, '');
  if (!found.length && compact !== keyword && /[\u3400-\u9fff]/.test(compact)) found = await feedPage(compact, site, deadline);
  const base = keyword.split(/[ ～：:！!（(。]/)[0];
  if (!found.length && sid && base.length >= 2 && base !== keyword && !match) {
    const related = await feedPage(base, site, deadline);
    found = related.filter(s => s.key === titleKey(keyword) || s.key === titleKey(base));
  }
  return found;
}

function makeSeason(data) {
  const sid = positive(data.season_id), title = asText(data.title).trim();
  if (!sid || !title) throw new Error('哔哩哔哩暂无正片');
  const seen = new Set(), episodes = [];
  let free = 0;
  for (const row of list(data.episodes)) {
    const epid = positive(row?.id), badge = asText(row?.badge);
    if (!epid || seen.has(epid) || row.section_type || row.pv || row.is_view_hide || badge.includes('预告')) continue;
    seen.add(epid);
    const cid = positive(row.cid), label = asText(row.title) || String(episodes.length + 1);
    let name = asText(row.show_title).trim() || (/^\d+$/.test(label) ? '第' + label + '话' : label);
    const member = row.status === 13 || badge.includes('会员');
    const locked = !!(member || row.status !== 2 || data.rights?.can_watch === 0 || !cid ||
      badge.includes('付费') || row.rights?.area_limit || row.showDrmLoginDialog || row.is_drm);
    if (locked) name += member ? ' · 会员' : ' · 受限';
    else free++;
    episodes.push({ id: 'bili:ep' + epid, name, url: REFERER + 'bangumi/play/ep' + epid,
      cid, bvid: asText(row.bvid), epid, locked, number: episodeNumber(label) ?? episodeNumber(name),
      duration: (+row.duration || 0) / 1000, allowDM: row.rights?.allow_dm !== 0 });
  }
  if (!episodes.length) throw new Error('哔哩哔哩暂无正片');
  const remarks = !free ? '需授权' : (free === episodes.length ? free : free + ' / ' + episodes.length) + ' 集免费';
  return { id: 'bili:ss' + sid, key: titleKey(title), sid, provider: BILI, title, episodes,
    image: cover(data.cover), year: asText(data.publish?.pub_time).slice(0, 4),
    category: data.type === 4 ? '国创' : '番剧', remarks, summary: asText(data.evaluate),
    score: scoreOf(data.rating?.score), votes: positive(data.rating?.count),
    tags: list(data.styles).filter(t => typeof t === 'string'),
    relatedSeasons: list(data.seasons).map(s => positive(s?.season_id)).filter(Boolean) };
}

async function season(id, byEpisode = false, deadline) {
  return makeSeason(await api('/pgc/view/web/season', byEpisode ? { ep_id: id } : { season_id: id }, deadline));
}
async function publicVideo(bvid) {
  const deadline = AbortSignal.timeout(13000);
  const data = await api('/x/web-interface/view', { bvid }, deadline);
  const redirect = /\/bangumi\/play\/ep(\d+)/.exec(asText(data.redirect_url));
  if (redirect) return season(redirect[1], true, deadline);
  if (!data.title || !data.rights || data.state !== 0 ||
      ['pay', 'ugc_pay', 'ugc_pay_preview', 'arc_pay'].some(flag => data.rights[flag]) ||
      data.is_upower_exclusive || data.is_upower_preview || data.is_chargeable_season) {
    throw new Error('此投稿需要授权，请前往哔哩哔哩查看');
  }
  const seen = new Set(), episodes = [], id = 'bili:' + bvid;
  for (const row of list(data.pages)) {
    const cid = positive(row?.cid), number = positive(row?.page);
    if (!cid || !number || seen.has(cid)) continue;
    seen.add(cid);
    episodes.push({ id: id + ':' + cid, name: ('P' + number + ' ' + asText(row.part)).trim(),
      url: REFERER + 'video/' + bvid + '?p=' + number, cid, bvid, number, locked: false,
      allowDM: true, duration: +row.duration || 0 });
  }
  if (!episodes.length) throw new Error('哔哩哔哩暂无可用分集');
  return { id, key: id, sid: null, title: asText(data.title), provider: BILI, image: cover(data.pic),
    category: '公开视频', year: data.pubdate ? String(new Date(data.pubdate * 1000).getFullYear()) : '',
    remarks: episodes.length + ' 个分集', summary: asText(data.desc), tags: [], episodes };
}

function biliCode(query) {
  if (!query.includes('://')) return codePattern.test(query) ? query : '';
  const url = publicURL(query.replace(/^http:\/\//i, 'https://'));
  const code = url?.pathname.split('/').filter(Boolean).at(-1);
  if (!url || !/(^|\.)bilibili\.com$/.test(url.hostname) || !codePattern.test(code)) {
    throw new Error('请使用哔哩哔哩的 BV、ss、ep 号或对应页面地址');
  }
  return code;
}

async function matches(query, deadline) {
  const rows = new Map();
  const url = new URL('https://search.bilibili.com/bangumi');
  url.searchParams.set('keyword', query);
  // Only inspect public season anchors in the server-rendered HTML.
  try {
    const { text } = await request(url, { timeout: 6000, deadline });
    for (const [anchor] of text.matchAll(/<a\b[^>]{0,2000}>/gi)) {
      const sid = positive(/\bhref=["'](?:https:)?\/\/www\.bilibili\.com\/bangumi\/play\/ss(\d+)/i.exec(anchor)?.[1]);
      const title = plain(/\btitle=["']([^"']+)["']/i.exec(anchor)?.[1]);
      if (sid && title && !rows.has(sid)) rows.set(sid, title);
    }
  } catch { /* A public search API is also available when the page is unavailable. */ }
  if (!rows.size) {
    const data = await api('/x/web-interface/search/all/v2', { keyword: query }, deadline);
    for (const group of list(data.result)) {
      if (group?.result_type !== 'media_bangumi') continue;
      for (const row of list(group.data)) {
        const sid = positive(row?.season_id), title = plain(row?.title);
        if (sid && title) rows.set(sid, title);
      }
    }
  }
  const term = titleKey(query);
  const rank = id => {
    const key = titleKey(rows.get(id));
    return key === term ? 0 : key.startsWith(term) ? 1 : key.includes(term) ? 2 : 3;
  };
  return [...rows.keys()].sort((a, b) => rank(a) - rank(b)).slice(0, 12);
}

async function fetchSeasons(ids, deadline) {
  let next = 0, failure;
  const shows = [];
  async function worker() {
    while (next < ids.length) {
      const index = next++;
      try { shows[index] = await season(ids[index], false, deadline); } catch (error) { failure = error; }
    }
  }
  await Promise.all([worker(), worker(), worker()]);
  if (!shows.length && failure) throw failure;
  return shows.filter(Boolean);
}

async function biliSearch(query, code, sid) {
  if (sid) return [await season(sid)];
  if (/^bv/i.test(code)) return [await publicVideo('BV' + code.slice(2))];
  if (code) return [await season(code.slice(2), /^ep/i.test(code))];
  // Bound a whole multi-season search, even when one provider stops responding.
  const deadline = AbortSignal.timeout(13000);
  return fetchSeasons(await matches(query, deadline), deadline);
}

async function lookup(query, settings, sid = null) {
  if (!query) return { sources: [], errors: [] };
  let code;
  try { code = biliCode(query); } catch (error) { return { sources: [], errors: [error.message] }; }
  const disabled = new Set(list(settings?.disabled));
  const custom = list(settings?.customSites).filter(s => s?.id && s.name && !sites.some(x => x.id === s.id)).slice(0, 20);
  const active = [...sites, ...custom].filter(s => !disabled.has(s.id) && (!code || s.id === 'bili'));
  if (!active.length) return { sources: [], errors: [code ? '请先启用哔哩哔哩片源' : '请先在偏好设置中启用片源'] };
  const results = await Promise.allSettled(active.map(site =>
    site.id === 'bili' ? biliSearch(query, code, sid) : feedSearch(query, site, sid)));
  const sources = [], errors = [];
  results.forEach((result, i) => {
    if (result.status === 'fulfilled') sources.push(...result.value);
    else errors.push(active[i].name + ' · ' + result.reason.message);
  });
  const key = titleKey(query);
  sources.sort((a, b) => (b.key === key) - (a.key === key));
  return { sources, errors };
}

async function search(input, settings) {
  return lookup(asText(input).trim().slice(0, 180), settings);
}

async function details(card, settings) {
  const bvid = /^bili:(BV[\da-z]{10})$/i.exec(card?.special || card?.key || card?.id)?.[1];
  if (bvid) return lookup(bvid, settings);
  const title = asText(card?.title).trim().slice(0, 180), sid = positive(card?.sid);
  const { sources, errors } = await lookup(title, settings, sid);
  const keys = new Set([titleKey(title)]);
  const exact = sid && sources.find(src => src.sid === sid);
  if (exact) keys.add(exact.key);
  const year = Number(card?.year || exact?.year);
  const filtered = sources.filter(src => {
    if (src.sid && sid) return src.sid === sid;
    if (year > 1900 && +src.year > 1900 && Math.abs(year - +src.year) > 1) return false;
    if (exact?.episodes.length > 3 && src.episodes.length <= 3 && /电影|动画片/.test(src.category) &&
        src.episodes.every(ep => ep.number == null)) return false;
    return keys.has(src.key);
  });
  return { sources: filtered, errors };
}

async function resolve(episode) {
  if (episode?.locked || / · (?:会员|受限)$/.test(episode?.name)) throw new Error('哔哩哔哩未免费开放本集，请前往原站查看');
  if (!episode?.id?.startsWith('bili:') && !episode?.epid && !episode?.bvid) {
    const url = publicURL(asText(episode?.url));
    if (!url || !/\.(?:mp4|m3u8|mov|m4v)$/i.test(url.pathname)) throw new Error('无效的 HTTPS 视频直链');
    return { url: url.href, bili: false };
  }
  const cid = positive(episode.cid), epid = positive(episode.epid);
  if (!cid || (!epid && !/^BV[\da-z]{10}$/i.test(episode.bvid))) throw new Error('此集缺少播放信息，请重新搜索');
  const params = { cid, qn: 64, fnval: 1, fnver: 0, ...(epid ? { ep_id: epid } : { bvid: episode.bvid }) };
  const data = await api(epid ? '/pgc/player/web/playurl' : '/x/player/playurl', params);
  const files = list(data.durl), url = publicURL(files[0]?.url);
  if (data.is_preview || data.is_drm || files.length !== 1 || !url ||
      !/\.(?:bilivideo\.com|bilivideo\.cn|bilibili\.com)$/.test(url.hostname)) {
    throw new Error('哔哩哔哩未提供本集的完整公开 MP4，请换源或前往原站');
  }
  return { url: url.href, bili: true };
}

function catalogCard(row) {
  const sid = positive(row?.season_id), title = asText(row?.title);
  if (!sid || !title) return null;
  return { sid, title, cover: cover(row.cover), wide: cover(row.first_ep?.cover || row.ep_cover),
    subtitle: asText(row.subTitle || row.pub_time), note: asText(row.index_show || row.pub_index),
    score: scoreOf(row.score), tags: [], year: '', summary: '' };
}

async function catalog(filters = {}, page = 1) {
  const { region = 1, genre = -1, year = -1, sort = 3, minScore = 0, free = false, finished = -1 } = filters;
  const data = await api('/pgc/season/index/result', {
    season_type: region, st: region, type: 1, page: positive(page) || 1, pagesize: 30, order: sort, sort: 0,
    year: +year === -1 ? '-1' : '[' + +year + ',' + (+year + 1) + ')', style_id: genre, is_finish: finished,
    season_status: free ? 1 : -1, season_version: -1, area: -1, copyright: -1, season_month: -1
  });
  if (!Array.isArray(data.list)) throw new Error('未能读取番剧目录，请稍后重试');
  const cards = [];
  for (const row of data.list) {
    const card = catalogCard(row);
    if (!card || (card.score ?? 0) < +minScore) continue;
    if (+year !== -1) card.year = String(year);
    cards.push(card);
  }
  const stop = +sort === 4 && +minScore > 0 && data.list.length > cards.length;
  return { cards, more: +data.has_next === 1 && !stop };
}

async function week() {
  const data = await api('/pgc/web/timeline', { types: '1,4', before: 6, after: 7 });
  return parseWeek(data, cover);
}

async function danmuSearch(input) {
  const query = asText(input?.query ?? input).trim().slice(0, 256);
  if (!query) return [];
  const cid = positive(/^cid[:：= ]*(\d+)$/i.exec(query)?.[1]);
  if (cid) return [{ cid, title: BILI, detail: 'CID ' + cid, duration: 0, matched: true }];
  const code = biliCode(query);
  const number = positive(input?.number) || 1;
  if (/^bv/i.test(code)) {
    const bvid = 'BV' + code.slice(2);
    const pages = list(await api('/x/player/pagelist', { bvid }));
    const page = positive(/[?&]p=(\d+)/.exec(query)?.[1]) || number;
    return pages.filter(p => positive(p?.cid)).map(p => ({
      cid: +p.cid, title: asText(p.part) || bvid, detail: BILI + ' · P' + p.page, duration: +p.duration || 0,
      matched: pages.length === 1 || page === +p.page, number: +p.page, sid: null
    })).sort((a, b) => b.matched - a.matched);
  }
  let shows;
  const epid = /^ep/i.test(code) ? +code.slice(2) : null;
  if (code) shows = [await season(code.slice(2), !!epid)];
  else {
    const deadline = AbortSignal.timeout(13000);
    let ids = await matches(query, deadline);
    if (!ids.length) {
      const short = query.replace(/(?:第[一二三四五六七八九十0-9]+季|日语版|国语版|中配版|中字版)$/, '').trim();
      if (short && short !== query) ids = await matches(short, deadline);
    }
    shows = await fetchSeasons(ids.slice(0, 4), deadline);
  }
  const tracks = [];
  for (const show of shows) {
    const exact = show.episodes.find(ep => epid ? ep.epid === epid : ep.number === number);
    const episode = exact || (!epid && show.episodes[number - 1]);
    if (!episode?.cid || !episode.allowDM) continue;
    tracks.push({ cid: episode.cid, title: show.title, sid: show.sid, number: episode.number,
      detail: BILI + ' · ' + episode.name.replace(/ · (?:受限|会员)$/, ''), duration: episode.duration,
      matched: (!!code || titleKey(query) === show.key) && (!!exact || show.episodes.length === 1) });
  }
  return tracks.sort((a, b) => b.matched - a.matched);
}

async function danmuXML(cid) {
  if (!positive(cid)) throw new Error('CID 无效');
  const { text } = await request('https://comment.bilibili.com/' + Number(cid) + '.xml', { limit: 32 * MB, timeout: 15000 });
  if (!/<i(?:\s|>)/.test(text)) throw new Error('暂时无法读取哔哩哔哩弹幕，请稍后重试');
  return text;
}

module.exports = { sites, setFetch, validAPI, titleKey, search, details, catalog, week, resolve, danmuSearch, danmuXML };
