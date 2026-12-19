import {test} from 'node:test'
import assert from 'node:assert/strict'
import {isVoiceVersion,voiceChoices,voiceVersion,lookupVoices,videoTiers,setLimit,preferredEpisode} from '../src/media.mjs'

const card=(title,year='2023')=>({title,year})
const base=card('旅途 第一季')
const source={id:'bili:ss2',category:'番剧',title:base.title,episodes:[{id:'1',number:1,name:'第1集'},{id:'2',number:2,name:'第2集'}]}
test('only explicit dubbing labels can match within the same release and season',()=>{
  for(const label of ['中配版','（粤语版）','日语配音版','英语','原声'])assert.ok(isVoiceVersion(base,card('旅途 '+label)))
  assert.equal(voiceVersion(card('旅途【粤语配音】')).label,'粤语')
  assert.ok(isVoiceVersion(card('旅途 第2季 中文配音'),card('旅途 第二季')))
  for(const label of ['第二季 中配版','剧场版 中文配音','特别篇','中文字幕','第一季','英语版 第二季'])assert.ok(!isVoiceVersion(base,card('旅途 '+label)))
  const late={...card('旅途 国语版','2025'),sid:77}
  assert.equal(isVoiceVersion(base,late),false)
  assert.ok(isVoiceVersion({...base,relatedSeasons:[64,77]},late))
  const choices=voiceChoices(base,[source],['国语版','中配版','粤配','第二季 英配'].map(title=>({card:card('旅途 '+title),sources:[source]})))
  assert.deepEqual(choices.map(c=>c.label),['原版','普通话','粤语'])
})
test('voice lookups stay local for files, links and ordinary videos',async()=>{
  const sites=[{id:'bili'},{id:'ff'}]
  for(const s of [{id:'file:clip'},{id:'link:video'},{id:'bili:BV123',category:'公开视频'}])
    assert.deepEqual(await lookupVoices({card:base,sources:[s]},{disabled:[]},sites,()=>assert.fail()),[])
  await lookupVoices({card:base,sources:[source]},{disabled:['bili']},sites,()=>assert.fail())
  const result=await lookupVoices({card:base,sources:[source]},{disabled:[]},sites,(q,s)=>{
    assert.equal(q,base.title)
    assert.deepEqual(s,{disabled:['ff'],customSites:[]})
    return {sources:[{...source,title:'旅途 中文配音'}],errors:[]}
  })
  assert.equal(result.length,2)
})
test('preferred sample and resume use the current episode or its direct successor',()=>{
  const h={episode:source.episodes[0],position:99,duration:100}
  assert.deepEqual(preferredEpisode([source],0,h,true),{si:0,ei:1})
  assert.deepEqual(preferredEpisode([source],0,{...h,position:25},true),{si:0,ei:0})
  assert.equal(preferredEpisode([source],0,{...h,episode:{id:'3',name:'第3集',number:3}},true),null)
})
test('HLS ceiling keeps ABR, highest bitrate per height and resets missing tiers',()=>{
  const stream={levels:[[0,0],[640,360],[1280,720],[1280,720],[1920,1080]].map(([width,height],i)=>({width,height,bitrate:i*1000}))}
  assert.deepEqual(videoTiers(stream.levels).map(t=>t.height),[1080,720,360])
  assert.equal(setLimit(stream,720),720)
  assert.equal(stream.autoLevelCapping,3)
  assert.equal(setLimit(stream,540),null)
  assert.equal(stream.autoLevelCapping,-1)
  setLimit(stream,360)
  setLimit(stream,null)
  assert.equal(stream.autoLevelCapping,-1)
})
