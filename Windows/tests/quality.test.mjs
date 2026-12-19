import {test} from 'node:test';
import assert from 'node:assert/strict';
import {indexSources} from '../src/player-core.mjs';
import {createQualityPicker} from '../src/quality.mjs';
import {QualityCache, route, samples} from '../src/quality-cache.mjs';

const group = '旅途 第二季';
const source = (id, numbers, suffix = '') => ({
  id, title:group, year:'2025', category:'番剧', episodes:numbers.map(number => ({
    id:id+':'+number, number, name:'第'+number+'集'+suffix, url:'https://video.example.org/1.mp4?temporary-token'
  }))
});
const quality = (height, bitrate = 2500) => ({success:true, width:height*16/9, height, bitrate, elapsed:1});
const signal = () => new AbortController().signal;
const store = () => ({getItem(){return this.value}, setItem(_,v){this.value=v}});
const choices = [source('A',[1,2,3]), source('B',[1,3]), source('C',[1,2,3]),
  source('D',[3]),source('bili:ss42',[1,2])];
choices[4].episodes[0].locked = true;
const {candidates} = indexSources(choices);
const [first,second,third] = choices[0].episodes.map(candidates);

test('preload samples regular unlocked episodes without changing playback candidates',()=>{
  const extras = source('extra',[0,1,2,5,10,6]);
  ['第0集','第1集 特别篇','第2集-第4集','第5集 合集','OVA','第6集 预告'].forEach((name,i)=>extras.episodes[i].name=name);
  const list = [...choices,extras,source('file:a',[1]),{...source('BV',[1]),category:'公开视频'},choices[0]];
  assert.deepEqual(first.map(x=>x.si),[0,1,2]);
  assert.deepEqual(second.map(x=>x.si),[0,2,4]);
  assert.deepEqual(third.map(x=>x.ei),[2,1,2,0]);
  const picked = samples(list,first[0]);
  assert.deepEqual(picked.map(x=>x.si),[0,1,2,3,4]);
  assert.deepEqual(picked.map(({si,ei})=>list[si].episodes[ei].number),[1,1,1,3,2]);
  assert.deepEqual(samples([choices[0]],first[0]),[]);
  assert.equal(samples(list,third[0])[0].ei,2);
});

test('persist only successful route metrics, enforce expiry and isolate year, season and edition',()=>{
  const storage=store(), now=Date.now();
  const checks=[quality(720,2000),quality(1080),quality(720)];
  const measured=first.map((item,i)=>[route(choices,item,group),{...checks[i],url:'temporary-token',si:15,ei:100}]);
  new QualityCache(storage).store(measured,now);
  assert.doesNotMatch(storage.value,/temporary-token|"url"|"si"|"ei"/);
  const cache=new QualityCache(storage);
  const order=()=>cache.ranked(choices,third,group).map(x=>x.si);
  assert.deepEqual(order(),[1,2,0,3]);
  assert.equal(cache.ranked(choices,second,group)[0].si,2);
  assert.ok(cache.ranked(choices,third,group+'中配').every(x=>x.success===undefined));
  for(const when of [now-1,now+43200000]) assert.ok(cache.ranked(choices,third,group,when).every(x=>x.success===undefined));
  const changed=[{...source('A',[1]),year:'2021'},source('B',[1],'国语'),source('C',[1],'粤语')];
  assert.ok(cache.ranked(changed,first,group).every(x=>x.success===undefined));
  cache.store([[measured[1][0],null]],now);
  assert.deepEqual(order(),[2,0,3,1]);
  assert.equal(cache.ranked(choices,third,group,now+60000).find(x=>x.si===1).success,undefined);
  assert.equal(new QualityCache(storage).ranked(choices,third,group)[0].si,2);
  cache.store(measured,now);
  assert.deepEqual(order(),[1,2,0,3]);
  cache.store(Array.from({length:300},(_,i)=>[String(i),quality(720)]));
  assert.equal(JSON.parse(storage.value).length,256);
});

test('join an unfinished preload, publish atomically and play the selected episode with fresh indices',async()=>{
  const waiting=[];
  const picker=createQualityPicker(async(_,item)=>new Promise(resolve=>waiting.push({item,resolve})),new QualityCache(store()));
  const list=choices.slice(0,3), targets=third.slice(0,3);
  const pre=picker.preloadQuality(list,first[0],group,signal());
  const events=[];
  const play=picker.rank(list,targets,signal(),(item,check)=>events.push([item.ei,check?.height]),false,group);
  assert.equal(waiting.length,3);
  waiting[0].resolve(quality(720));
  await new Promise(resolve=>setImmediate(resolve));
  assert.deepEqual(events,[[2,720]]);
  assert.ok(picker.qualityOptions(list,targets,group).every(x=>x.success===undefined));
  waiting[1].resolve(quality(1080));
  waiting[2].resolve(null);
  const [,ranked]=await Promise.all([pre,play]);
  assert.deepEqual(ranked.map(x=>[x.si,x.ei,x.success]),[[1,1,true],[0,2,true],[2,2,false]]);
  assert.deepEqual(events,[[2,720],[1,1080],[2,undefined]]);
  await picker.rank(list,first,signal(),undefined,false,group);
  assert.equal(waiting.length,3);
  picker.invalidateQuality(list,targets[1],group);
  assert.equal(picker.qualityOptions(list,targets,group)[0].si,0);
  const refresh=picker.rank(list,targets,signal(),undefined,true,group);
  assert.equal(waiting.length,6);
  waiting.slice(3).forEach(({resolve},i)=>resolve(quality(i===2?1080:720)));
  assert.equal((await refresh)[0].si,2);
});

test('cancelled playback cannot publish stale measurements or stop an independent preload',async()=>{
  let reports=0;
  const resolves=[];
  const picker=createQualityPicker(async()=>new Promise(resolve=>resolves.push(resolve)),new QualityCache(store()));
  const list=choices.slice(0,3);
  const pre=picker.preloadQuality(list,first[0],group,signal());
  const stop=new AbortController();
  const play=picker.rank(list,first,stop.signal,()=>reports++,false,group);
  stop.abort();
  assert.deepEqual(await play,[]);
  resolves.forEach(resolve=>resolve(quality(720)));
  assert.ok((await pre).every(x=>x.success));
  assert.equal(reports,0);
});

test('four shared slots and one timeout bound simultaneous measurements, including queued work',async()=>{
  let active=0, peak=0;
  const picker=createQualityPicker((_,item,stop)=>new Promise(resolve=>{
    peak=Math.max(peak,++active);
    stop.addEventListener('abort',()=>{active--; resolve(null)}, {once:true});
  }),new QualityCache(store()),60);
  const result=await Promise.all(['seasonA','seasonB'].map(k=>picker.preloadQuality(choices,first[0],k,signal())));
  assert.equal(peak,4);
  assert.equal(active,0);
  assert.ok(result.flat().every(x=>x.success===false));
});

test('forcing a recheck discards an unfinished preload and never publishes superseded results',async()=>{
  let probes=0,stale=0;
  const picker=createQualityPicker(async(_,item,stop)=>{
    if(++probes<=3) return new Promise(resolve=>stop.addEventListener('abort',()=>resolve(null),{once:true}));
    return quality(720);
  },new QualityCache(store()));
  const list=choices.slice(0,3);
  const initial=picker.preloadQuality(list,first[0],group,signal(),()=>stale++);
  const result=await picker.rank(list,first,signal(),undefined,true,group);
  assert.deepEqual(await initial,[]);
  assert.equal(stale,0);
  assert.equal(probes,6);
  assert.ok(result.every(x=>x.height===720));
});

test('the first HLS fragment respects a restored adaptive level ceiling',async()=>{
  const {connect}=await import('../src/player-stream.js');
  class Hls {
    static Events={MANIFEST_PARSED:'manifest',ERROR:'error'};
    static isSupported(){return true}
    handlers=[];
    on(type,fn){if(type==='manifest') this.handlers.push(fn)}
    attachMedia(){}
    loadSource(){
      for(const fn of this.handlers) fn('manifest',{levels:[{width:1280,height:720},{width:1920,height:1080}]});
    }
    startLoad(){this.initial=this.startLevel}
    destroy(){}
  }
  const old=globalThis.window;
  try {
    globalThis.window={Hls};
    for(const [limit,expected] of [[0,0],[-1,1]]){
      let stream;
      connect(new EventTarget(),'https://media.example.org/master.m3u8',signal(),{
        onHls:h=>{
          stream=h;
          h.on(Hls.Events.MANIFEST_PARSED,()=>{h.autoLevelCapping=limit});
        }
      });
      assert.equal(stream.initial,expected);
    }
  } finally {
    if(old===undefined) delete globalThis.window;
    else globalThis.window=old;
  }
});
