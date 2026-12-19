'use strict';

const test = require('node:test');
const assert = require('node:assert/strict');
const p = require('../src/providers.cjs');

// These tests run offline. Unexpected requests fail instead of touching a live feed.
const json = value => new Response(JSON.stringify(value));
const bili = data => json({ code: 0, data });
const site = { id: 'fixture', name: '示例', url: 'https://anime.example.org/api?ac=list&pg=2&keep=1' };
const fixtureOnly = { disabled: p.sites.map(s => s.id), customSites: [site] };
const onlyBili = { disabled: ['ff', 'modu', 'zy360'] };
function network(t, handler) {
  const calls = [];
  p.setFetch(async (url, opts) => {
    const parsed = new URL(url);
    calls.push(parsed);
    return handler(parsed, opts);
  });
  t.after(() => p.setFetch());
  return calls;
}
const season = {
  season_id: 789, title: '测试动画 第一季', type: 4, rating: { score: 9.2, count: 235 },
  styles: ['奇幻', '原创'], publish: { pub_time: '2023-01-01' }, episodes: [
    { id: 10, title: '1', status: 2, cid: 123, bvid: 'BV1234567890', duration: 123000 },
    { id: 10, title: '重复条目', status: 2, cid: 123 },
    { id: 11, title: '2', status: 13, badge: '会员', cid: 124 },
    { id: 12, title: '3', status: 2, cid: 125, rights: { area_limit: 1, allow_dm: 0 } },
    { id: 13, title: '4', status: 2, cid: 126, showDrmLoginDialog: true },
    { id: 14, title: '5', status: 2, cid: 0 },
    { id: 15, pv: 1, title: '预告' }, { id: 16, section_type: 1, title: '花絮' }
  ]
};

test('only public HTTPS endpoints, including redirects, are eligible', async t => {
  assert.equal(p.validAPI(site.url), true);
  for (const url of ['http://example.org/', 'https://127.0.0.1/', 'https://host.local/', 'https://[::1]/',
    'https://user:pass@example.org/', 'file:///tmp/movie.mp4', 'https://example.org/#token', 'https://host/']) {
    assert.equal(p.validAPI(url), false, url);
  }
  const calls = network(t, () => Response.redirect('https://127.0.0.1/private'));
  const result = await p.search('测试', fixtureOnly);
  assert.match(result.errors[0], /公网 HTTPS/);
  assert.equal(calls.length, 1);
});

test('signed direct links and unsupported URLs are never forwarded as search text', async t => {
  const calls = network(t, () => { throw new Error('unexpected'); });
  const url = 'https://video.example.org/demo.m3u8?auth=abc+def%2B';
  assert.equal((await p.resolve({ url })).url, url);
  for (const query of [url, 'file:///demo.mp4', 'https://bilibili.com.evil.example/video/BV1234567890']) {
    assert.equal((await p.search(query)).sources.length, 0);
    assert.equal((await p.danmuSearch(query).catch(() => [])).length, 0);
  }
  assert.equal(calls.length, 0);
});

test('MacCMS routes, episode order, categories, aliases, HTML and query strings', async t => {
  const entry = {
    vod_id: 12, vod_name: '<b>测试</b>动画', vod_pic: '//img.example.org/demo.jpg', vod_year: 2024,
    type_name: '日韩动漫', vod_remarks: '全3集',
    vod_content: '<script>hide</script><p>简介&nbsp;&amp; &#x43;&#111;.</p>',
    vod_play_url: '试看$https://vod.example.org/share/demo$$$第10集$/10.m3u8#第1集$/1.m3u8#第2集$/2.m3u8?a=1&amp;b=2' +
      '#第03集$http://example.org/3.mp4#第04集$file:///tmp/4.mp4#第05集$https://127.0.0.1/5.mp4#重复$/1.m3u8' +
      '$$$第10集$/10.m3u8#第11集$/11.mov$$$第10集$/10.m3u8#第11集$/11.mov'
  };
  const calls = network(t, () => json({ list: [entry, entry, { ...entry, vod_id: 13, vod_name: '其他' },
    { ...entry, vod_id: 14, type_name: '日本剧' }] }));
  const { sources, errors } = await p.search('测试', fixtureOnly);
  assert.deepEqual(errors, []);
  assert.equal(calls.length, 1);
  assert.deepEqual(Object.fromEntries(calls[0].searchParams), { ac: 'detail', wd: '测试', keep: '1' });
  assert.equal(sources.length, 2);
  const first = sources[0];
  assert.equal(first.title, '测试 动画');
  assert.equal(first.key, '测试动画');
  assert.equal(first.year, '2024');
  assert.equal(first.summary, '简介 & Co.');
  assert.equal(first.image, 'https://img.example.org/demo.jpg');
  assert.deepEqual(first.episodes.map(e => e.number), [1, 2, 10]);
  assert.equal(first.episodes[1].url, 'https://anime.example.org/2.m3u8?a=1&b=2');
  assert.equal(new Set(sources.flatMap(s => s.episodes.map(e => e.id))).size, 5);
  assert.equal(p.titleKey('测试动画 第1季'), '测试动画');
  assert.equal(p.titleKey('测试动画 第2季'), '测试动画第二季');
  assert.equal(p.titleKey('Charlotte'), '夏洛特');
});

test('metadata and season IDs, including failures of individual sources', async t => {
  const calls = network(t, url => {
    if (url.hostname === 'api.bilibili.com') return bili(season);
    return new Response('<html>error</html>');
  });
  const result = await p.details({ title: '测试动画', sid: 789 }, { ...onlyBili, customSites: [site] });
  const [show] = result.sources;
  assert.equal(calls.length, 2);
  assert.equal(result.errors.length, 1);
  assert.match(result.errors[0], /示例/);
  assert.deepEqual([show.key, show.sid, show.category, show.year, show.score, show.votes], ['测试动画', 789, '国创', '2023', 9.2, 235]);
  assert.deepEqual(show.episodes.map(e => e.locked), [false, true, true, true, true]);
  assert.deepEqual(show.episodes.map(e => e.number), [1, 2, 3, 4, 5]);
  await assert.rejects(p.resolve(show.episodes[1]), /未免费开放/);
  assert.equal(calls.length, 2);
});

test('Bili link lookup only forwards the episode ID to Bili', async t => {
  const calls = network(t, () => bili(season));
  const result = await p.search('https://www.bilibili.com/bangumi/play/ep10?spm_id_from=example');
  assert.equal(result.sources.length, 1);
  assert.equal(calls.length, 1);
  assert.equal(calls[0].search, '?ep_id=10');
  assert.equal(calls[0].hostname, 'api.bilibili.com');
});

test('BV searches only include guest videos, with the requested danmu page first', async t => {
  const pages = [
    { page: 1, cid: 11, part: '上', duration: 120 },
    { page: 2, cid: 22, part: '下', duration: 150 }
  ];
  let pay = 0;
  const calls = network(t, url => url.pathname.endsWith('/pagelist') ? bili(pages) :
    bili({ state: 0, title: '公开投稿', rights: { pay }, pages }));
  const result = await p.search('BV0123456789');
  const [show] = result.sources;
  assert.equal(show.key, 'bili:BV0123456789');
  assert.deepEqual(show.episodes.map(ep => ep.name), ['P1 上', 'P2 下']);
  assert.equal((await p.details({ title: show.title, special: show.key })).sources[0].id, show.id);
  assert.equal(calls.length, 2);
  const tracks = await p.danmuSearch('https://www.bilibili.com/video/BV0123456789/?p=2');
  assert.deepEqual(tracks.map(track => [track.cid, track.matched]), [[22, true], [11, false]]);
  pay = 1;
  assert.match((await p.search('BV0123456789')).errors[0], /授权/);
});

test('the season lookup excludes unrelated seasons, dubs and different release years', async t => {
  const rows = ['测试动画', '测试动画 第二季', '测试动画 中配版', '测试动画'].map((title, i) => ({
    vod_name: title, vod_id: i, vod_year: i === 3 ? 2010 : 2024, vod_play_url: '第1集$/1.m3u8'
  }));
  network(t, () => json({ list: rows }));
  const result = await p.details({ sid: 789, title: '测试动画 第一季', year: '2023' }, fixtureOnly);
  assert.deepEqual(result.sources.map(s => s.title), ['测试动画']);
});

test('reject previews, DRM, untrusted CDN hosts and multipart files', async t => {
  const episode = { id: 'bili:ep10', name: '第1集', cid: 123, epid: 10 };
  const file = { url: 'https://cdn.bilivideo.com/demo.mp4' };
  const replies = [{ is_preview: 1, durl: [file] }, { is_drm: true, durl: [file] },
    { durl: [{ url: 'https://evilbilivideo.com/demo.mp4' }] }, { durl: [file, file] }, { durl: [file] }];
  network(t, () => bili(replies.shift()));
  for (let i = 0; i < 4; i++) await assert.rejects(p.resolve(episode), /完整公开/);
  assert.deepEqual(await p.resolve(episode), { url: file.url, bili: true });
});

test('catalog keeps unrated shows unless explicitly filtered, with score-sorted pagination', async t => {
  const rows = [
    { season_id: 100, title: '甲', score: '9.5', cover: 'http://img.example.org/1.jpg' },
    { season_id: 101, title: '乙', score: 9.0 }, { season_id: 102, title: '丙', score: '8.9' },
    { season_id: 103, title: '丁' }
  ];
  const calls = network(t, () => bili({ has_next: 1, list: rows }));
  const all = await p.catalog();
  assert.equal(all.cards.length, 4);
  assert.equal(all.cards.at(-1).score, null);
  const filtered = await p.catalog({ minScore: 9, year: 2023, free: true }, 2);
  assert.deepEqual(filtered.cards.map(c => c.title), ['甲', '乙']);
  assert.equal(filtered.more, true);
  assert.equal(filtered.cards[0].year, '2023');
  assert.match(filtered.cards[0].cover, /^https:/);
  assert.equal(calls[1].searchParams.get('year'), '[2023,2024)');
  assert.equal(calls[1].searchParams.get('season_status'), '1');
  assert.equal(calls[1].searchParams.get('page'), '2');
  assert.equal((await p.catalog({ sort: 4, minScore: 9 })).more, false);
});

test('weekly schedule deduplicates episodes and displays the device local time', async t => {
  const start = 1797609600;
  const row = { season_id: 100, title: '甲', pub_time: '12:30', pub_ts: start + 45000, pub_index: '第6话' };
  const calls = network(t, () => json({ code: 0, result: [{ date_ts: start, episodes: [row, row] }] }));
  const day = (await p.week()).find(day => day.items.length);
  assert.equal(calls[0].searchParams.get('after'), '7');
  assert.equal(day.items.length, 1);
  const local = new Date(row.pub_ts * 1000);
  assert.deepEqual([day.weekday, day.items[0].time, day.items[0].note], [local.getDay() || 7, local.toTimeString().slice(0, 5), '第6话']);
});

test('danmu lookup supports title, CID, ss and ep, while respecting allow_dm', async t => {
  const calls = network(t, url => {
    if (url.hostname === 'search.bilibili.com') {
      return new Response('<a title="测试动画 第一季" href="https://www.bilibili.com/bangumi/play/ss789"></a>');
    }
    if (url.hostname === 'comment.bilibili.com') return new Response('<i><d>示例</d></i>');
    return bili(season);
  });
  assert.equal((await p.danmuSearch('CID：123456'))[0].cid, 123456);
  assert.equal(calls.length, 0);
  const [track] = await p.danmuSearch({ query: '测试动画', number: 1 });
  assert.deepEqual([track.duration, track.matched, track.cid], [123, true, 123]);
  assert.equal((await p.danmuSearch('ep11'))[0].cid, 124);
  assert.deepEqual(await p.danmuSearch({ query: 'ss789', number: 3 }), []);
  assert.match(await p.danmuXML(123), /示例/);
  await assert.rejects(p.danmuXML(-1), /CID/);
});

test('oversized MacCMS replies are rejected before JSON parsing', async t => {
  network(t, () => new Response('{}', { headers: { 'Content-Length': String(5 * 1024 * 1024) } }));
  const result = await p.search('测试', fixtureOnly);
  assert.match(result.errors[0], /过大/);
});
