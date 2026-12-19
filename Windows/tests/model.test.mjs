import test from 'node:test'
import assert from 'node:assert/strict'
import {classifyInput,filesToSource,groupSources,catalogue,key} from '../src/model.js'

test('only titles and public page paths can go to search services',()=>{
  const url='https://media.example.org/a.mp4?key='+'s'.repeat(350)
  const parsed=classifyInput(url)
  assert.equal(parsed.direct.url,url)
  assert.equal(parsed.query,undefined)
  for(const input of ['file:///F:/test.mp4','"C:\\Movies\\1.mkv"','\\\\nas\\share\\02.mp4',
    'http://video.example.org/a.m3u8?secret=123','https://name:pass@www.bilibili.com/video/x',
    'https://bilibili.com.example.org/video/ss1234']){
    const result=classifyInput(input)
    assert.ok(result.error)
    assert.equal(result.query,undefined)
  }
  assert.equal(classifyInput('https://www.bilibili.com/video/BV17x411w7KC?foo=xyz').query,'https://www.bilibili.com/video/BV17x411w7KC')
  assert.equal(classifyInput('  番剧  ').query,'番剧')
})
test('playlists and individual movies keep independent resume points',()=>{
  const files=[1,2,3].map(i=>({name:i+'.mp4',folder:'本地',url:'file:///F:/'+i+'.mp4'}))
  const ids=[[files[0]],files,files.slice(0,2),[files[0],files[2]]].map(rows=>{
    const source=filesToSource(rows)
    const [{card}]=groupSources([source])
    assert.equal(card.special,source.id)
    assert.equal(source.episodes.length,rows.length)
    return key(card)
  })
  assert.equal(new Set(ids).size,4)
})
test('keep remakes separate and align full later seasons with offset episode numbers',()=>{
  const source=(year,start)=>({id:String(start),title:'系列 第二季',year,episodes:[0,1,2].map(i=>({number:start+i}))})
  const rows=[source(2010,1),source(2010,11),source(2024,1)]
  const result=groupSources(rows)
  assert.equal(result.length,2)
  assert.notEqual(key(result[0].card),key(result[1].card))
  catalogue(result[0].sources)
  assert.deepEqual(rows[1].episodes.map(ep=>ep.number),[1,2,3])
})
