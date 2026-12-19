import {test} from 'node:test';
import assert from 'node:assert/strict';
import {clock, indexSources, byQuality, adIntervals} from '../src/player-core.mjs';
import {mediaUrl, rank} from '../src/player-stream.js';

test('player matches by episode number and excludes locked or ambiguous streams', () => {
  const ep = (id, number, locked = false, name = '第'+number+'集') => ({id,number,name,locked});
  const show = [ep('a',1), ep('b',2,true), ep('c',4), ep('d',null,false,'粤语')];
  const {match,candidates,next} = indexSources([
    {id:'bili:ss1',episodes:show},
    {id:'other',episodes:[ep('x',2),ep('y',1),ep('z',null,false,'粤语版')]},
    {id:'dub',episodes:[ep('u',2,false,'第2集中字'),ep('v',2,false,'第2集英语')]},
    {id:'file:test',episodes:[ep('local',2)]}
  ]);
  assert.equal(match(1,show[0]),1);
  assert.equal(match(1,show[3]),2);
  assert.deepEqual(candidates(show[1]),[{si:1,ei:0}]);
  assert.equal(next(0,0,false),-1);
  assert.equal(next(0,0,true),1);
  assert.equal(next(0,1,true),-1);
  assert.equal(next(0,3,true),-1);
  assert.equal(clock(3661),'1:01:01');
  assert.equal(clock(NaN),'00:00');
});

test('quality prioritizes decoded pixels, then media bitrate, then time to first frame',()=>{
  const streams = [[720,900,40],[1080,600,100],[720,900,20],[720,2000,60]].map(
    ([height,bitrate,elapsed],id) => ({height, width:height*16/9, bitrate, elapsed, id}));
  assert.deepEqual(streams.sort(byQuality).map(s=>s.id),[1,3,2,0]);
});

test('cancelled probe cannot trigger a late source switch or report',async()=>{
  const signal = AbortSignal.abort();
  const local = {id:'file:a',episodes:[{url:'file:///F:/clip.mp4'}]};
  const results = await rank([local],[{si:0,ei:0}],signal,() => assert.fail('stale result'),true);
  assert.deepEqual(results,[]);
  assert.equal(await mediaUrl(local,local.episodes[0]),local.episodes[0].url);
  await assert.rejects(mediaUrl({id:'link:1'},local.episodes[0]));
  await assert.rejects(mediaUrl(local,{locked:true,url:'https://example.org/demo.mp4'}));
});

test('only unique, explicit, unambiguous ad intervals on stable VOD timelines are skipped',()=>{
  const tag = '#EXT-X-DATERANGE:';
  const ad = {id:'ad1',class:'advertisement',startDate:new Date(1000),endDate:new Date(6000)};
  const details = {live:false,m3u8:tag,dateRanges:{ad},totalduration:40,
    fragments:[{programDateTime:0,start:0},{programDateTime:5000,start:5}]};
  assert.deepEqual(adIntervals(details),[{id:'ad1',cls:'advertisement',start:1,end:6}]);
  for (const patch of [{live:true},{totalduration:10},{m3u8:tag+'\n'+tag},
    {fragments:[{programDateTime:0,start:0},{programDateTime:5100,start:5}]},
    {dateRanges:{ad:{...ad,endDate:null}}},{dateRanges:{ad:{...ad,class:'promo'}}},
    {m3u8:tag+'\n'+tag,dateRanges:{ad,other:{...ad,id:'intro',class:'opening'}}}]) {
    assert.deepEqual(adIntervals({...details,...patch}),[]);
  }
});
